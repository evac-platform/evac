#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$srcRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $srcRoot 'Core/Operations/Prime.Core.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Storage/Prime.Storage.psd1') -ErrorAction Stop

function New-PrimeBootRepairCheck {
    param ([string]$Name, [bool]$Passed, [string]$Detail)
    return [pscustomobject][ordered]@{ Name = $Name; Passed = $Passed; Detail = $Detail }
}

function Test-PrimeBootRepairVerificationAccessPath {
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

function Invoke-PrimeBcdStoreInspection {
    <# .SYNOPSIS Enumerates one explicit offline BCD store without mutation. #>
    [CmdletBinding()]
    param ([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$BcdPath)
    $resolved = [IO.Path]::GetFullPath($BcdPath)
    if (-not (Test-Path -LiteralPath $resolved -PathType Leaf)) {
        throw "The explicit BCD store was not found: $resolved"
    }
    $command = Get-Command -Name 'bcdedit.exe' -ErrorAction SilentlyContinue
    if ($null -eq $command) { throw 'BCDEdit is unavailable.' }
    $output = @(& $command /store $resolved /enum all /v 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw "BCDEdit read-only inspection failed with exit code $LASTEXITCODE."
    }
    return ($output | ForEach-Object { [string]$_ }) -join [Environment]::NewLine
}

function Test-PrimeUefiBootRepair {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$Plan)
    if ($Plan.SchemaId -notin @('evac.operation-plan','winpe-recovery.operation-plan') -or
            $Plan.SchemaVersion -ne '1.0' -or
            $Plan.OperationType -ne 'VerifyUefiBootRepair' -or
            $Plan.IsMutating) {
        throw 'Verification requires a supported read-only UEFI boot-repair plan.'
    }
    $checks = New-Object System.Collections.Generic.List[object]
    $inventory = Get-PrimeStorageInventory
    $disk = @($inventory.Disks | Where-Object {
            -not [string]::IsNullOrWhiteSpace([string]$_.StableId) -and
            ([string]$_.StableId).Equals(
                [string]$Plan.Parameters.TargetDiskStableId,
                [StringComparison]::OrdinalIgnoreCase)
        })
    $partitions = @($inventory.Partitions | Where-Object {
            -not [string]::IsNullOrWhiteSpace([string]$_.StableId)
        })
    $windows = @($partitions | Where-Object {
            ([string]$_.StableId).Equals(
                [string]$Plan.Parameters.WindowsPartitionStableId,
                [StringComparison]::OrdinalIgnoreCase)
        })
    $system = @($partitions | Where-Object {
            ([string]$_.StableId).Equals(
                [string]$Plan.Parameters.SystemPartitionStableId,
                [StringComparison]::OrdinalIgnoreCase)
        })
    $identityPassed = $disk.Count -eq 1 -and $windows.Count -eq 1 -and
        $system.Count -eq 1 -and $windows[0].DiskNumber -eq $disk[0].DiskNumber -and
        $system[0].DiskNumber -eq $disk[0].DiskNumber -and
        (Test-PrimeBootRepairVerificationAccessPath `
            $Plan.Parameters.WindowsRoot $windows[0]) -and
        (Test-PrimeBootRepairVerificationAccessPath `
            $Plan.Parameters.SystemRoot $system[0])
    $checks.Add((New-PrimeBootRepairCheck `
        StableTargetIdentity $identityPassed `
        'Expected disk and partition identities must remain uniquely attached.'))

    $windowsLoader = Join-Path $Plan.Parameters.WindowsRoot 'Windows/System32/winload.efi'
    $bootManager = Join-Path $Plan.Parameters.SystemRoot 'EFI/Microsoft/Boot/bootmgfw.efi'
    $bcdPath = Join-Path $Plan.Parameters.SystemRoot 'EFI/Microsoft/Boot/BCD'
    $loaderPresent = Test-Path -LiteralPath $windowsLoader -PathType Leaf
    $managerPresent = Test-Path -LiteralPath $bootManager -PathType Leaf
    $bcdPresent = Test-Path -LiteralPath $bcdPath -PathType Leaf
    $checks.Add((New-PrimeBootRepairCheck OfflineWindowsLoader $loaderPresent $windowsLoader))
    $checks.Add((New-PrimeBootRepairCheck UefiBootManager $managerPresent $bootManager))
    $checks.Add((New-PrimeBootRepairCheck BcdStore $bcdPresent $bcdPath))

    $loaderEntry = $false
    $bcdDetail = 'BCD store is absent.'
    if ($bcdPresent) {
        try {
            $bcdText = Invoke-PrimeBcdStoreInspection -BcdPath $bcdPath
            $loaderEntry = $bcdText -match '(?i)\\Windows\\System32\\winload\.efi'
            $bcdDetail = if ($loaderEntry) {
                'BCDEdit enumeration contains an offline Windows loader path.'
            }
            else { 'BCDEdit enumeration contains no Windows loader path.' }
        }
        catch { $bcdDetail = $_.Exception.Message }
    }
    $checks.Add((New-PrimeBootRepairCheck BcdWindowsLoaderEntry $loaderEntry $bcdDetail))
    $passed = @($checks | Where-Object { -not $_.Passed }).Count -eq 0
    return New-PrimeOperationResult `
        -OperationId $Plan.OperationId `
        -OperationType VerifyUefiBootRepair `
        -Status $(if ($passed) { 'Succeeded' } else { 'Failed' }) `
        -ProviderId $Plan.ProviderId `
        -Data ([pscustomobject][ordered]@{
            Passed = $passed
            Assertion = $(if ($passed) {
                [string]$Plan.Parameters.SuccessAssertion
            } else { 'OfflineBootRepairVerification: Failed' })
            Checks = $checks.ToArray()
            BootTested = $false
        }) `
        -Errors $(if ($passed) { @() } else { @((New-PrimeOperationError `
            -Code 'BootRepair.VerificationFailed' `
            -Category Validation `
            -Stage VerifyUefiBootRepair `
            -Message 'One or more offline UEFI boot-repair checks failed.')) }) `
        -Warnings @('Offline BCD verification does not prove that Windows boots.')
}

Export-ModuleMember -Function @(
    'Invoke-PrimeBcdStoreInspection'
    'Test-PrimeUefiBootRepair'
)
