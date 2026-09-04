#Requires -Version 5.1

[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param (
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$IntegrationRoot,
    [Parameter(Mandatory)][ValidateSet('Prepare','Execute')][string]$Mode,
    [ValidateRange(1024, 65536)][int]$VhdSizeMegabytes = 2048,
    [UInt64]$WindowsPartitionSizeBytes = [UInt64]1073741824,
    [string]$ConfirmedTargetStableId,
    [string]$ConfirmationText,
    [switch]$ConfirmIntegrationRun
)

$ErrorActionPreference = 'Stop'
$markerName = '.winpe-recovery-layout-integration'
$markerContent = 'WINPE_RECOVERY_DISPOSABLE_LAYOUT_ROOT'
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))

function Resolve-LayoutIntegrationPath {
    param ([Parameter(Mandatory)][string]$Path)
    $expanded = [Environment]::ExpandEnvironmentVariables($Path)
    if (-not [IO.Path]::IsPathRooted($expanded)) {
        $expanded = Join-Path (Get-Location).ProviderPath $expanded
    }
    return [IO.Path]::GetFullPath($expanded)
}

function Test-LayoutIntegrationAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-LayoutIntegrationDisk {
    param ([Parameter(Mandatory)][string]$ImagePath)
    $image = Get-DiskImage -ImagePath $ImagePath -ErrorAction Stop
    if (-not $image.Attached) { return $null }
    $disks = @($image | Get-Disk -ErrorAction Stop)
    if ($disks.Count -ne 1) {
        throw 'The exact disposable VHD does not resolve to one unique disk.'
    }
    return $disks[0]
}

$resolvedRoot = Resolve-LayoutIntegrationPath -Path $IntegrationRoot
if (-not [IO.Directory]::Exists($resolvedRoot)) {
    throw "Disposable layout integration root was not found: $resolvedRoot"
}
if ($resolvedRoot -eq [IO.Path]::GetPathRoot($resolvedRoot) -or
        $resolvedRoot.Equals($repositoryRoot, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'The layout integration root cannot be a filesystem or repository root.'
}
$markerPath = Join-Path $resolvedRoot $markerName
if (-not [IO.File]::Exists($markerPath) -or
        [IO.File]::ReadAllText($markerPath).Trim() -ne $markerContent) {
    throw "Layout integration root is not marked with '$markerContent'."
}
if (-not (Test-LayoutIntegrationAdministrator)) {
    throw 'Layout integration requires an elevated Windows PowerShell session.'
}

$vhdPath = Join-Path $resolvedRoot 'layout-target.vhdx'
if ($Mode -eq 'Prepare') {
    if ([IO.File]::Exists($vhdPath)) {
        throw "Disposable VHD already exists and will not be replaced: $vhdPath"
    }
    if (-not $ConfirmIntegrationRun) {
        throw 'No fixture was created. Rerun with -ConfirmIntegrationRun after reviewing the exact VHD path.'
    }
    if (-not $PSCmdlet.ShouldProcess(
            $vhdPath,
            "Create and attach a new $VhdSizeMegabytes MB disposable dynamic VHDX")) {
        return
    }
    $diskpartScript = Join-Path $resolvedRoot 'create-layout-target.txt'
    if ([IO.File]::Exists($diskpartScript)) {
        throw "Disposable DiskPart input already exists: $diskpartScript"
    }
    $escapedVhdPath = $vhdPath.Replace('"', '""')
    [IO.File]::WriteAllLines(
        $diskpartScript,
        @(
            "create vdisk file=`"$escapedVhdPath`" maximum=$VhdSizeMegabytes type=expandable"
            'exit'
        ),
        (New-Object Text.UTF8Encoding($false)))
    $diskpartOutput = & diskpart.exe /s $diskpartScript 2>&1
    if ($LASTEXITCODE -ne 0 -or -not [IO.File]::Exists($vhdPath)) {
        throw "DiskPart did not create the disposable VHDX. $($diskpartOutput -join ' ')"
    }
    $image = Mount-DiskImage `
        -ImagePath $vhdPath `
        -NoDriveLetter `
        -PassThru `
        -ErrorAction Stop
    $disk = Get-LayoutIntegrationDisk -ImagePath $vhdPath
    Initialize-Disk `
        -Number $disk.Number `
        -PartitionStyle GPT `
        -ErrorAction Stop | Out-Null
    $disk = Get-LayoutIntegrationDisk -ImagePath $vhdPath
    New-Partition `
        -DiskNumber $disk.Number `
        -Size ([UInt64]67108864) `
        -ErrorAction Stop | Out-Null
    $disk = Get-LayoutIntegrationDisk -ImagePath $vhdPath
    $inventoryModule = Join-Path $repositoryRoot 'src/Storage/Recovery.Storage.psd1'
    Import-Module $inventoryModule -Force -ErrorAction Stop
    $normalized = @(Get-RecoveryDisk | Where-Object {
            $_.DiskNumber -eq $disk.Number
        })
    if ($normalized.Count -ne 1 -or
            [string]::IsNullOrWhiteSpace([string]$normalized[0].StableId)) {
        throw 'The disposable VHD did not expose one stable disk identity.'
    }
    return [pscustomobject][ordered]@{
        Status = 'Prepared'
        VhdPath = $vhdPath
        DiskStableId = [string]$normalized[0].StableId
        DiskNumberForDisplayOnly = $disk.Number
        RequiredExecutionConfirmation = "ERASE $($normalized[0].StableId)"
    }
}

if (-not [IO.File]::Exists($vhdPath)) {
    throw "Prepared disposable VHD was not found: $vhdPath"
}
$diskImage = Get-DiskImage -ImagePath $vhdPath -ErrorAction Stop
if (-not $diskImage.Attached) {
    [void](Mount-DiskImage `
        -ImagePath $vhdPath `
        -NoDriveLetter `
        -PassThru `
        -ErrorAction Stop)
}
$nativeDisk = Get-LayoutIntegrationDisk -ImagePath $vhdPath
Import-Module (Join-Path $repositoryRoot 'src/Storage/Recovery.Storage.psd1') -Force
Import-Module (Join-Path $repositoryRoot 'src/Layout/Recovery.LayoutPlanning.psd1') -Force
Import-Module (Join-Path $repositoryRoot 'src/Layout/Recovery.LayoutExecution.psd1') -Force
Import-Module (Join-Path $repositoryRoot 'src/Layout/Recovery.LayoutVerification.psd1') -Force
Import-Module (Join-Path $repositoryRoot 'src/Core/Confirmation/Recovery.Confirmation.psd1') -Force
$inventory = Get-RecoveryStorageInventory
$target = @($inventory.Disks | Where-Object {
        $_.DiskNumber -eq $nativeDisk.Number
    })
if ($target.Count -ne 1 -or
        [string]::IsNullOrWhiteSpace([string]$target[0].StableId)) {
    throw 'The exact disposable VHD does not have one normalized stable identity.'
}
$stableId = [string]$target[0].StableId
if (-not $ConfirmIntegrationRun -or
        -not [string]::Equals(
            $ConfirmedTargetStableId,
            $stableId,
            [StringComparison]::Ordinal) -or
        -not [string]::Equals(
            $ConfirmationText,
            "ERASE $stableId",
            [StringComparison]::Ordinal)) {
    throw "No layout mutation occurred. Supply -ConfirmIntegrationRun, -ConfirmedTargetStableId '$stableId', and -ConfirmationText 'ERASE $stableId'."
}
$snapshot = [pscustomobject][ordered]@{
    StableId = $stableId
    SizeBytes = [UInt64]$target[0].SizeBytes
    PartitionStyle = [string]$target[0].PartitionStyle
    IsBoot = [bool]$target[0].IsBoot
    IsSystem = [bool]$target[0].IsSystem
    IsReadOnly = [bool]$target[0].IsReadOnly
    IsOffline = [bool]$target[0].IsOffline
    Partitions = @($inventory.Partitions | Where-Object {
            $_.DiskNumber -eq $nativeDisk.Number
        } | ForEach-Object {
            [pscustomobject]@{
                StableId = [string]$_.StableId
                OffsetBytes = [UInt64]$_.OffsetBytes
                SizeBytes = [UInt64]$_.SizeBytes
                Type = [string]$_.Type
            }
        })
}
$imageSetId = [Guid]::NewGuid()
$layout = [pscustomobject][ordered]@{
    SchemaId = 'winpe-recovery.image-set-layout'
    SchemaVersion = '1.0'
    ImageSetId = $imageSetId.ToString()
    LayoutKind = 'SemanticDisk'
    BootMode = 'UEFI'
    PartitionStyle = 'GPT'
    Partitions = @(
        [pscustomobject]@{ Order = 1; Role = 'EFI'; SizeBytes = [UInt64]104857600; Filesystem = 'FAT32' }
        [pscustomobject]@{ Order = 2; Role = 'MSR'; SizeBytes = [UInt64]16777216; Filesystem = $null }
        [pscustomobject]@{ Order = 3; Role = 'Windows'; SizeBytes = $WindowsPartitionSizeBytes; Filesystem = 'NTFS' }
    )
}
$plan = New-RecoveryBareMetalLayoutPlan `
    -TargetDiskStableId $stableId `
    -TargetDiskSnapshot $snapshot `
    -ImageSetId $imageSetId `
    -DesiredLayout $layout `
    -ProviderId microsoft.storage
$challenge = New-RecoveryOperationConfirmationChallenge -OperationPlan $plan
if (-not $PSCmdlet.ShouldProcess(
        $stableId,
        'Execute the exact confirmed disposable-VHD GPT reconstruction plan')) {
    return $plan
}
$execution = Invoke-RecoveryGptLayoutReconstruction `
    -Plan $plan `
    -Challenge $challenge `
    -ConfirmedPlanId $plan.OperationId `
    -ConfirmationText $ConfirmationText `
    -Confirm:$false
if ($execution.Status -ne 'SucceededWithWarnings') {
    throw 'Disposable GPT reconstruction did not complete successfully.'
}
$verification = Test-RecoveryGptDiskLayout `
    -Plan $execution.Data.VerificationPlan
if (-not $verification.Data.Passed) {
    throw 'Disposable GPT reconstruction failed read-only verification.'
}
return [pscustomobject][ordered]@{
    Status = 'Completed'
    VhdPath = $vhdPath
    DiskStableId = $stableId
    Execution = $execution
    Verification = $verification
    BootTested = $false
}
