function Get-RecoveryTuiPageDefinitions {
    [CmdletBinding()]
    param()

    return @(
        [pscustomobject]@{ Id = 'home'; Title = 'Home / Platform Status'; Command = 'platform.status'; Wired = $true }
        [pscustomobject]@{ Id = 'storage'; Title = 'Storage Inventory'; Command = 'storage.inventory'; Wired = $true }
        [pscustomobject]@{ Id = 'network'; Title = 'Network Inventory'; Command = 'network.inventory'; Wired = $true }
        [pscustomobject]@{ Id = 'diagnostics'; Title = 'Diagnostics Inventory'; Command = 'diagnostics.inventory'; Wired = $true }
        [pscustomobject]@{ Id = 'providers'; Title = 'Imaging Providers'; Command = 'imaging.providers'; Wired = $true }
        [pscustomobject]@{ Id = 'images'; Title = 'Images'; Command = $null; Wired = $false }
        [pscustomobject]@{ Id = 'capture'; Title = 'Capture'; Command = $null; Wired = $false }
        [pscustomobject]@{ Id = 'deploy'; Title = 'Deploy'; Command = $null; Wired = $false }
        [pscustomobject]@{ Id = 'boot-repair'; Title = 'Boot Repair'; Command = $null; Wired = $false }
        [pscustomobject]@{ Id = 'tools'; Title = 'Tools'; Command = $null; Wired = $false }
    )
}

function New-RecoveryTuiState {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$PlatformContext)

    return [pscustomobject][ordered]@{
        PlatformContext = $PlatformContext
        Pages = @(Get-RecoveryTuiPageDefinitions)
        SelectedIndex = 0
        CurrentPageId = 'home'
        CurrentViewModel = $null
        IsRunning = $true
    }
}

function ConvertTo-RecoveryTuiContentLines {
    [CmdletBinding()]
    param ([AllowNull()][object]$InputObject)

    if ($null -eq $InputObject) {
        return @('(none)')
    }
    if ($InputObject -is [string] -or $InputObject -is [ValueType]) {
        return @([string]$InputObject)
    }
    if ($InputObject -is [System.Collections.IDictionary]) {
        return @($InputObject.Keys | ForEach-Object {
                '{0}: {1}' -f $_, [string]$InputObject[$_]
            })
    }
    if ($InputObject -is [System.Collections.IEnumerable]) {
        $items = @($InputObject)
        if ($items.Count -eq 0) { return @('(none)') }
        return @($items | ForEach-Object {
                $properties = @($_.PSObject.Properties | Where-Object {
                        $_.MemberType -in @('NoteProperty', 'Property')
                    } | Select-Object -First 5)
                if ($properties.Count -eq 0) { return ('- {0}' -f [string]$_) }
                '- ' + (($properties | ForEach-Object {
                            '{0}={1}' -f $_.Name, [string]$_.Value
                        }) -join '; ')
            })
    }
    $properties = @($InputObject.PSObject.Properties | Where-Object {
            $_.MemberType -in @('NoteProperty', 'Property')
        })
    if ($properties.Count -eq 0) { return @([string]$InputObject) }
    return @($properties | ForEach-Object {
            $value = $_.Value
            if ($null -eq $value) { $text = '(none)' }
            elseif ($value -is [string] -or $value -is [ValueType]) {
                $text = [string]$value
            }
            else { $text = (@($value).Count).ToString() + ' item(s)' }
            '{0}: {1}' -f $_.Name, $text
        })
}

function Get-RecoveryTuiViewModel {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$Page,
        [AllowNull()][object]$CommandResult
    )

    if (-not $Page.Wired) {
        return [pscustomobject][ordered]@{
            PageId = $Page.Id
            Title = $Page.Title
            Status = 'NotWired'
            Lines = @('This destination is not yet wired to a workflow.')
        }
    }
    $status = if ($null -eq $CommandResult) { 'Unavailable' } else {
        [string]$CommandResult.Status
    }
    $data = if ($null -eq $CommandResult) { $null } else {
        $CommandResult.Data
    }
    return [pscustomobject][ordered]@{
        PageId = $Page.Id
        Title = $Page.Title
        Status = $status
        Lines = @(ConvertTo-RecoveryTuiContentLines -InputObject $data)
    }
}
