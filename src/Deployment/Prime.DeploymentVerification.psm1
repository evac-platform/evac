#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$srcRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $srcRoot 'Core/Operations/Prime.Core.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Storage/Prime.Storage.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'BootRepair/Prime.BootRepairVerification.psd1') -ErrorAction Stop

function New-PrimeDeploymentVerificationCheck {
    param ([string]$Name, [bool]$Passed, [string]$Detail)
    return [pscustomobject][ordered]@{
        Name = $Name
        Passed = $Passed
        Detail = $Detail
    }
}

function Test-PrimeDeploymentVerificationAccessPath {
    param ([string]$Root, [object]$Partition)
    $resolvedRoot = [IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
    foreach ($accessPath in @($Partition.AccessPaths)) {
        if ([string]::IsNullOrWhiteSpace([string]$accessPath)) { continue }
        try {
            if ($resolvedRoot.Equals(
                    [IO.Path]::GetFullPath([string]$accessPath).TrimEnd('\', '/'),
                    [StringComparison]::OrdinalIgnoreCase)) { return $true }
        }
        catch { continue }
    }
    return $false
}

function Test-PrimeOfflineImageApplication {
    <#
    .SYNOPSIS
    Performs bounded, read-only structural checks for one deployment result.
    #>
    [CmdletBinding()]
    param (
        [ValidateSet('Deployment','Restore')][string]$Workflow = 'Deployment',[Parameter(Mandatory)][object]$Plan)

    if ($Plan.SchemaId -notin @('evac.operation-plan','winpe-recovery.operation-plan') -or
            $Plan.SchemaVersion -ne '1.0' -or
            $Plan.OperationType -ne $(if ($Workflow -eq 'Restore') { 'VerifyOfflineVolumeRestore' } else { 'VerifyOfflineDeployment' }) -or
            $Plan.IsMutating) {
        throw 'Verification requires a supported read-only offline deployment plan.'
    }

    $checks = New-Object System.Collections.Generic.List[object]
    $inventory = Get-PrimeStorageInventory
    $disk = @($inventory.Disks | Where-Object {
            ([string]$_.StableId).Equals(
                [string]$Plan.Parameters.TargetDiskStableId,
                [StringComparison]::OrdinalIgnoreCase)
        })
    $partitions = @($inventory.Partitions | Where-Object {
            -not [string]::IsNullOrWhiteSpace([string]$_.StableId)
        })
    $windowsPartition = @($partitions | Where-Object {
            ([string]$_.StableId).Equals(
                [string]$Plan.Parameters.TargetWindowsPartitionStableId,
                [StringComparison]::OrdinalIgnoreCase)
        })
    $systemPartition = @($partitions | Where-Object {
            ([string]$_.StableId).Equals(
                [string]$Plan.Parameters.TargetSystemPartitionStableId,
                [StringComparison]::OrdinalIgnoreCase)
        })
    $identityPassed = $disk.Count -eq 1 -and
        $windowsPartition.Count -eq 1 -and $systemPartition.Count -eq 1 -and
        [UInt64]$disk[0].SizeBytes -eq
            [UInt64]$Plan.Parameters.TargetDiskSizeBytes -and
        [UInt64]$windowsPartition[0].SizeBytes -eq
            [UInt64]$Plan.Parameters.TargetWindowsPartitionSizeBytes -and
        $windowsPartition[0].DiskNumber -eq $disk[0].DiskNumber -and
        $systemPartition[0].DiskNumber -eq $disk[0].DiskNumber -and
        (Test-PrimeDeploymentVerificationAccessPath `
            $Plan.Parameters.WindowsRoot $windowsPartition[0]) -and
        (Test-PrimeDeploymentVerificationAccessPath `
            $Plan.Parameters.SystemRoot $systemPartition[0])
    $checks.Add((New-PrimeDeploymentVerificationCheck `
        'StableTargetIdentity' $identityPassed `
        'Expected disk and both partition stable identities must remain uniquely attached.'))

    $evidencePassed = $false
    $evidenceDetail = 'Deployment evidence is missing or unreadable.'
    try {
        $evidence = Get-Content -LiteralPath $Plan.Parameters.EvidencePath -Raw `
            -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        $evidencePassed = $evidence.SchemaId -in $(if ($Workflow -eq 'Restore') { @('evac.restore-evidence','winpe-recovery.restore-evidence') } else { @('evac.deployment-evidence','winpe-recovery.deployment-evidence') }) -and
            $evidence.SchemaVersion -eq '1.0' -and
            ([string]$evidence.DeploymentOperationId).Equals(
                [string]$Plan.Parameters.DeploymentOperationId,
                [StringComparison]::OrdinalIgnoreCase) -and
            ([string]$evidence.DeploymentPlanFingerprint).Equals(
                [string]$Plan.Parameters.DeploymentPlanFingerprint,
                [StringComparison]::OrdinalIgnoreCase) -and
            ([string]$evidence.ImageSetId).Equals(
                [string]$Plan.Parameters.ExpectedImageSetId,
                [StringComparison]::OrdinalIgnoreCase) -and
            ([string]$evidence.ImageSha256).Equals(
                [string]$Plan.Parameters.ExpectedImageSha256,
                [StringComparison]::OrdinalIgnoreCase) -and
            [int]$evidence.ImageIndex -eq
                [int]$Plan.Parameters.ExpectedImageIndex -and
            ([string]$evidence.ManifestSha256).Equals(
                [string]$Plan.Parameters.ExpectedManifestSha256,
                [StringComparison]::OrdinalIgnoreCase) -and
            ([string]$evidence.TargetDiskStableId).Equals(
                [string]$Plan.Parameters.TargetDiskStableId,
                [StringComparison]::OrdinalIgnoreCase) -and
            ([string]$evidence.TargetWindowsPartitionStableId).Equals(
                [string]$Plan.Parameters.TargetWindowsPartitionStableId,
                [StringComparison]::OrdinalIgnoreCase) -and
            ([string]$evidence.TargetSystemPartitionStableId).Equals(
                [string]$Plan.Parameters.TargetSystemPartitionStableId,
                [StringComparison]::OrdinalIgnoreCase)
        $evidenceDetail = if ($evidencePassed) {
            'Evidence matches the exact deployment operation, plan fingerprint, Image Set, and image SHA-256.'
        }
        else { 'Deployment evidence does not match the verification plan.' }
    }
    catch { $evidenceDetail = $_.Exception.Message }
    $checks.Add((New-PrimeDeploymentVerificationCheck `
        'AppliedImageMetadata' $evidencePassed $evidenceDetail))

    $windowsRoot = [string]$Plan.Parameters.WindowsRoot
    $windowsFiles = @(
        'Windows/System32/Config/SYSTEM'
        'Windows/System32/Config/SOFTWARE'
        'Windows/System32/ntoskrnl.exe'
        'Windows/System32/winload.efi'
    )
    $missingWindows = @($windowsFiles | Where-Object {
            -not (Test-Path -LiteralPath (Join-Path $windowsRoot $_) -PathType Leaf)
        })
    $checks.Add((New-PrimeDeploymentVerificationCheck `
        'WindowsFilesystem' ($missingWindows.Count -eq 0) `
        $(if ($missingWindows.Count -eq 0) {
            'Core offline Windows files are present.'
        } else { 'Missing: ' + ($missingWindows -join ', ') })))

    $registryPassed = (Test-Path -LiteralPath `
        (Join-Path $windowsRoot 'Windows/System32/Config/SYSTEM') -PathType Leaf) -and
        (Test-Path -LiteralPath `
            (Join-Path $windowsRoot 'Windows/System32/Config/SOFTWARE') -PathType Leaf)
    $checks.Add((New-PrimeDeploymentVerificationCheck `
        'OfflineRegistryAndOperatingSystem' $registryPassed `
        'Offline registry hives were checked structurally and were not loaded.'))

    $systemRoot = [string]$Plan.Parameters.SystemRoot
    $bootFiles = @('EFI/Microsoft/Boot/bootmgfw.efi', 'EFI/Microsoft/Boot/BCD')
    $missingBoot = @($bootFiles | Where-Object {
            -not (Test-Path -LiteralPath (Join-Path $systemRoot $_) -PathType Leaf)
        })
    $checks.Add((New-PrimeDeploymentVerificationCheck `
        'UefiBootFilesAndBcd' ($missingBoot.Count -eq 0) `
        $(if ($missingBoot.Count -eq 0) {
            'UEFI boot manager and BCD files are present; BCD semantics were not inspected.'
        } else { 'Missing: ' + ($missingBoot -join ', ') })))

    $driverFiles = @(
        'Windows/System32/drivers/disk.sys'
        'Windows/System32/drivers/partmgr.sys'
        'Windows/System32/drivers/volmgr.sys'
    )
    $missingDrivers = @($driverFiles | Where-Object {
            -not (Test-Path -LiteralPath (Join-Path $windowsRoot $_) -PathType Leaf)
        })
    $checks.Add((New-PrimeDeploymentVerificationCheck `
        'BootCriticalDrivers' ($missingDrivers.Count -eq 0) `
        $(if ($missingDrivers.Count -eq 0) {
            'Required boot-critical driver files are present.'
        } else { 'Missing: ' + ($missingDrivers -join ', ') })))

    if ($Workflow -eq 'Restore') {
        $bcdPassed=$false
        $bcdDetail='Offline BCD could not be inspected.'
        try {
            $bcd=Invoke-PrimeBcdStoreInspection -BcdPath (Join-Path $systemRoot 'EFI/Microsoft/Boot/BCD')
            $bcdPassed=$bcd -match '(?i)\\Windows\\System32\\winload\.efi'
            $bcdDetail=if ($bcdPassed) { 'The selected offline BCD contains a Windows EFI loader entry. Boot remains untested.' } else { 'No Windows EFI loader entry was found in the selected BCD.' }
        } catch { $bcdDetail=$_.Exception.Message }
        $checks.Add((New-PrimeDeploymentVerificationCheck 'OfflineBcdLoaderEntry' $bcdPassed $bcdDetail))
    }
    $passed = @($checks | Where-Object { -not $_.Passed }).Count -eq 0
    return New-PrimeOperationResult `
        -OperationId $Plan.OperationId `
        -OperationType $Plan.OperationType `
        -Status $(if ($passed) { 'Succeeded' } else { 'Failed' }) `
        -ProviderId $Plan.ProviderId `
        -Data ([pscustomobject][ordered]@{
            Passed = $passed
            Assertion = $(if ($passed) {
                [string]$Plan.Parameters.SuccessAssertion
            } else { if ($Workflow -eq 'Restore') { 'OfflineVolumeRestoreVerification: Failed' } else { 'OfflineDeploymentVerification: Failed' } })
            Checks = $checks.ToArray()
            BootTested = $false
        }) `
        -Errors $(if ($passed) { @() } else { @((New-PrimeOperationError `
            -Code 'Deployment.VerificationFailed' `
            -Category Validation `
            -Stage VerifyOfflineDeployment `
            -Message 'One or more offline deployment verification checks failed.')) }) `
        -Warnings @('Structural offline verification does not prove that Windows boots.')
}


function Test-PrimeOfflineDeployment {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Plan)
    Test-PrimeOfflineImageApplication @PSBoundParameters -Workflow Deployment
}

function Test-PrimeOfflineVolumeRestore {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$Plan)
    Test-PrimeOfflineImageApplication @PSBoundParameters -Workflow Restore
}
Export-ModuleMember -Function @('Test-PrimeOfflineDeployment','Test-PrimeOfflineVolumeRestore')
