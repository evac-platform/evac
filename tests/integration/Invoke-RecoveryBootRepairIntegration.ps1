#Requires -Version 5.1

[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param (
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$IntegrationRoot,
    [Parameter(Mandatory)][ValidateSet('Prepare','Execute','Verify')][string]$Mode,
    [string]$SourceDeploymentRoot,
    [Guid]$ConfirmedPlanId,
    [string]$ConfirmationText,
    [switch]$ConfirmIntegrationRun
)

$ErrorActionPreference = 'Stop'
$markerName = '.winpe-recovery-boot-repair-integration'
$markerContent = 'WINPE_RECOVERY_DISPOSABLE_BOOT_REPAIR_ROOT'
$deploymentMarkerName = '.winpe-recovery-deployment-integration'
$deploymentMarkerContent = 'WINPE_RECOVERY_DISPOSABLE_DEPLOYMENT_ROOT'
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))

function Resolve-BootRepairIntegrationPath {
    param ([Parameter(Mandatory)][string]$Path)
    $expanded = [Environment]::ExpandEnvironmentVariables($Path)
    if (-not [IO.Path]::IsPathRooted($expanded)) {
        $expanded = Join-Path (Get-Location).ProviderPath $expanded
    }
    return [IO.Path]::GetFullPath($expanded)
}

function Test-BootRepairIntegrationAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-BootRepairIntegrationDisk {
    param ([Parameter(Mandatory)][string]$ImagePath)
    $image = Get-DiskImage -ImagePath $ImagePath -ErrorAction Stop
    if (-not $image.Attached) { return $null }
    $disks = @($image | Get-Disk -ErrorAction Stop)
    if ($disks.Count -ne 1) {
        throw 'The exact disposable boot-repair VHD does not resolve to one unique disk.'
    }
    return $disks[0]
}

function Assert-BootRepairIntegrationSafeTarget {
    param (
        [Parameter(Mandatory)][object]$Disk,
        [Parameter(Mandatory)][object]$WindowsPartition,
        [Parameter(Mandatory)][object]$SystemPartition
    )
    if ([string]$Disk.BusType -ne 'File Backed Virtual') {
        throw 'The boot-repair target is not an isolated file-backed virtual disk.'
    }
    foreach ($target in @($Disk, $WindowsPartition, $SystemPartition)) {
        $addressable = $target.PSObject.Properties['AddressableForMutation']
        if ($null -eq $addressable -or $addressable.Value -isnot [bool] -or
                -not [bool]$addressable.Value) {
            throw 'A boot-repair target is not explicitly addressable for mutation.'
        }
        foreach ($name in @('IsBoot','IsSystem','IsReadOnly','IsOffline')) {
            $property = $target.PSObject.Properties[$name]
            if ($null -eq $property -or $property.Value -isnot [bool] -or
                    [bool]$property.Value) {
                throw "A boot-repair target has unsafe or unknown state: $name."
            }
        }
    }
    if ([string]$WindowsPartition.PartitionRole -ne 'BasicData' -or
            [string]$SystemPartition.PartitionRole -ne 'EfiSystem') {
        throw 'The boot-repair target does not have the required data and EFI roles.'
    }
}

function Add-BootRepairIntegrationAccessPath {
    param (
        [Parameter(Mandatory)][object]$Partition,
        [Parameter(Mandatory)][string]$Root
    )
    [void][IO.Directory]::CreateDirectory($Root)
    $accessPath = [IO.Path]::GetFullPath($Root).TrimEnd('\') + '\'
    if ($accessPath -notin @($Partition.AccessPaths)) {
        Add-PartitionAccessPath -DiskNumber $Partition.DiskNumber `
            -PartitionNumber $Partition.PartitionNumber `
            -AccessPath $accessPath -ErrorAction Stop
    }
}

$resolvedRoot = Resolve-BootRepairIntegrationPath -Path $IntegrationRoot
if (-not [IO.Directory]::Exists($resolvedRoot)) {
    throw "Disposable boot-repair integration root was not found: $resolvedRoot"
}
if ($resolvedRoot -eq [IO.Path]::GetPathRoot($resolvedRoot) -or
        $resolvedRoot.Equals($repositoryRoot, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'The boot-repair integration root cannot be a filesystem or repository root.'
}
$markerPath = Join-Path $resolvedRoot $markerName
if (-not [IO.File]::Exists($markerPath) -or
        [IO.File]::ReadAllText($markerPath).Trim() -ne $markerContent) {
    throw "Boot-repair integration root is not marked with '$markerContent'."
}
if (-not (Test-BootRepairIntegrationAdministrator)) {
    throw 'Boot-repair integration requires an elevated Windows PowerShell session.'
}

$vhdPath = Join-Path $resolvedRoot 'boot-repair-target.vhdx'
$windowsRoot = Join-Path $resolvedRoot 'windows-mount'
$systemRoot = Join-Path $resolvedRoot 'system-mount'
$fixtureEvidencePath = Join-Path $resolvedRoot 'boot-repair-fixture.clixml'
$diagnosisPath = Join-Path $resolvedRoot 'boot-diagnosis.clixml'
$planPath = Join-Path $resolvedRoot 'boot-repair-plan.clixml'
$challengePath = Join-Path $resolvedRoot 'boot-repair-challenge.clixml'
$executionResultPath = Join-Path $resolvedRoot 'boot-repair-execution-result.clixml'
$verificationPlanPath = Join-Path $resolvedRoot 'boot-repair-verification-plan.clixml'
$verificationResultPath = Join-Path $resolvedRoot 'boot-repair-verification-result.clixml'

Import-Module (Join-Path $repositoryRoot 'src/Storage/Recovery.Storage.psd1') -Force
Import-Module (Join-Path $repositoryRoot 'src/BootRepair/Recovery.BootRepairPlanning.psd1') -Force
Import-Module (Join-Path $repositoryRoot 'src/BootRepair/Recovery.BootRepairExecution.psd1') -Force
Import-Module (Join-Path $repositoryRoot 'src/BootRepair/Recovery.BootRepairVerification.psd1') -Force
Import-Module (Join-Path $repositoryRoot 'src/Core/Confirmation/Recovery.Confirmation.psd1') -Force

if ($Mode -eq 'Prepare') {
    if ([string]::IsNullOrWhiteSpace($SourceDeploymentRoot)) {
        throw 'Prepare requires the explicit root of a completed deployment integration fixture.'
    }
    foreach ($path in @($vhdPath, $windowsRoot, $systemRoot,
            $fixtureEvidencePath, $diagnosisPath, $planPath, $challengePath,
            $executionResultPath, $verificationPlanPath,
            $verificationResultPath)) {
        if (Test-Path -LiteralPath $path) {
            throw "Disposable boot-repair fixture path already exists and will not be replaced: $path"
        }
    }
    $sourceRoot = Resolve-BootRepairIntegrationPath -Path $SourceDeploymentRoot
    if (-not [IO.Directory]::Exists($sourceRoot) -or
            $sourceRoot.Equals(
                $resolvedRoot,
                [StringComparison]::OrdinalIgnoreCase) -or
            $sourceRoot.StartsWith(
                $resolvedRoot.TrimEnd('\') + '\',
                [StringComparison]::OrdinalIgnoreCase) -or
            $resolvedRoot.StartsWith(
                $sourceRoot.TrimEnd('\') + '\',
                [StringComparison]::OrdinalIgnoreCase)) {
        throw 'The source deployment root and boot-repair target root must be independent.'
    }
    $sourceMarker = Join-Path $sourceRoot $deploymentMarkerName
    if (-not [IO.File]::Exists($sourceMarker) -or
            [IO.File]::ReadAllText($sourceMarker).Trim() -ne
                $deploymentMarkerContent) {
        throw 'The source is not an explicitly marked deployment integration fixture.'
    }
    $sourceVhd = Join-Path $sourceRoot 'deployment-target.vhdx'
    $sourceVerificationPath = Join-Path $sourceRoot `
        'deployment-verification-result.clixml'
    if (-not [IO.File]::Exists($sourceVhd) -or
            -not [IO.File]::Exists($sourceVerificationPath)) {
        throw 'The source deployment VHD or retained verification result is missing.'
    }
    $sourceVerification = Import-Clixml -LiteralPath $sourceVerificationPath
    if ($sourceVerification.Status -ne 'Succeeded' -or
            -not [bool]$sourceVerification.Data.Passed -or
            [string]$sourceVerification.Data.Assertion -ne
                'OfflineDeploymentVerification: Passed') {
        throw 'The source deployment fixture did not pass retained structural verification.'
    }
    $sourceImage = Get-DiskImage -ImagePath $sourceVhd -ErrorAction Stop
    if ($sourceImage.Attached) {
        throw 'The source deployment VHD must be detached before it can be copied.'
    }
    if (-not $ConfirmIntegrationRun) {
        throw 'No fixture was created. Rerun with -ConfirmIntegrationRun after reviewing the exact source and copied target paths.'
    }
    if (-not $PSCmdlet.ShouldProcess(
            $vhdPath,
            'Copy the verified deployment VHDX and stage a recoverable missing-BCD fixture')) {
        return
    }
    $sourceHashBefore = (Get-FileHash -LiteralPath $sourceVhd `
            -Algorithm SHA256).Hash.ToLowerInvariant()
    Copy-Item -LiteralPath $sourceVhd -Destination $vhdPath -ErrorAction Stop
    $sourceHashAfter = (Get-FileHash -LiteralPath $sourceVhd `
            -Algorithm SHA256).Hash.ToLowerInvariant()
    $copyHash = (Get-FileHash -LiteralPath $vhdPath `
            -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($sourceHashBefore -ne $sourceHashAfter -or
            $sourceHashBefore -ne $copyHash) {
        throw 'The source deployment VHD changed or its copied hash does not match.'
    }
    [void](Mount-DiskImage -ImagePath $vhdPath -NoDriveLetter `
        -PassThru -ErrorAction Stop)
    $nativeDisk = Get-BootRepairIntegrationDisk -ImagePath $vhdPath
    if ($nativeDisk.IsBoot -or $nativeDisk.IsSystem -or
            [string]$nativeDisk.BusType -ne 'File Backed Virtual') {
        throw 'The copied fixture is not an isolated non-system file-backed VHD.'
    }
    $inventory = Get-RecoveryStorageInventory
    $targetDisk = @($inventory.Disks | Where-Object {
            $_.DiskNumber -eq $nativeDisk.Number -and
            -not [string]::IsNullOrWhiteSpace([string]$_.StableId)
        })
    $windows = @($inventory.Partitions | Where-Object {
            $_.DiskNumber -eq $nativeDisk.Number -and
            [string]$_.PartitionRole -eq 'BasicData'
        })
    $system = @($inventory.Partitions | Where-Object {
            $_.DiskNumber -eq $nativeDisk.Number -and
            [string]$_.PartitionRole -eq 'EfiSystem'
        })
    if ($targetDisk.Count -ne 1 -or $windows.Count -ne 1 -or
            $system.Count -ne 1) {
        throw 'The copied fixture does not expose one disk, data partition, and EFI partition.'
    }
    Assert-BootRepairIntegrationSafeTarget -Disk $targetDisk[0] `
        -WindowsPartition $windows[0] -SystemPartition $system[0]
    Add-BootRepairIntegrationAccessPath -Partition $windows[0] -Root $windowsRoot
    Add-BootRepairIntegrationAccessPath -Partition $system[0] -Root $systemRoot
    foreach ($relative in @(
            'Windows/System32/Config/SYSTEM'
            'Windows/System32/Config/SOFTWARE'
            'Windows/System32/winload.efi'
            'Windows/System32/ntoskrnl.exe'
        )) {
        if (-not (Test-Path -LiteralPath (Join-Path $windowsRoot $relative) `
                -PathType Leaf)) {
            throw "The copied deployment lacks required Windows content: $relative"
        }
    }
    $bcdPath = Join-Path $systemRoot 'EFI/Microsoft/Boot/BCD'
    $savedBcdPath = Join-Path $systemRoot 'EFI/Microsoft/Boot/BCD.pre-repair'
    if (-not (Test-Path -LiteralPath $bcdPath -PathType Leaf) -or
            (Test-Path -LiteralPath $savedBcdPath)) {
        throw 'The copied deployment must contain one BCD store and no prior repair backup.'
    }
    Move-Item -LiteralPath $bcdPath -Destination $savedBcdPath -ErrorAction Stop
    $layout = [pscustomobject][ordered]@{
        DiskStableId = [string]$targetDisk[0].StableId
        PartitionStyle = 'GPT'
        BootMode = 'UEFI'
        Partitions = @(
            [pscustomobject]@{
                Role = 'Windows'
                PartitionStableId = [string]$windows[0].StableId
            }
            [pscustomobject]@{
                Role = 'System'
                PartitionStableId = [string]$system[0].StableId
            }
        )
    }
    $diagnosis = Get-RecoveryBootDiagnosis `
        -DiskStableId $targetDisk[0].StableId `
        -WindowsPartitionStableId $windows[0].StableId `
        -WindowsRoot $windowsRoot `
        -SystemPartitionStableId $system[0].StableId `
        -SystemRoot $systemRoot `
        -LayoutSnapshot $layout
    if ($diagnosis.State -ne 'Repairable' -or
            $diagnosis.Evidence.BcdStorePresent) {
        throw 'The copied target did not produce the expected missing-BCD repairable diagnosis.'
    }
    $plan = New-RecoveryBootRepairPlan -Diagnosis $diagnosis `
        -ProviderId microsoft.bcdboot
    $challenge = New-RecoveryOperationConfirmationChallenge -OperationPlan $plan
    $fixtureEvidence = [pscustomobject][ordered]@{
        SourceDeploymentRoot = $sourceRoot
        SourceVhdPath = $sourceVhd
        SourceSha256Before = $sourceHashBefore
        SourceSha256After = $sourceHashAfter
        CopiedVhdPath = $vhdPath
        CopiedSha256BeforeFixtureMutation = $copyHash
        SavedBcdPath = $savedBcdPath
        SourceUnchanged = $sourceHashBefore -eq $sourceHashAfter
        BootTested = $false
    }
    $fixtureEvidence | Export-Clixml -LiteralPath $fixtureEvidencePath `
        -Depth 10 -Force
    $diagnosis | Export-Clixml -LiteralPath $diagnosisPath -Depth 20 -Force
    $plan | Export-Clixml -LiteralPath $planPath -Depth 30 -Force
    $challenge | Export-Clixml -LiteralPath $challengePath -Depth 20 -Force
    return [pscustomobject][ordered]@{
        Status = 'Prepared'
        VhdPath = $vhdPath
        DiskStableId = $plan.Parameters.Target.DiskStableId
        WindowsPartitionStableId = $plan.Parameters.Target.WindowsPartitionStableId
        SystemPartitionStableId = $plan.Parameters.Target.SystemPartitionStableId
        DiagnosisState = $diagnosis.State
        OperationId = $plan.OperationId
        PlanFingerprint = $challenge.PlanFingerprint
        RequiredExecutionConfirmation = $challenge.RequiredPhrase
        PlannedMutations = @($challenge.Mutations)
        SourceUnchanged = $true
        BootTested = $false
    }
}

foreach ($path in @($vhdPath, $windowsRoot, $systemRoot, $diagnosisPath,
        $planPath, $challengePath, $fixtureEvidencePath)) {
    if (-not (Test-Path -LiteralPath $path)) {
        throw "Prepared disposable boot-repair fixture is incomplete: $path"
    }
}
$plan = Import-Clixml -LiteralPath $planPath
$challenge = Import-Clixml -LiteralPath $challengePath
$diskImage = Get-DiskImage -ImagePath $vhdPath -ErrorAction Stop
if (-not $diskImage.Attached) {
    [void](Mount-DiskImage -ImagePath $vhdPath -NoDriveLetter `
        -PassThru -ErrorAction Stop)
}
$nativeDisk = Get-BootRepairIntegrationDisk -ImagePath $vhdPath
$inventory = Get-RecoveryStorageInventory
$targetDisk = @($inventory.Disks | Where-Object {
        $_.DiskNumber -eq $nativeDisk.Number -and
        ([string]$_.StableId).Equals(
            [string]$plan.Parameters.Target.DiskStableId,
            [StringComparison]::OrdinalIgnoreCase)
    })
$windows = @($inventory.Partitions | Where-Object {
        $_.DiskNumber -eq $nativeDisk.Number -and
        ([string]$_.StableId).Equals(
            [string]$plan.Parameters.Target.WindowsPartitionStableId,
            [StringComparison]::OrdinalIgnoreCase)
    })
$system = @($inventory.Partitions | Where-Object {
        $_.DiskNumber -eq $nativeDisk.Number -and
        ([string]$_.StableId).Equals(
            [string]$plan.Parameters.Target.SystemPartitionStableId,
            [StringComparison]::OrdinalIgnoreCase)
    })
if ($targetDisk.Count -ne 1 -or $windows.Count -ne 1 -or $system.Count -ne 1) {
    throw 'The exact disposable boot-repair target identity changed after preparation.'
}
Assert-BootRepairIntegrationSafeTarget -Disk $targetDisk[0] `
    -WindowsPartition $windows[0] -SystemPartition $system[0]
Add-BootRepairIntegrationAccessPath -Partition $windows[0] -Root $windowsRoot
Add-BootRepairIntegrationAccessPath -Partition $system[0] -Root $systemRoot

if ($Mode -eq 'Execute') {
    foreach ($path in @($executionResultPath, $verificationPlanPath)) {
        if (Test-Path -LiteralPath $path) {
            throw "Boot-repair result path already exists and will not be replaced: $path"
        }
    }
    if (-not $ConfirmIntegrationRun -or $ConfirmedPlanId -eq [Guid]::Empty) {
        throw "No boot repair occurred. Supply -ConfirmIntegrationRun, -ConfirmedPlanId '$($plan.OperationId)', and -ConfirmationText '$($challenge.RequiredPhrase)'."
    }
    [void](Test-RecoveryOperationConfirmation -OperationPlan $plan `
        -Challenge $challenge -ConfirmedPlanId $ConfirmedPlanId `
        -ConfirmationText $ConfirmationText)
    if (-not $PSCmdlet.ShouldProcess(
            $plan.Parameters.Target.DiskStableId,
            'Execute the exact confirmed disposable-VHD UEFI boot-repair plan')) {
        return $plan
    }
    $execution = Invoke-RecoveryUefiBootRepair -Plan $plan `
        -Challenge $challenge -ConfirmedPlanId $ConfirmedPlanId `
        -ConfirmationText $ConfirmationText -Confirm:$false
    $execution | Export-Clixml -LiteralPath $executionResultPath -Depth 40 -Force
    if ($execution.Status -ne 'SucceededWithWarnings') {
        $detail = if (@($execution.Errors).Count -gt 0) {
            [string]$execution.Errors[0].TechnicalDetails
        } else { 'No BCDBoot detail was returned.' }
        throw "Disposable boot repair did not complete successfully: $detail"
    }
    $execution.Data.VerificationPlan | Export-Clixml `
        -LiteralPath $verificationPlanPath -Depth 30 -Force
    return [pscustomobject][ordered]@{
        Status = 'Repaired'
        VhdPath = $vhdPath
        DiskStableId = $plan.Parameters.Target.DiskStableId
        OperationId = $execution.OperationId
        ExecutionResultPath = $executionResultPath
        VerificationRequired = $true
        BootTested = $false
    }
}

if (-not (Test-Path -LiteralPath $verificationPlanPath -PathType Leaf)) {
    throw "Boot-repair verification plan was not found: $verificationPlanPath"
}
if (Test-Path -LiteralPath $verificationResultPath) {
    throw "Boot-repair verification result already exists and will not be replaced: $verificationResultPath"
}
$verificationPlan = Import-Clixml -LiteralPath $verificationPlanPath
$verification = Test-RecoveryUefiBootRepair -Plan $verificationPlan
$verification | Export-Clixml -LiteralPath $verificationResultPath -Depth 30 -Force
if ($verification.Status -ne 'Succeeded' -or -not $verification.Data.Passed) {
    throw 'Disposable boot repair failed separate read-only structural verification.'
}
return [pscustomobject][ordered]@{
    Status = 'Verified'
    VhdPath = $vhdPath
    DiskStableId = $plan.Parameters.Target.DiskStableId
    BootRepairOperationId = $plan.OperationId
    Verification = $verification
    Assertion = $verification.Data.Assertion
    SourceUnchanged = [bool](Import-Clixml `
        -LiteralPath $fixtureEvidencePath).SourceUnchanged
    BootTested = $false
}
