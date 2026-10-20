#Requires -Version 5.1

Describe 'Recovery.DeploymentExecution' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Core/Operations/Recovery.Core.psd1') -Force
        Import-Module (Join-Path $root 'src/Core/Confirmation/Recovery.Confirmation.psd1') -Force
        Import-Module (Join-Path $root 'src/Deployment/Recovery.DeploymentExecution.psd1') -Force

        function Get-TestDeploymentHash {
            param ([string]$Path)
            return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
        }
    }

    BeforeEach {
        $caseRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString())
        $repository = Join-Path $caseRoot 'repository'
        $imageSet = Join-Path $repository 'set'
        $images = Join-Path $imageSet 'images'
        $windows = Join-Path $caseRoot 'windows'
        $system = Join-Path $caseRoot 'system'
        foreach ($directory in @($images, $windows, $system)) {
            [void][IO.Directory]::CreateDirectory($directory)
        }
        $image = Join-Path $images 'windows.wim'
        $manifest = Join-Path $imageSet 'manifest.json'
        [IO.File]::WriteAllText($image, 'image')
        [IO.File]::WriteAllText($manifest, '{"manifest":true}')
        $repositoryId = [Guid]::NewGuid()
        $imageSetId = [Guid]::NewGuid()
        $script:executionPlan = New-RecoveryOperationPlan `
            -OperationType DeployOfflineWindows `
            -IsMutating $true `
            -ProviderId test.apply `
            -Parameters @{
                RequiredConfirmation = 'DEPLOY target-disk-id'
                RepartitionDisk = $false
                FormatPartitions = $false
                Source = [pscustomobject]@{
                    RepositoryId = $repositoryId
                    RepositoryPath = $repository
                    RepositoryDiskStableId = 'repository-disk-id'
                    RepositoryPartitionStableId = 'repository-partition-id'
                    ImageSetId = $imageSetId
                    ImageSetPath = $imageSet
                    ImagePath = $image
                    ImageIndex = 1
                    SizeBytes = [UInt64](Get-Item $image).Length
                    Sha256 = Get-TestDeploymentHash $image
                    ManifestSha256 = Get-TestDeploymentHash $manifest
                }
                Target = [pscustomobject]@{
                    DiskStableId = 'target-disk-id'
                    DiskSizeBytes = [UInt64]200000
                    WindowsPartitionStableId = 'windows-partition-id'
                    WindowsPartitionSizeBytes = [UInt64]150000
                    WindowsRoot = $windows
                    SystemPartitionStableId = 'system-partition-id'
                    SystemRoot = $system
                    ExistingWindowsDetected = $false
                }
                Evidence = [pscustomobject]@{
                    RelativePath = 'RecoveryPlatform/deployment-evidence.json'
                }
            } `
            -PlannedMutations @(
                [pscustomobject]@{ Sequence = 1; Action = 'ApplyImageToExistingWindowsPartition'; Source = $image; Target = $windows; TargetDiskStableId = 'target-disk-id'; TargetPartitionStableId = 'windows-partition-id' }
                [pscustomobject]@{ Sequence = 2; Action = 'CreateOrReplaceUefiBootFiles'; Source = $windows; Target = $system; TargetDiskStableId = 'target-disk-id'; TargetPartitionStableId = 'system-partition-id' }
                [pscustomobject]@{ Sequence = 3; Action = 'WriteDeploymentEvidenceMarker'; Source = $image; Target = (Join-Path $windows 'RecoveryPlatform/deployment-evidence.json'); TargetDiskStableId = 'target-disk-id'; TargetPartitionStableId = 'windows-partition-id' }
            )
        $script:challenge = New-RecoveryOperationConfirmationChallenge $executionPlan
        $script:applyCalls = 0
        $script:provider = New-RecoveryProviderDescriptor `
            -ProviderId test.apply `
            -Name Test `
            -Version 1 `
            -Capabilities @((New-RecoveryCapability `
                -Name ApplyOfflineWindows `
                -IsMutating $true)) `
            -Constraints @{ Available = $true } `
            -Handlers @{ ApplyOfflineWindows = {
                    param($ImagePath, $ImageIndex, $ApplyPath)
                    $script:applyCalls++
                    [pscustomobject]@{ ImagePath = $ImagePath; ImageIndex = $ImageIndex; ApplyPath = $ApplyPath }
                } }

        Mock -ModuleName Recovery.DeploymentExecution Find-RecoveryImageRepository {
            [pscustomobject]@{
                RepositoryId = [string]$script:executionPlan.Parameters.Source.RepositoryId
                State = 'Available'
            }
        }
        $script:inventory = [pscustomobject]@{
                Disks = @([pscustomobject]@{
                    StableId = 'target-disk-id'; DiskNumber = 7
                    SizeBytes = [UInt64]200000; PartitionStyle = 'GPT'
                    AddressableForMutation = $true
                    IsBoot = $false; IsSystem = $false
                    IsReadOnly = $false; IsOffline = $false
                }, [pscustomobject]@{
                    StableId = 'repository-disk-id'; DiskNumber = 8
                    SizeBytes = [UInt64]300000; PartitionStyle = 'GPT'
                })
                Partitions = @(
                    [pscustomobject]@{
                        StableId = 'windows-partition-id'; DiskNumber = 7
                        SizeBytes = [UInt64]150000
                        PartitionRole = 'BasicData'
                        AddressableForMutation = $true
                        IsBoot = $false; IsSystem = $false
                        IsReadOnly = $false; IsOffline = $false
                        AccessPaths = @($script:executionPlan.Parameters.Target.WindowsRoot)
                    }
                    [pscustomobject]@{
                        StableId = 'system-partition-id'; DiskNumber = 7
                        SizeBytes = [UInt64]10000
                        PartitionRole = 'EfiSystem'
                        AddressableForMutation = $true
                        IsBoot = $false; IsSystem = $false
                        IsReadOnly = $false; IsOffline = $false
                        AccessPaths = @($script:executionPlan.Parameters.Target.SystemRoot)
                    }
                    [pscustomobject]@{
                        StableId = 'repository-partition-id'; DiskNumber = 8
                        SizeBytes = [UInt64]200000
                        AccessPaths = @($script:executionPlan.Parameters.Source.RepositoryPath)
                    }
                )
            }
        Mock -ModuleName Recovery.DeploymentExecution Get-RecoveryStorageInventory {
            $script:inventory
        }
        Mock -ModuleName Recovery.DeploymentExecution Invoke-RecoveryUefiBootFileProvision {
            [pscustomobject]@{ WindowsPath = $WindowsRoot; SystemRoot = $SystemRoot; Firmware = 'UEFI' }
        }
    }

    It 'executes only the three confirmed mutations and returns separate verification' {
        $result = Invoke-RecoveryOfflineDeployment `
            -Plan $executionPlan `
            -Challenge $challenge `
            -ConfirmedPlanId $executionPlan.OperationId `
            -ConfirmationText $challenge.RequiredPhrase `
            -Providers @($provider) `
            -Confirm:$false

        $result.Status | Should -Be 'SucceededWithWarnings'
        $script:applyCalls | Should -Be 1
        $result.Data.Journal.State | Should -Be 'Completed'
        $result.Data.Journal.LastCompletedMutationSequence | Should -Be 3
        $result.Data.VerificationPlan.OperationType | Should -Be 'VerifyOfflineDeployment'
        Test-Path -LiteralPath $result.Data.EvidencePath -PathType Leaf |
            Should -BeTrue
        $evidence = Get-Content $result.Data.EvidencePath -Raw | ConvertFrom-Json
        $evidence.DeploymentPlanFingerprint |
            Should -Be (Get-RecoveryOperationPlanFingerprint $executionPlan)
    }

    It 'rejects stale confirmation before any mutation' {
        $result = $null
        { $result = Invoke-RecoveryOfflineDeployment `
                -Plan $executionPlan `
                -Challenge $challenge `
                -ConfirmedPlanId $executionPlan.OperationId `
                -ConfirmationText 'wrong' `
                -Providers @($provider) `
                -Confirm:$false } | Should -Throw '*exactly match*'
        $script:applyCalls | Should -Be 0
    }

    It 'rejects displayed mutations that diverge from execution parameters' {
        $executionPlan.PlannedMutations[0].Target =
            $executionPlan.Parameters.Target.SystemRoot
        { Invoke-RecoveryOfflineDeployment `
                -Plan $executionPlan `
                -Challenge $challenge `
                -ConfirmedPlanId $executionPlan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase `
                -Providers @($provider) `
                -Confirm:$false } | Should -Throw '*do not exactly match*'
        $script:applyCalls | Should -Be 0
    }

    It 'rejects a nonempty or previously detected Windows target' {
        [IO.File]::WriteAllText(
            (Join-Path $executionPlan.Parameters.Target.WindowsRoot 'keep.txt'),
            'keep')
        { Invoke-RecoveryOfflineDeployment `
                -Plan $executionPlan `
                -Challenge $challenge `
                -ConfirmedPlanId $executionPlan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase `
                -Providers @($provider) `
                -Confirm:$false } | Should -Throw '*no longer empty*'
        $script:applyCalls | Should -Be 0

        Remove-Item (Join-Path $executionPlan.Parameters.Target.WindowsRoot 'keep.txt')
        $executionPlan.Parameters.Target.ExistingWindowsDetected = $true
        { Invoke-RecoveryOfflineDeployment `
                -Plan $executionPlan `
                -Challenge $challenge `
                -ConfirmedPlanId $executionPlan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase `
                -Providers @($provider) `
                -Confirm:$false } | Should -Throw '*cannot replace an existing Windows*'
    }

    It 'rejects roots not attached to the selected stable partitions' {
        $script:inventory.Partitions[0].AccessPaths = @('Z:\')
        $script:inventory.Partitions[1].AccessPaths = @('Y:\')
        $script:inventory.Partitions[2].AccessPaths = @('X:\')
        { Invoke-RecoveryOfflineDeployment `
                -Plan $executionPlan `
                -Challenge $challenge `
                -ConfirmedPlanId $executionPlan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase `
                -Providers @($provider) `
                -Confirm:$false } | Should -Throw '*not attached*'
        $script:applyCalls | Should -Be 0
    }

    It 'rejects unsafe or unknown target disk state before mutation' {
        $script:inventory.Disks[0].AddressableForMutation = $false
        { Invoke-RecoveryOfflineDeployment `
                -Plan $executionPlan `
                -Challenge $challenge `
                -ConfirmedPlanId $executionPlan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase `
                -Providers @($provider) `
                -Confirm:$false } | Should -Throw '*not explicitly addressable*'
        $script:inventory.Disks[0].AddressableForMutation = $true

        foreach ($property in @('IsBoot','IsSystem','IsReadOnly','IsOffline')) {
            $script:inventory.Disks[0].$property = $true
            { Invoke-RecoveryOfflineDeployment `
                    -Plan $executionPlan `
                    -Challenge $challenge `
                    -ConfirmedPlanId $executionPlan.OperationId `
                    -ConfirmationText $challenge.RequiredPhrase `
                    -Providers @($provider) `
                    -Confirm:$false } | Should -Throw "*$property is true*"
            $script:inventory.Disks[0].$property = $false
        }
        $script:inventory.Disks[0].IsBoot = 'false'
        { Invoke-RecoveryOfflineDeployment `
                -Plan $executionPlan `
                -Challenge $challenge `
                -ConfirmedPlanId $executionPlan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase `
                -Providers @($provider) `
                -Confirm:$false } | Should -Throw '*safety state is unknown*'
        $script:applyCalls | Should -Be 0
    }

    It 'rejects unsafe or incorrectly typed target partitions before mutation' {
        $script:inventory.Partitions[0].IsReadOnly = $true
        { Invoke-RecoveryOfflineDeployment `
                -Plan $executionPlan `
                -Challenge $challenge `
                -ConfirmedPlanId $executionPlan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase `
                -Providers @($provider) `
                -Confirm:$false } | Should -Throw '*Windows partition*IsReadOnly is true*'

        $script:inventory.Partitions[0].IsReadOnly = $false
        $script:inventory.Partitions[0].PartitionRole = 'EfiSystem'
        { Invoke-RecoveryOfflineDeployment `
                -Plan $executionPlan `
                -Challenge $challenge `
                -ConfirmedPlanId $executionPlan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase `
                -Providers @($provider) `
                -Confirm:$false } | Should -Throw '*not a supported data partition*'

        $script:inventory.Partitions[0].PartitionRole = 'BasicData'
        $script:inventory.Partitions[1].PartitionRole = 'BasicData'
        { Invoke-RecoveryOfflineDeployment `
                -Plan $executionPlan `
                -Challenge $challenge `
                -ConfirmedPlanId $executionPlan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase `
                -Providers @($provider) `
                -Confirm:$false } | Should -Throw '*not an EFI system partition*'
        $script:applyCalls | Should -Be 0
    }

    It 'honors cancellation before the first mutation' {
        $source = New-Object Threading.CancellationTokenSource
        $source.Cancel()
        $result = Invoke-RecoveryOfflineDeployment `
            -Plan $executionPlan `
            -Challenge $challenge `
            -ConfirmedPlanId $executionPlan.OperationId `
            -ConfirmationText $challenge.RequiredPhrase `
            -Providers @($provider) `
            -CancellationToken $source.Token `
            -Confirm:$false
        $result.Status | Should -Be 'Cancelled'
        $result.Data.Journal.State | Should -Be 'Cancelled'
        $script:applyCalls | Should -Be 0
    }

    It 'archives inherited deployment evidence under its earlier operation ID without deleting it' {
        InModuleScope Recovery.DeploymentExecution -Parameters @{ Dir = $TestDrive } {
            param($Dir)
            $path = Join-Path $Dir 'deployment-evidence.json'
            $earlier = [Guid]::NewGuid().ToString()
            $text = (@{ SchemaId = 'winpe-recovery.deployment-evidence'; DeploymentOperationId = $earlier } | ConvertTo-Json)
            [IO.File]::WriteAllText($path, $text)

            $archive = Move-RecoveryInheritedEvidenceMarker -Path $path `
                -Plan ([pscustomobject]@{ OperationId = [Guid]::NewGuid().ToString() })

            Test-Path -LiteralPath $path | Should -BeFalse
            (Split-Path -Leaf $archive) | Should -Be ('deployment-evidence.previous-{0}.json' -f $earlier)
            [IO.File]::ReadAllText($archive) | Should -Be $text
        }
    }
}
