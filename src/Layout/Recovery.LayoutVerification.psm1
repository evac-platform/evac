#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$srcRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $srcRoot 'Core/Operations/Recovery.Core.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Storage/Recovery.Storage.psd1') -ErrorAction Stop

function New-RecoveryLayoutVerificationCheck {
    param ([string]$Name, [bool]$Passed, [string]$Detail)
    return [pscustomobject][ordered]@{ Name = $Name; Passed = $Passed; Detail = $Detail }
}

function Test-RecoveryGptDiskLayout {
    <# .SYNOPSIS Verifies one exact planned GPT layout without mutation. #>
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$Plan)

    if ($Plan.SchemaId -ne 'winpe-recovery.operation-plan' -or
            $Plan.SchemaVersion -ne '1.0' -or
            $Plan.OperationType -ne 'VerifyGptDiskLayout' -or
            $Plan.IsMutating) {
        throw 'Verification requires a supported read-only GPT layout plan.'
    }
    $checks = New-Object System.Collections.Generic.List[object]
    $inventory = Get-RecoveryStorageInventory
    $disks = @($inventory.Disks | Where-Object {
            -not [string]::IsNullOrWhiteSpace([string]$_.StableId) -and
            ([string]$_.StableId).Equals(
                [string]$Plan.Parameters.TargetDiskStableId,
                [StringComparison]::OrdinalIgnoreCase)
        })
    $diskIdentity = $disks.Count -eq 1 -and
        [UInt64]$disks[0].SizeBytes -eq
            [UInt64]$Plan.Parameters.ExpectedDiskSizeBytes
    $checks.Add((New-RecoveryLayoutVerificationCheck `
        StableDiskIdentity $diskIdentity `
        'The exact stable disk identity and size must remain unique.'))
    $gpt = $disks.Count -eq 1 -and $disks[0].PartitionStyle -eq 'GPT'
    $checks.Add((New-RecoveryLayoutVerificationCheck `
        GptPartitionStyle $gpt 'The selected disk must use GPT.'))

    $actual = if ($disks.Count -eq 1) {
        @($inventory.Partitions | Where-Object {
                $_.DiskNumber -eq $disks[0].DiskNumber
            } | Sort-Object OffsetBytes)
    }
    else { @() }
    $expected = @($Plan.Parameters.ExpectedPartitions | Sort-Object Order)
    $geometryPassed = $actual.Count -eq $expected.Count
    $typesPassed = $geometryPassed
    $filesystemsPassed = $geometryPassed
    $winRePassed = $true
    $details = New-Object System.Collections.Generic.List[string]
    if ($geometryPassed) {
        for ($index = 0; $index -lt $expected.Count; $index++) {
            $wanted = $expected[$index]
            $found = $actual[$index]
            if ([UInt64]$found.SizeBytes -ne [UInt64]$wanted.SizeBytes) {
                $geometryPassed = $false
                $details.Add("Partition $($index + 1) size differs from role $($wanted.Role).")
            }
            if (-not ([string]$found.GptType).Equals(
                    [string]$wanted.GptType,
                    [StringComparison]::OrdinalIgnoreCase)) {
                $typesPassed = $false
                $details.Add("Partition $($index + 1) GPT type differs from role $($wanted.Role).")
            }
            $wantedFileSystem = [string]$wanted.Filesystem
            $foundFileSystem = [string]$found.FileSystem
            if (-not $wantedFileSystem.Equals(
                    $foundFileSystem,
                    [StringComparison]::OrdinalIgnoreCase)) {
                $filesystemsPassed = $false
                $details.Add("Partition $($index + 1) filesystem differs from role $($wanted.Role).")
            }
            if ($wanted.Role -eq 'WinRE' -and
                    (-not $found.IsHidden -or -not $found.NoDefaultDriveLetter)) {
                $winRePassed = $false
                $details.Add('WinRE is not hidden with its default drive letter disabled.')
            }
        }
    }
    else {
        $typesPassed = $false
        $filesystemsPassed = $false
        $winRePassed = $false
        $details.Add('Actual partition count differs from the plan.')
    }
    $detail = if ($details.Count) { $details -join ' ' } else {
        'Partition order and normalized properties match the exact plan.'
    }
    $checks.Add((New-RecoveryLayoutVerificationCheck `
        PartitionOrderRolesAndSizes $geometryPassed $detail))
    $checks.Add((New-RecoveryLayoutVerificationCheck `
        PartitionTypeGuids $typesPassed $detail))
    $checks.Add((New-RecoveryLayoutVerificationCheck `
        Filesystems $filesystemsPassed $detail))
    $checks.Add((New-RecoveryLayoutVerificationCheck `
        WinReAttributes $winRePassed $detail))

    $passed = @($checks | Where-Object { -not $_.Passed }).Count -eq 0
    $resultParameters = @{
        OperationId = $Plan.OperationId
        OperationType = 'VerifyGptDiskLayout'
        Status = if ($passed) { 'Succeeded' } else { 'Failed' }
        ProviderId = $Plan.ProviderId
        Data = [pscustomobject][ordered]@{
            Passed = $passed
            Assertion = if ($passed) {
                [string]$Plan.Parameters.SuccessAssertion
            } else { 'DiskLayoutVerification: Failed' }
            Checks = $checks.ToArray()
            ImageDeployed = $false
            BootTested = $false
        }
        Warnings = @('Layout verification does not imply image deployment or boot success.')
    }
    if (-not $passed) {
        $resultParameters.Errors = @((New-RecoveryOperationError `
            -Code 'Layout.VerificationFailed' `
            -Category Validation `
            -Stage VerifyGptDiskLayout `
            -Message 'One or more GPT layout verification checks failed.'))
    }
    return New-RecoveryOperationResult @resultParameters
}

Export-ModuleMember -Function 'Test-RecoveryGptDiskLayout'
