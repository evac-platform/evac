#Requires -Version 5.1

[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param (
    [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$IntegrationRoot,
    [Parameter(Mandatory)][ValidateSet('Prepare','Execute','Verify')][string]$Mode,
    [string]$RepositoryPath,
    [Guid]$ImageSetId,
    [ValidateRange(1, [int]::MaxValue)][int]$ImageIndex = 1,
    [ValidateRange(8192, 131072)][int]$VhdSizeMegabytes = 32768,
    [Guid]$ConfirmedPlanId,
    [string]$ConfirmationText,
    [switch]$ConfirmIntegrationRun
)

$ErrorActionPreference = 'Stop'
$markerName = '.winpe-recovery-deployment-integration'
$markerContent = 'WINPE_RECOVERY_DISPOSABLE_DEPLOYMENT_ROOT'
$repositoryRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))

function Resolve-DeploymentIntegrationPath {
    param ([Parameter(Mandatory)][string]$Path)
    $expanded = [Environment]::ExpandEnvironmentVariables($Path)
    if (-not [IO.Path]::IsPathRooted($expanded)) {
        $expanded = Join-Path (Get-Location).ProviderPath $expanded
    }
    return [IO.Path]::GetFullPath($expanded)
}

function Test-DeploymentIntegrationAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-DeploymentIntegrationDisk {
    param ([Parameter(Mandatory)][string]$ImagePath)
    $image = Get-DiskImage -ImagePath $ImagePath -ErrorAction Stop
    if (-not $image.Attached) { return $null }
    $disks = @($image | Get-Disk -ErrorAction Stop)
    if ($disks.Count -ne 1) {
        throw 'The exact disposable deployment VHD does not resolve to one unique disk.'
    }
    return $disks[0]
}

function Get-DeploymentIntegrationPathBinding {
    param (
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][object]$Inventory
    )
    $resolved = [IO.Path]::GetFullPath($Path).TrimEnd('\', '/')
    $matches = New-Object System.Collections.Generic.List[object]
    foreach ($partition in @($Inventory.Partitions)) {
        foreach ($accessPath in @($partition.AccessPaths)) {
            if ([string]::IsNullOrWhiteSpace([string]$accessPath)) { continue }
            try {
                $accessRoot = [IO.Path]::GetFullPath(
                    [string]$accessPath).TrimEnd('\', '/')
            }
            catch { continue }
            if ($resolved.Equals(
                    $accessRoot,
                    [StringComparison]::OrdinalIgnoreCase) -or
                    $resolved.StartsWith(
                        $accessRoot + [IO.Path]::DirectorySeparatorChar,
                        [StringComparison]::OrdinalIgnoreCase)) {
                $matches.Add([pscustomobject]@{
                        Partition = $partition
                        AccessRoot = $accessRoot
                    })
            }
        }
    }
    $matches = @($matches | Sort-Object { $_.AccessRoot.Length } -Descending)
    if ($matches.Count -eq 0 -or
            [string]::IsNullOrWhiteSpace(
                [string]$matches[0].Partition.StableId)) {
        throw "Path does not resolve to a partition with a stable identity: $resolved"
    }
    $longest = @($matches | Where-Object {
            $_.AccessRoot.Length -eq $matches[0].AccessRoot.Length
        })
    $partitionIds = @($longest.Partition.StableId | Select-Object -Unique)
    if ($partitionIds.Count -ne 1) {
        throw "Path has an ambiguous partition binding: $resolved"
    }
    $partition = $longest[0].Partition
    $disks = @($Inventory.Disks | Where-Object {
            $_.DiskNumber -eq $partition.DiskNumber -and
            -not [string]::IsNullOrWhiteSpace([string]$_.StableId)
        })
    if ($disks.Count -ne 1) {
        throw "Path does not resolve to one disk with a stable identity: $resolved"
    }
    return [pscustomobject]@{
        Disk = $disks[0]
        Partition = $partition
        AccessRoot = $longest[0].AccessRoot
    }
}

function Assert-DeploymentIntegrationSafeTarget {
    param (
        [Parameter(Mandatory)][object]$Disk,
        [Parameter(Mandatory)][object]$WindowsPartition,
        [Parameter(Mandatory)][object]$SystemPartition
    )
    if ([string]$Disk.BusType -ne 'File Backed Virtual') {
        throw 'The deployment target is not an isolated file-backed virtual disk.'
    }
    foreach ($target in @($Disk, $WindowsPartition, $SystemPartition)) {
        if ($target.AddressableForMutation -isnot [bool] -or
                -not [bool]$target.AddressableForMutation) {
            throw 'A deployment target is not explicitly addressable for mutation.'
        }
        foreach ($name in @('IsBoot','IsSystem','IsReadOnly','IsOffline')) {
            $property = $target.PSObject.Properties[$name]
            if ($null -eq $property -or $property.Value -isnot [bool] -or
                    [bool]$property.Value) {
                throw "A deployment target has unsafe or unknown state: $name."
            }
        }
    }
    if ([string]$WindowsPartition.PartitionRole -ne 'BasicData' -or
            [string]$SystemPartition.PartitionRole -ne 'EfiSystem') {
        throw 'The disposable deployment partitions do not have the required data and EFI roles.'
    }
}

$resolvedRoot = Resolve-DeploymentIntegrationPath -Path $IntegrationRoot
if (-not [IO.Directory]::Exists($resolvedRoot)) {
    throw "Disposable deployment integration root was not found: $resolvedRoot"
}
if ($resolvedRoot -eq [IO.Path]::GetPathRoot($resolvedRoot) -or
        $resolvedRoot.Equals($repositoryRoot, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'The deployment integration root cannot be a filesystem or repository root.'
}
$markerPath = Join-Path $resolvedRoot $markerName
if (-not [IO.File]::Exists($markerPath) -or
        [IO.File]::ReadAllText($markerPath).Trim() -ne $markerContent) {
    throw "Deployment integration root is not marked with '$markerContent'."
}
if (-not (Test-DeploymentIntegrationAdministrator)) {
    throw 'Deployment integration requires an elevated Windows PowerShell session.'
}

$vhdPath = Join-Path $resolvedRoot 'deployment-target.vhdx'
$windowsRoot = Join-Path $resolvedRoot 'windows-mount'
$systemRoot = Join-Path $resolvedRoot 'system-mount'
$planPath = Join-Path $resolvedRoot 'deployment-plan.clixml'
$challengePath = Join-Path $resolvedRoot 'deployment-challenge.clixml'
$executionResultPath = Join-Path $resolvedRoot 'deployment-execution-result.clixml'
$verificationPlanPath = Join-Path $resolvedRoot 'deployment-verification-plan.clixml'
$verificationResultPath = Join-Path $resolvedRoot 'deployment-verification-result.clixml'

Import-Module (Join-Path $repositoryRoot 'src/Storage/Recovery.Storage.psd1') -Force
Import-Module (Join-Path $repositoryRoot 'src/Repositories/Recovery.Repositories.psd1') -Force
Import-Module (Join-Path $repositoryRoot 'src/Deployment/Recovery.DeploymentPlanning.psd1') -Force
Import-Module (Join-Path $repositoryRoot 'src/Deployment/Recovery.DeploymentExecution.psd1') -Force
Import-Module (Join-Path $repositoryRoot 'src/Deployment/Recovery.DeploymentVerification.psd1') -Force
Import-Module (Join-Path $repositoryRoot 'src/Core/Confirmation/Recovery.Confirmation.psd1') -Force

if ($Mode -eq 'Prepare') {
    if ([string]::IsNullOrWhiteSpace($RepositoryPath) -or
            $ImageSetId -eq [Guid]::Empty) {
        throw 'Prepare requires an explicit repository path and Image Set identity.'
    }
    foreach ($path in @($vhdPath, $windowsRoot, $systemRoot, $planPath,
            $challengePath, $executionResultPath, $verificationPlanPath,
            $verificationResultPath)) {
        if (Test-Path -LiteralPath $path) {
            throw "Disposable deployment fixture path already exists and will not be replaced: $path"
        }
    }
    $resolvedRepository = Resolve-DeploymentIntegrationPath -Path $RepositoryPath
    if (-not [IO.Directory]::Exists($resolvedRepository)) {
        throw "Explicit deployment repository was not found: $resolvedRepository"
    }
    if ($resolvedRepository.Equals(
            $resolvedRoot,
            [StringComparison]::OrdinalIgnoreCase) -or
            $resolvedRepository.StartsWith(
                $resolvedRoot.TrimEnd('\') + '\',
                [StringComparison]::OrdinalIgnoreCase)) {
        throw 'The source repository must be outside the disposable target root.'
    }
    $repositories = @(Find-RecoveryImageRepository -SearchRoot $resolvedRepository)
    if ($repositories.Count -ne 1 -or $repositories[0].State -ne 'Available') {
        throw 'The explicit source does not resolve to one available image repository.'
    }
    if (-not $ConfirmIntegrationRun) {
        throw 'No fixture was created. Rerun with -ConfirmIntegrationRun after reviewing the exact target VHD and source repository.'
    }
    if (-not $PSCmdlet.ShouldProcess(
            $vhdPath,
            "Create and format a new $VhdSizeMegabytes MB disposable deployment VHDX")) {
        return
    }

    $diskpartScript = Join-Path $resolvedRoot 'create-deployment-target.txt'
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
        throw "DiskPart did not create the disposable deployment VHDX. $($diskpartOutput -join ' ')"
    }
    [void](Mount-DiskImage -ImagePath $vhdPath -NoDriveLetter -PassThru -ErrorAction Stop)
    $nativeDisk = Get-DeploymentIntegrationDisk -ImagePath $vhdPath
    if ($nativeDisk.IsBoot -or $nativeDisk.IsSystem -or
            [string]$nativeDisk.BusType -ne 'File Backed Virtual') {
        throw 'The new deployment fixture is not an isolated non-system file-backed VHD.'
    }
    Initialize-Disk -Number $nativeDisk.Number -PartitionStyle GPT -ErrorAction Stop |
        Out-Null
    $systemPartition = New-Partition `
        -DiskNumber $nativeDisk.Number `
        -Size ([UInt64]272629760) `
        -GptType '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' `
        -ErrorAction Stop
    Format-Volume -Partition $systemPartition -FileSystem FAT32 `
        -NewFileSystemLabel 'WRP-SYSTEM' -Confirm:$false -Force -ErrorAction Stop |
        Out-Null
    $reserved = @(Get-Partition -DiskNumber $nativeDisk.Number -ErrorAction Stop |
        Where-Object {
            ([string]$_.GptType).Trim('{', '}') -ieq
                'e3c9e316-0b5c-4db8-817d-f92df00215ae'
        })
    if ($reserved.Count -eq 0) {
        [void](New-Partition -DiskNumber $nativeDisk.Number `
                -Size ([UInt64]16777216) `
                -GptType '{e3c9e316-0b5c-4db8-817d-f92df00215ae}' `
                -ErrorAction Stop)
    }
    elseif ($reserved.Count -ne 1) {
        throw 'The disposable target has an ambiguous Microsoft Reserved partition state.'
    }
    $windowsPartition = New-Partition -DiskNumber $nativeDisk.Number `
        -UseMaximumSize `
        -GptType '{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}' `
        -ErrorAction Stop
    Format-Volume -Partition $windowsPartition -FileSystem NTFS `
        -NewFileSystemLabel 'WRP-WINDOWS' -Confirm:$false -Force -ErrorAction Stop |
        Out-Null
    [void][IO.Directory]::CreateDirectory($windowsRoot)
    [void][IO.Directory]::CreateDirectory($systemRoot)
    Add-PartitionAccessPath -DiskNumber $nativeDisk.Number `
        -PartitionNumber $windowsPartition.PartitionNumber `
        -AccessPath ($windowsRoot.TrimEnd('\') + '\') -ErrorAction Stop
    Add-PartitionAccessPath -DiskNumber $nativeDisk.Number `
        -PartitionNumber $systemPartition.PartitionNumber `
        -AccessPath ($systemRoot.TrimEnd('\') + '\') -ErrorAction Stop

    $inventory = Get-RecoveryStorageInventory
    $targetDisks = @($inventory.Disks | Where-Object {
            $_.DiskNumber -eq $nativeDisk.Number -and
            -not [string]::IsNullOrWhiteSpace([string]$_.StableId)
        })
    $targetWindows = @($inventory.Partitions | Where-Object {
            $_.DiskNumber -eq $nativeDisk.Number -and
            $_.PartitionNumber -eq $windowsPartition.PartitionNumber
        })
    $targetSystem = @($inventory.Partitions | Where-Object {
            $_.DiskNumber -eq $nativeDisk.Number -and
            $_.PartitionNumber -eq $systemPartition.PartitionNumber
        })
    if ($targetDisks.Count -ne 1 -or $targetWindows.Count -ne 1 -or
            $targetSystem.Count -ne 1) {
        throw 'The exact disposable target did not expose unique normalized identities.'
    }
    Assert-DeploymentIntegrationSafeTarget -Disk $targetDisks[0] `
        -WindowsPartition $targetWindows[0] -SystemPartition $targetSystem[0]
    $repositoryBinding = Get-DeploymentIntegrationPathBinding `
        -Path $resolvedRepository -Inventory $inventory
    $layout = [pscustomobject][ordered]@{
        DiskStableId = [string]$targetDisks[0].StableId
        PartitionStyle = 'GPT'
        BootMode = 'UEFI'
        Partitions = @(
            [pscustomobject]@{
                Role = 'Windows'
                PartitionStableId = [string]$targetWindows[0].StableId
            }
            [pscustomobject]@{
                Role = 'System'
                PartitionStableId = [string]$targetSystem[0].StableId
            }
        )
    }
    $plan = New-RecoveryOfflineDeploymentPlan `
        -RepositoryId ([Guid]$repositories[0].RepositoryId) `
        -RepositoryPath $resolvedRepository `
        -RepositoryDiskStableId $repositoryBinding.Disk.StableId `
        -RepositoryPartitionStableId $repositoryBinding.Partition.StableId `
        -ImageSetId $ImageSetId `
        -ImageIndex $ImageIndex `
        -TargetDiskStableId $targetDisks[0].StableId `
        -TargetWindowsPartitionStableId $targetWindows[0].StableId `
        -TargetWindowsRoot $windowsRoot `
        -TargetSystemPartitionStableId $targetSystem[0].StableId `
        -TargetSystemRoot $systemRoot `
        -TargetDiskSizeBytes $targetDisks[0].SizeBytes `
        -TargetWindowsPartitionSizeBytes $targetWindows[0].SizeBytes `
        -TargetLayoutSnapshot $layout `
        -ProviderId microsoft.dism
    $challenge = New-RecoveryOperationConfirmationChallenge -OperationPlan $plan
    $plan | Export-Clixml -LiteralPath $planPath -Depth 30 -Force
    $challenge | Export-Clixml -LiteralPath $challengePath -Depth 20 -Force
    return [pscustomobject][ordered]@{
        Status = 'Prepared'
        VhdPath = $vhdPath
        DiskStableId = $plan.Parameters.Target.DiskStableId
        WindowsPartitionStableId = $plan.Parameters.Target.WindowsPartitionStableId
        SystemPartitionStableId = $plan.Parameters.Target.SystemPartitionStableId
        RepositoryPath = $plan.Parameters.Source.RepositoryPath
        ImageSetId = $plan.Parameters.Source.ImageSetId
        ImageIndex = $plan.Parameters.Source.ImageIndex
        OperationId = $plan.OperationId
        PlanFingerprint = $challenge.PlanFingerprint
        RequiredExecutionConfirmation = $challenge.RequiredPhrase
        PlannedMutations = @($challenge.Mutations)
        BootTested = $false
    }
}

foreach ($path in @($vhdPath, $windowsRoot, $systemRoot, $planPath,
        $challengePath)) {
    if (-not (Test-Path -LiteralPath $path)) {
        throw "Prepared disposable deployment fixture is incomplete: $path"
    }
}
$plan = Import-Clixml -LiteralPath $planPath
$challenge = Import-Clixml -LiteralPath $challengePath
$diskImage = Get-DiskImage -ImagePath $vhdPath -ErrorAction Stop
if (-not $diskImage.Attached) {
    [void](Mount-DiskImage -ImagePath $vhdPath -NoDriveLetter -PassThru -ErrorAction Stop)
}
$nativeDisk = Get-DeploymentIntegrationDisk -ImagePath $vhdPath
if ($nativeDisk.IsBoot -or $nativeDisk.IsSystem -or
        [string]$nativeDisk.BusType -ne 'File Backed Virtual') {
    throw 'The exact deployment target is no longer an isolated non-system file-backed VHD.'
}
$inventory = Get-RecoveryStorageInventory
$targetDisk = @($inventory.Disks | Where-Object {
        $_.DiskNumber -eq $nativeDisk.Number -and
        ([string]$_.StableId).Equals(
            [string]$plan.Parameters.Target.DiskStableId,
            [StringComparison]::OrdinalIgnoreCase)
    })
$targetWindows = @($inventory.Partitions | Where-Object {
        $_.DiskNumber -eq $nativeDisk.Number -and
        ([string]$_.StableId).Equals(
            [string]$plan.Parameters.Target.WindowsPartitionStableId,
            [StringComparison]::OrdinalIgnoreCase)
    })
$targetSystem = @($inventory.Partitions | Where-Object {
        $_.DiskNumber -eq $nativeDisk.Number -and
        ([string]$_.StableId).Equals(
            [string]$plan.Parameters.Target.SystemPartitionStableId,
            [StringComparison]::OrdinalIgnoreCase)
    })
if ($targetDisk.Count -ne 1 -or $targetWindows.Count -ne 1 -or
        $targetSystem.Count -ne 1) {
    throw 'The exact disposable deployment target identity changed after preparation.'
}
Assert-DeploymentIntegrationSafeTarget -Disk $targetDisk[0] `
    -WindowsPartition $targetWindows[0] -SystemPartition $targetSystem[0]
foreach ($mount in @(
        @{ Partition=$targetWindows[0]; Root=$windowsRoot }
        @{ Partition=$targetSystem[0]; Root=$systemRoot }
    )) {
    $accessPath = $mount.Root.TrimEnd('\') + '\'
    if ($accessPath -notin @($mount.Partition.AccessPaths)) {
        Add-PartitionAccessPath -DiskNumber $nativeDisk.Number `
            -PartitionNumber $mount.Partition.PartitionNumber `
            -AccessPath $accessPath -ErrorAction Stop
    }
}

if ($Mode -eq 'Execute') {
    foreach ($path in @($executionResultPath, $verificationPlanPath)) {
        if (Test-Path -LiteralPath $path) {
            throw "Deployment result path already exists and will not be replaced: $path"
        }
    }
    if (-not $ConfirmIntegrationRun -or $ConfirmedPlanId -eq [Guid]::Empty) {
        throw "No deployment mutation occurred. Supply -ConfirmIntegrationRun, -ConfirmedPlanId '$($plan.OperationId)', and -ConfirmationText '$($challenge.RequiredPhrase)'."
    }
    [void](Test-RecoveryOperationConfirmation -OperationPlan $plan `
        -Challenge $challenge -ConfirmedPlanId $ConfirmedPlanId `
        -ConfirmationText $ConfirmationText)
    if (-not $PSCmdlet.ShouldProcess(
            $plan.Parameters.Target.DiskStableId,
            'Execute the exact confirmed disposable-VHD offline deployment plan')) {
        return $plan
    }
    $execution = Invoke-RecoveryOfflineDeployment -Plan $plan `
        -Challenge $challenge -ConfirmedPlanId $ConfirmedPlanId `
        -ConfirmationText $ConfirmationText -Confirm:$false
    $execution | Export-Clixml -LiteralPath $executionResultPath -Depth 40 -Force
    if ($execution.Status -ne 'SucceededWithWarnings') {
        $detail = if (@($execution.Errors).Count -gt 0) {
            [string]$execution.Errors[0].TechnicalDetails
        } else { 'No provider detail was returned.' }
        throw "Disposable deployment did not complete successfully: $detail"
    }
    $execution.Data.VerificationPlan | Export-Clixml `
        -LiteralPath $verificationPlanPath -Depth 30 -Force
    return [pscustomobject][ordered]@{
        Status = 'Deployed'
        VhdPath = $vhdPath
        DiskStableId = $plan.Parameters.Target.DiskStableId
        OperationId = $execution.OperationId
        Execution = $execution
        ExecutionResultPath = $executionResultPath
        VerificationRequired = $true
        BootTested = $false
    }
}

if (-not (Test-Path -LiteralPath $verificationPlanPath -PathType Leaf)) {
    throw "Deployment verification plan was not found: $verificationPlanPath"
}
if (Test-Path -LiteralPath $verificationResultPath) {
    throw "Deployment verification result already exists and will not be replaced: $verificationResultPath"
}
$verificationPlan = Import-Clixml -LiteralPath $verificationPlanPath
$verification = Test-RecoveryOfflineDeployment -Plan $verificationPlan
$verification | Export-Clixml -LiteralPath $verificationResultPath -Depth 30 -Force
if ($verification.Status -ne 'Succeeded' -or -not $verification.Data.Passed) {
    throw 'Disposable deployment failed separate read-only structural verification.'
}
return [pscustomobject][ordered]@{
    Status = 'Verified'
    VhdPath = $vhdPath
    DiskStableId = $plan.Parameters.Target.DiskStableId
    DeploymentOperationId = $plan.OperationId
    Verification = $verification
    Assertion = $verification.Data.Assertion
    BootTested = $false
}
