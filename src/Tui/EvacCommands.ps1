# Command-line entry points behind the `evac` dispatcher (launcher/evac.ps1).
# They reuse the Prime TUI workflows unchanged, so image-type restrictions,
# explicit target selection, one combined review and confirmation, and all
# mutation safeguards are exactly those of the console menus.

function Invoke-PrimeTuiScan {
    <#
    .SYNOPSIS
    `evac scan`: take a fresh read-only storage inventory and, on request, list
    existing offline Windows installations. Changes nothing.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$PlatformContext,
        [switch]$IncludeWindowsInstallations
    )

    $inventory = Prime.Commands\Invoke-PrimeCommand `
        -Name 'storage.inventory' -Context $PlatformContext
    if ([string]$inventory.Status -ne 'Succeeded') {
        $detail = @(@(Get-PrimeTuiPropertyValue $inventory 'Errors' @()) |
                ForEach-Object { [string]$_.Message }) -join '; '
        throw ('Storage discovery failed. ' + $detail)
    }
    foreach ($line in @(Format-PrimeTuiStorageLines -Inventory $inventory.Data)) {
        Write-Host $line
    }

    $installations = @()
    if ($IncludeWindowsInstallations) {
        $windows = Prime.Commands\Invoke-PrimeCommand `
            -Name 'windows.installations' -Context $PlatformContext
        if ([string]$windows.Status -ne 'Succeeded') {
            throw 'Windows installation discovery failed.'
        }
        Write-Host ''
        Write-Host 'Existing Windows installations (read-only; not selected):'
        $installations = @($windows.Data.Installations)
        if ($installations.Count -eq 0) {
            Write-Host '    None found.'
        }
        foreach ($entry in $installations) {
            Write-Host ('    {0} - Disk {1}, Partition {2}, {3}' -f
                $entry.RootPath, $entry.DiskNumber, $entry.PartitionNumber,
                (Format-PrimeTuiByteSize $entry.SizeBytes))
        }
    }

    return [pscustomobject][ordered]@{
        Inventory = $inventory.Data
        WindowsInstallations = $installations
    }
}

function Invoke-PrimeTuiRollout {
    <#
    .SYNOPSIS
    `evac rollout`: choose WIM restore, generalized deployment or MRIMG restore
    (by number unless -Mode is given) and run that TUI workflow.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$PlatformContext,
        [ValidateSet('Wim', 'Deployment', 'Mrimg', 'Vhdx')][string]$Mode
    )

    $workflows = [ordered]@{
        Wim = [pscustomobject]@{ Label = 'Restore a Windows image (Native DISM/WIM mode)'; Function = 'Invoke-PrimeTuiRestorePlan' }
        Deployment = [pscustomobject]@{ Label = 'Deploy a generalized image (Native DISM/WIM mode)'; Function = 'Invoke-PrimeTuiDeploymentPlan' }
        Mrimg = [pscustomobject]@{ Label = 'Restore a Macrium Reflect 8 .mrimg backup (MRIMG mode)'; Function = 'Invoke-PrimeTuiMacriumRestore' }
    }
    $workflows['Vhdx'] = [pscustomobject]@{ Label = 'Restore a VHDX capture to disk'; Function = 'Invoke-PrimeTuiVhdxRestore' }
    if ([string]::IsNullOrWhiteSpace($Mode)) {
        $choices = @($workflows.Keys | ForEach-Object {
                [pscustomobject]@{ Label = $workflows[$_].Label; Value = $_ }
            })
        $Mode = [string](Select-PrimeTuiRestoreChoice -Choices $choices `
                -Prompt 'Rollout type number' `
                -EmptyMessage 'No rollout types are available.')
    }

    $state = New-PrimeTuiState -PlatformContext $PlatformContext
    $state = & $workflows[$Mode].Function -State $state
    $view = Get-PrimeTuiPropertyValue $state 'CurrentViewModel' $null
    if ($null -ne $view) {
        Write-Host ''
        Write-Host ('{0}: {1}' -f $view.Title, $view.Status)
        foreach ($line in @($view.Lines)) { Write-Host $line }
    }
    return [pscustomobject][ordered]@{
        Mode = $Mode
        Status = [string](Get-PrimeTuiPropertyValue $view 'Status' 'Unknown')
        ExitAction = [string](Get-PrimeTuiPropertyValue $state 'ExitAction' '')
    }
}
