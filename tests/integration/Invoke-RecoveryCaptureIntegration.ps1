#Requires -Version 5.1

[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param (
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$IntegrationRoot,
    [Parameter(Mandatory)][ValidateSet(
        'Prepare',
        'Execute',
        'PlanEvidence',
        'ExecuteEvidence',
        'PlanPublication',
        'ExecutePublication'
    )][string]$Mode,
    [ValidateRange(512, 8192)][int]$VhdSizeMegabytes = 1024,
    [Guid]$ConfirmedPlanId,
    [string]$ConfirmationText,
    [switch]$ConfirmIntegrationRun
)

$ErrorActionPreference = 'Stop'
$markerName = '.winpe-recovery-capture-integration'
$markerContent = 'WINPE_RECOVERY_DISPOSABLE_CAPTURE_ROOT'
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))

function Resolve-CaptureIntegrationPath {
    param ([Parameter(Mandatory)][string]$Path)
    $expanded = [Environment]::ExpandEnvironmentVariables($Path)
    if (-not [IO.Path]::IsPathRooted($expanded)) {
        $expanded = Join-Path (Get-Location).ProviderPath $expanded
    }
    return [IO.Path]::GetFullPath($expanded)
}

function Test-CaptureIntegrationAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-CaptureIntegrationDisk {
    param ([Parameter(Mandatory)][string]$ImagePath)
    $image = Get-DiskImage -ImagePath $ImagePath -ErrorAction Stop
    if (-not $image.Attached) { return $null }
    $disks = @($image | Get-Disk -ErrorAction Stop)
    if ($disks.Count -ne 1) {
        throw 'The exact disposable capture VHD does not resolve to one unique disk.'
    }
    return $disks[0]
}

function Write-CaptureIntegrationJson {
    param ([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][object]$Value)
    $json = $Value | ConvertTo-Json -Depth 10
    [IO.File]::WriteAllText(
        $Path,
        $json + [Environment]::NewLine,
        (New-Object Text.UTF8Encoding($false)))
}

$resolvedRoot = Resolve-CaptureIntegrationPath -Path $IntegrationRoot
if (-not [IO.Directory]::Exists($resolvedRoot)) {
    throw "Disposable capture integration root was not found: $resolvedRoot"
}
if ($resolvedRoot -eq [IO.Path]::GetPathRoot($resolvedRoot) -or
        $resolvedRoot.Equals($repositoryRoot, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'The capture integration root cannot be a filesystem or repository root.'
}
$markerPath = Join-Path $resolvedRoot $markerName
if (-not [IO.File]::Exists($markerPath) -or
        [IO.File]::ReadAllText($markerPath).Trim() -ne $markerContent) {
    throw "Capture integration root is not marked with '$markerContent'."
}
if (-not (Test-CaptureIntegrationAdministrator)) {
    throw 'Capture integration requires an elevated Windows PowerShell session.'
}

$vhdPath = Join-Path $resolvedRoot 'capture-source.vhdx'
$sourceRoot = Join-Path $resolvedRoot 'source-mount'
$imageRepository = Join-Path $resolvedRoot 'repository\RecoveryImages'
$planPath = Join-Path $resolvedRoot 'capture-plan.clixml'
$challengePath = Join-Path $resolvedRoot 'capture-challenge.clixml'
$identityPath = Join-Path $resolvedRoot 'runtime-identity.clixml'
$verificationPlanPath = Join-Path $resolvedRoot 'verification-plan.clixml'
$verificationResultPath = Join-Path $resolvedRoot 'verification-result.clixml'
$evidencePlanPath = Join-Path $resolvedRoot 'evidence-plan.clixml'
$evidenceChallengePath = Join-Path $resolvedRoot 'evidence-challenge.clixml'
$publicationPlanPath = Join-Path $resolvedRoot 'publication-plan.clixml'
$publicationChallengePath = Join-Path $resolvedRoot 'publication-challenge.clixml'

Import-Module (Join-Path $repositoryRoot 'src/Storage/Recovery.Storage.psd1') -Force
Import-Module (Join-Path $repositoryRoot 'src/Capture/Recovery.CapturePlanning.psd1') -Force
Import-Module (Join-Path $repositoryRoot 'src/Capture/Recovery.CaptureExecution.psd1') -Force
Import-Module (Join-Path $repositoryRoot 'src/Capture/Recovery.CaptureVerification.psd1') -Force
Import-Module (Join-Path $repositoryRoot 'src/Capture/Recovery.CaptureEvidence.psd1') -Force
Import-Module (Join-Path $repositoryRoot 'src/Core/Confirmation/Recovery.Confirmation.psd1') -Force
Import-Module (Join-Path $repositoryRoot 'src/Repositories/Recovery.RepositoryLifecycle.psd1') -Force

if ($Mode -eq 'Prepare') {
    foreach ($path in @($vhdPath, $sourceRoot, (Split-Path -Parent $imageRepository),
            $planPath, $challengePath, $identityPath)) {
        if (Test-Path -LiteralPath $path) {
            throw "Disposable capture fixture path already exists and will not be replaced: $path"
        }
    }
    if (-not $ConfirmIntegrationRun) {
        throw 'No fixture was created. Rerun with -ConfirmIntegrationRun after reviewing the exact integration root.'
    }
    if (-not $PSCmdlet.ShouldProcess(
            $vhdPath,
            "Create an isolated $VhdSizeMegabytes MB capture source VHDX and repository")) {
        return
    }

    [void][IO.Directory]::CreateDirectory($sourceRoot)
    $diskpartScript = Join-Path $resolvedRoot 'create-capture-source.txt'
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
        throw "DiskPart did not create the disposable capture VHDX. $($diskpartOutput -join ' ')"
    }
    [void](Mount-DiskImage -ImagePath $vhdPath -NoDriveLetter -PassThru -ErrorAction Stop)
    $disk = Get-CaptureIntegrationDisk -ImagePath $vhdPath
    Initialize-Disk -Number $disk.Number -PartitionStyle GPT -ErrorAction Stop | Out-Null
    $partition = New-Partition `
        -DiskNumber $disk.Number `
        -UseMaximumSize `
        -GptType '{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}' `
        -ErrorAction Stop
    Format-Volume `
        -Partition $partition `
        -FileSystem NTFS `
        -NewFileSystemLabel 'WRP-CAPTURE' `
        -Confirm:$false `
        -Force `
        -ErrorAction Stop | Out-Null
    $mountAccessPath = $sourceRoot.TrimEnd('\') + '\'
    Add-PartitionAccessPath `
        -DiskNumber $disk.Number `
        -PartitionNumber $partition.PartitionNumber `
        -AccessPath $mountAccessPath `
        -ErrorAction Stop

    $configRoot = Join-Path $sourceRoot 'Windows\System32\Config'
    [void][IO.Directory]::CreateDirectory($configRoot)
    [IO.File]::WriteAllText(
        (Join-Path $configRoot 'SYSTEM'),
        'Disposable integration fixture; not a Windows registry hive.',
        (New-Object Text.UTF8Encoding($false)))
    $fixtureRoot = Join-Path $sourceRoot 'RecoveryQualification'
    [void][IO.Directory]::CreateDirectory($fixtureRoot)
    [IO.File]::WriteAllText(
        (Join-Path $fixtureRoot 'source.txt'),
        'WinPE Recovery Platform disposable capture integration fixture.',
        (New-Object Text.UTF8Encoding($false)))

    [void][IO.Directory]::CreateDirectory($imageRepository)
    $repositoryId = [Guid]::NewGuid()
    Write-CaptureIntegrationJson `
        -Path (Join-Path $imageRepository 'repository.json') `
        -Value ([pscustomobject][ordered]@{
            SchemaId = 'winpe-recovery.repository'
            SchemaVersion = '1.0'
            RepositoryId = $repositoryId.ToString()
            FriendlyName = 'Disposable capture integration repository'
            CreatedAtUtc = [DateTime]::UtcNow.ToString('o')
            PublicationMode = 'AtomicRename'
        })

    $disk = Get-CaptureIntegrationDisk -ImagePath $vhdPath
    if ($disk.IsBoot -or $disk.IsSystem -or [string]$disk.BusType -ne 'File Backed Virtual') {
        throw 'The capture fixture is not an isolated non-system file-backed VHD.'
    }
    $normalizedPartitions = @(Get-RecoveryPartition -DiskNumber $disk.Number |
        Where-Object {
            -not [string]::IsNullOrWhiteSpace([string]$_.StableId) -and
            ([string]$_.StableId).Equals(
                [string]$partition.Guid,
                [StringComparison]::OrdinalIgnoreCase)
        })
    if ($normalizedPartitions.Count -ne 1) {
        throw 'The disposable source partition does not expose one stable identity.'
    }
    $sourcePartition = $normalizedPartitions[0]
    $inventory = Get-RecoveryStorageInventory
    $resolvedImageRepository = [IO.Path]::GetFullPath($imageRepository).TrimEnd('\', '/')
    $destinationMatches = @()
    foreach ($candidate in $inventory.Partitions) {
        foreach ($accessPath in @($candidate.AccessPaths)) {
            if ([string]::IsNullOrWhiteSpace([string]$accessPath)) { continue }
            $accessRoot = [IO.Path]::GetFullPath([string]$accessPath).TrimEnd('\', '/')
            if ($resolvedImageRepository -ieq $accessRoot -or
                    $resolvedImageRepository.StartsWith(
                        $accessRoot + [IO.Path]::DirectorySeparatorChar,
                        [StringComparison]::OrdinalIgnoreCase)) {
                $destinationMatches += [pscustomobject]@{
                    Partition = $candidate
                    AccessRoot = $accessRoot
                }
            }
        }
    }
    $destinationMatches = @($destinationMatches |
        Sort-Object { $_.AccessRoot.Length } -Descending)
    if ($destinationMatches.Count -eq 0 -or
            [string]::IsNullOrWhiteSpace(
                [string]$destinationMatches[0].Partition.StableId)) {
        throw 'The disposable repository does not expose one stable destination partition identity.'
    }
    $destinationPartition = $destinationMatches[0].Partition
    $destinationDisks = @($inventory.Disks | Where-Object {
            $_.DiskNumber -eq $destinationPartition.DiskNumber -and
            -not [string]::IsNullOrWhiteSpace([string]$_.StableId)
        })
    if ($destinationDisks.Count -ne 1) {
        throw 'The disposable repository does not expose one stable destination disk identity.'
    }
    $plan = New-RecoveryOfflineCapturePlan `
        -CaptureType WindowsVolumeCapture `
        -SourceRoot $sourceRoot `
        -SourcePartitionStableId $sourcePartition.StableId `
        -SourceDiskStableId ([string]$disk.UniqueId).Trim() `
        -DestinationDiskStableId $destinationDisks[0].StableId `
        -DestinationPartitionStableId $destinationPartition.StableId `
        -SourceSizeBytes $sourcePartition.SizeBytes `
        -RepositoryId $repositoryId `
        -RepositoryPath $imageRepository `
        -ProviderId microsoft.dism `
        -FriendlyName 'Disposable Windows volume capture' `
        -QualificationFixture
    $challenge = New-RecoveryOperationConfirmationChallenge -OperationPlan $plan
    $configuration = Import-PowerShellDataFile `
        -Path (Join-Path $repositoryRoot 'launcher/config.psd1')
    $gitCommit = (& git -C $repositoryRoot rev-parse HEAD 2>$null)
    $runtimeIdentity = [pscustomobject][ordered]@{
        SchemaId = 'winpe-recovery.runtime-build'
        SchemaVersion = '1.0'
        PlatformVersion = [string]$configuration.Platform.Version
        GitCommit = if ($LASTEXITCODE -eq 0) { [string]$gitCommit } else { $null }
        SourceTreeDirty = [bool](@(& git -C $repositoryRoot status --porcelain).Count -gt 0)
    }
    $plan | Export-Clixml -LiteralPath $planPath -Depth 20 -Force
    $challenge | Export-Clixml -LiteralPath $challengePath -Depth 20 -Force
    $runtimeIdentity | Export-Clixml -LiteralPath $identityPath -Depth 10 -Force

    return [pscustomobject][ordered]@{
        Status = 'Prepared'
        VhdPath = $vhdPath
        DiskStableId = ([string]$disk.UniqueId).Trim()
        SourcePartitionStableId = $sourcePartition.StableId
        SourceSizeBytes = $sourcePartition.SizeBytes
        RepositoryId = $repositoryId
        RepositoryPath = $imageRepository
        OperationId = $plan.OperationId
        PlanFingerprint = $challenge.PlanFingerprint
        RequiredExecutionConfirmation = $challenge.RequiredPhrase
        PlannedMutations = @($challenge.Mutations)
        SyntheticFixture = $true
        BootTested = $false
    }
}

if ($Mode -eq 'PlanEvidence') {
    foreach ($path in @($planPath, $verificationPlanPath, $verificationResultPath,
            $evidencePlanPath, $evidenceChallengePath)) {
        if ($path -ne $planPath -and (Test-Path -LiteralPath $path)) {
            throw "Capture evidence plan path already exists and will not be replaced: $path"
        }
    }
    if (-not (Test-Path -LiteralPath $planPath -PathType Leaf)) {
        throw "The completed capture plan was not found: $planPath"
    }
    $capturePlan = Import-Clixml -LiteralPath $planPath
    $verificationPlan = New-RecoveryCaptureVerificationPlan -CapturePlan $capturePlan
    $verificationResult = Test-RecoveryCapturedImageSet -Plan $verificationPlan
    if ($verificationResult.Status -ne 'SucceededWithWarnings' -or
            -not $verificationResult.Data.Passed) {
        throw 'Fresh read-only capture verification did not pass.'
    }
    $evidencePlan = New-RecoveryCaptureEvidencePersistencePlan `
        -VerificationPlan $verificationPlan `
        -VerificationResult $verificationResult
    $evidenceChallenge = New-RecoveryOperationConfirmationChallenge `
        -OperationPlan $evidencePlan
    $verificationPlan | Export-Clixml `
        -LiteralPath $verificationPlanPath -Depth 20 -Force
    $verificationResult | Export-Clixml `
        -LiteralPath $verificationResultPath -Depth 30 -Force
    $evidencePlan | Export-Clixml `
        -LiteralPath $evidencePlanPath -Depth 40 -Force
    $evidenceChallenge | Export-Clixml `
        -LiteralPath $evidenceChallengePath -Depth 20 -Force
    return [pscustomobject][ordered]@{
        Status = 'EvidencePlanned'
        OperationId = $evidencePlan.OperationId
        PlanFingerprint = $evidenceChallenge.PlanFingerprint
        ImageSetId = $evidencePlan.Parameters.ImageSetId
        ImageSha256 = $evidencePlan.Parameters.ExpectedImageSha256
        RequiredExecutionConfirmation = $evidenceChallenge.RequiredPhrase
        PlannedMutations = @($evidenceChallenge.Mutations)
        Published = $false
    }
}

if ($Mode -eq 'ExecuteEvidence') {
    foreach ($path in @($evidencePlanPath, $evidenceChallengePath)) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            throw "Prepared capture evidence plan is incomplete: $path"
        }
    }
    $evidencePlan = Import-Clixml -LiteralPath $evidencePlanPath
    $evidenceChallenge = Import-Clixml -LiteralPath $evidenceChallengePath
    if (-not $ConfirmIntegrationRun -or $ConfirmedPlanId -eq [Guid]::Empty) {
        throw "No evidence mutation occurred. Supply -ConfirmIntegrationRun, -ConfirmedPlanId '$($evidencePlan.OperationId)', and -ConfirmationText '$($evidenceChallenge.RequiredPhrase)'."
    }
    if (-not $PSCmdlet.ShouldProcess(
            $evidencePlan.Parameters.StagingPath,
            'Persist the exact confirmed capture verification evidence')) {
        return $evidencePlan
    }
    $evidenceResult = Invoke-RecoveryCaptureEvidencePersistence `
        -Plan $evidencePlan `
        -Challenge $evidenceChallenge `
        -ConfirmedPlanId $ConfirmedPlanId `
        -ConfirmationText $ConfirmationText `
        -Confirm:$false
    if ($evidenceResult.Status -ne 'SucceededWithWarnings') {
        throw "Capture evidence persistence failed: $($evidenceResult.Errors[0].TechnicalDetails)"
    }
    return [pscustomobject][ordered]@{
        Status = 'EvidencePersisted'
        OperationId = $evidenceResult.OperationId
        ImageSetId = $evidencePlan.Parameters.ImageSetId
        StagingPath = $evidenceResult.Data.StagingPath
        Journal = $evidenceResult.Data.Journal
        PublicationPlanAvailable = $true
        Published = $false
    }
}

if ($Mode -eq 'PlanPublication') {
    foreach ($path in @($publicationPlanPath, $publicationChallengePath)) {
        if (Test-Path -LiteralPath $path) {
            throw "Capture publication plan path already exists and will not be replaced: $path"
        }
    }
    if (-not (Test-Path -LiteralPath $planPath -PathType Leaf)) {
        throw "The completed capture plan was not found: $planPath"
    }
    $capturePlan = Import-Clixml -LiteralPath $planPath
    $publicationPlan = New-RecoveryImageSetPublicationPlan `
        -RepositoryPath $capturePlan.Parameters.Repository.RepositoryPath `
        -StagingOperationId $capturePlan.OperationId
    $publicationChallenge = New-RecoveryOperationConfirmationChallenge `
        -OperationPlan $publicationPlan
    $publicationPlan | Export-Clixml `
        -LiteralPath $publicationPlanPath -Depth 30 -Force
    $publicationChallenge | Export-Clixml `
        -LiteralPath $publicationChallengePath -Depth 20 -Force
    return [pscustomobject][ordered]@{
        Status = 'PublicationPlanned'
        OperationId = $publicationPlan.OperationId
        PlanFingerprint = $publicationChallenge.PlanFingerprint
        ImageSetId = $publicationPlan.Parameters.ImageSetId
        SourcePath = $publicationPlan.Parameters.SourcePath
        DestinationPath = $publicationPlan.Parameters.DestinationPath
        RequiredExecutionConfirmation = $publicationChallenge.RequiredPhrase
        PlannedMutations = @($publicationChallenge.Mutations)
    }
}

if ($Mode -eq 'ExecutePublication') {
    foreach ($path in @($publicationPlanPath, $publicationChallengePath)) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            throw "Prepared capture publication plan is incomplete: $path"
        }
    }
    $publicationPlan = Import-Clixml -LiteralPath $publicationPlanPath
    $publicationChallenge = Import-Clixml -LiteralPath $publicationChallengePath
    if (-not $ConfirmIntegrationRun -or $ConfirmedPlanId -eq [Guid]::Empty) {
        throw "No publication mutation occurred. Supply -ConfirmIntegrationRun, -ConfirmedPlanId '$($publicationPlan.OperationId)', and -ConfirmationText '$($publicationChallenge.RequiredPhrase)'."
    }
    [void](Test-RecoveryOperationConfirmation `
        -OperationPlan $publicationPlan `
        -Challenge $publicationChallenge `
        -ConfirmedPlanId $ConfirmedPlanId `
        -ConfirmationText $ConfirmationText)
    $publicationResult = Invoke-RecoveryImageSetPublication `
        -Plan $publicationPlan `
        -ConfirmedPlanId $ConfirmedPlanId `
        -Confirm:$false
    if ($publicationResult.Status -ne 'Succeeded') {
        throw 'Capture publication did not complete successfully.'
    }
    return [pscustomobject][ordered]@{
        Status = 'Published'
        OperationId = $publicationResult.OperationId
        ImageSetId = $publicationResult.Data.ImageSetId
        PublishedPath = $publicationResult.Data.PublishedPath
        PublicationMode = $publicationResult.Data.PublicationMode
        StagingPreserved = $publicationResult.Data.StagingPreserved
    }
}

foreach ($path in @($vhdPath, $sourceRoot, (Join-Path $imageRepository 'repository.json'),
        $planPath, $challengePath, $identityPath)) {
    if (-not (Test-Path -LiteralPath $path)) {
        throw "Prepared disposable capture fixture is incomplete: $path"
    }
}
$plan = Import-Clixml -LiteralPath $planPath
$challenge = Import-Clixml -LiteralPath $challengePath
$runtimeIdentity = Import-Clixml -LiteralPath $identityPath
if (-not $ConfirmIntegrationRun -or $ConfirmedPlanId -eq [Guid]::Empty) {
    throw "No capture mutation occurred. Supply -ConfirmIntegrationRun, -ConfirmedPlanId '$($plan.OperationId)', and -ConfirmationText '$($challenge.RequiredPhrase)'."
}
[void](Test-RecoveryOperationConfirmation `
    -OperationPlan $plan `
    -Challenge $challenge `
    -ConfirmedPlanId $ConfirmedPlanId `
    -ConfirmationText $ConfirmationText)

$diskImage = Get-DiskImage -ImagePath $vhdPath -ErrorAction Stop
if (-not $diskImage.Attached) {
    [void](Mount-DiskImage -ImagePath $vhdPath -NoDriveLetter -PassThru -ErrorAction Stop)
}
$nativeDisk = Get-CaptureIntegrationDisk -ImagePath $vhdPath
if ($nativeDisk.IsBoot -or $nativeDisk.IsSystem -or
        [string]$nativeDisk.BusType -ne 'File Backed Virtual') {
    throw 'The exact capture target is no longer an isolated non-system file-backed VHD.'
}
$partitionMatches = @(Get-RecoveryPartition -DiskNumber $nativeDisk.Number |
    Where-Object {
        -not [string]::IsNullOrWhiteSpace([string]$_.StableId) -and
        ([string]$_.StableId).Equals(
            [string]$plan.Parameters.Source.PartitionStableId,
            [StringComparison]::OrdinalIgnoreCase)
    })
if ($partitionMatches.Count -ne 1 -or
        [UInt64]$partitionMatches[0].SizeBytes -ne
            [UInt64]$plan.Parameters.Source.SizeBytes -or
        [string]$partitionMatches[0].FileSystem -ne 'NTFS') {
    throw 'The exact disposable capture source identity, size, or filesystem changed.'
}
$mountAccessPath = $sourceRoot.TrimEnd('\') + '\'
if ($mountAccessPath -notin @($partitionMatches[0].AccessPaths)) {
    Add-PartitionAccessPath `
        -DiskNumber $nativeDisk.Number `
        -PartitionNumber $partitionMatches[0].PartitionNumber `
        -AccessPath $mountAccessPath `
        -ErrorAction Stop
}
if (-not $PSCmdlet.ShouldProcess(
        $plan.Parameters.Output.StagingPath,
        'Execute the exact confirmed disposable Windows-volume capture plan')) {
    return $plan
}
$execution = Invoke-RecoveryOfflineCapture `
    -Plan $plan `
    -Challenge $challenge `
    -ConfirmedPlanId $ConfirmedPlanId `
    -ConfirmationText $ConfirmationText `
    -RuntimeIdentity $runtimeIdentity `
    -Confirm:$false
if ($execution.Status -ne 'SucceededWithWarnings') {
    throw "Disposable capture did not complete successfully: $($execution.Errors[0].TechnicalDetails)"
}
$verification = Test-RecoveryCapturedImageSet `
    -Plan $execution.Data.VerificationPlan
if ($verification.Status -ne 'SucceededWithWarnings' -or
        -not $verification.Data.Passed) {
    throw 'Disposable capture failed read-only verification.'
}
return [pscustomobject][ordered]@{
    Status = 'Completed'
    VhdPath = $vhdPath
    SourcePartitionStableId = $plan.Parameters.Source.PartitionStableId
    RepositoryPath = $imageRepository
    Execution = $execution
    Verification = $verification
    EvidencePersisted = $false
    Published = $false
    SyntheticFixture = $true
    BootTested = $false
}
