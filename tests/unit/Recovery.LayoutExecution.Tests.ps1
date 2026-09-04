#Requires -Version 5.1

Describe 'Recovery.LayoutExecution' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Core/Operations/Recovery.Core.psd1') -Force
        Import-Module (Join-Path $root 'src/Core/Confirmation/Recovery.Confirmation.psd1') -Force
        Import-Module (Join-Path $root 'src/Layout/Recovery.LayoutPlanning.psd1') -Force
        Import-Module (Join-Path $root 'src/Layout/Recovery.LayoutExecution.psd1') -Force
    }

    BeforeEach {
        $imageSetId = [Guid]::NewGuid()
        $script:targetSnapshot = [pscustomobject]@{
            StableId = 'target-disk-unique-id'
            SizeBytes = [UInt64]1000000000
            PartitionStyle = 'GPT'
            IsBoot = $false
            IsSystem = $false
            IsReadOnly = $false
            IsOffline = $false
            Partitions = @([pscustomobject]@{
                    StableId = 'old-partition-id'
                    OffsetBytes = [UInt64]1048576
                    SizeBytes = [UInt64]500000000
                    Type = 'Basic'
                })
        }
        $desiredLayout = [pscustomobject]@{
            SchemaId = 'winpe-recovery.image-set-layout'
            SchemaVersion = '1.0'
            ImageSetId = $imageSetId.ToString()
            LayoutKind = 'SemanticDisk'
            BootMode = 'UEFI'
            PartitionStyle = 'GPT'
            Partitions = @(
                [pscustomobject]@{ Order = 1; Role = 'EFI'; SizeBytes = [UInt64]100000000; Filesystem = 'FAT32' }
                [pscustomobject]@{ Order = 2; Role = 'MSR'; SizeBytes = [UInt64]16000000; Filesystem = $null }
                [pscustomobject]@{ Order = 3; Role = 'Windows'; SizeBytes = [UInt64]700000000; Filesystem = 'NTFS' }
            )
        }
        $script:executionPlan = New-RecoveryBareMetalLayoutPlan `
            -TargetDiskStableId $targetSnapshot.StableId `
            -TargetDiskSnapshot $targetSnapshot `
            -ImageSetId $imageSetId `
            -DesiredLayout $desiredLayout `
            -ProviderId microsoft.storage
        $script:currentSnapshot = $targetSnapshot |
            ConvertTo-Json -Depth 8 | ConvertFrom-Json
        $script:challenge = New-RecoveryOperationConfirmationChallenge $executionPlan
        $script:calls = New-Object System.Collections.Generic.List[string]
        $script:provider = New-RecoveryProviderDescriptor `
            -ProviderId microsoft.storage `
            -Name Test `
            -Version 1 `
            -Capabilities @(
                (New-RecoveryCapability -Name ClearSelectedDisk -IsMutating $true)
                (New-RecoveryCapability -Name InitializeSelectedDiskGpt -IsMutating $true)
                (New-RecoveryCapability -Name NormalizeInitializedDisk -IsMutating $true)
                (New-RecoveryCapability -Name CreateGptPartition -IsMutating $true)
                (New-RecoveryCapability -Name FormatPlannedPartition -IsMutating $true)
            ) `
            -Constraints @{ Available = $true; SupportsWinReAttributes = $false } `
            -Handlers @{
                ClearSelectedDisk = { param($DiskNumber); $script:calls.Add("clear:$DiskNumber") }
                InitializeSelectedDiskGpt = { param($DiskNumber); $script:calls.Add("initialize:$DiskNumber") }
                NormalizeInitializedDisk = { param($DiskNumber); $script:calls.Add("normalize:$DiskNumber") }
                CreateGptPartition = {
                    param($DiskNumber,$SizeBytes,$GptType)
                    $script:calls.Add(('create:{0}:{1}:{2}' -f `
                            $DiskNumber, $SizeBytes, $GptType))
                    [pscustomobject]@{ DiskNumber = $DiskNumber; SizeBytes = $SizeBytes; GptType = $GptType }
                }
                FormatPlannedPartition = {
                    param($Partition,$FileSystem)
                    $script:calls.Add("format:$($Partition.SizeBytes):$FileSystem")
                }
            }

        Mock -ModuleName Recovery.LayoutExecution Get-RecoveryStorageInventory {
            [pscustomobject]@{
                Disks = @([pscustomobject]@{
                        StableId = $script:currentSnapshot.StableId
                        DiskNumber = 7
                        SizeBytes = $script:currentSnapshot.SizeBytes
                        PartitionStyle = $script:currentSnapshot.PartitionStyle
                        IsBoot = $script:currentSnapshot.IsBoot
                        IsSystem = $script:currentSnapshot.IsSystem
                        IsReadOnly = $script:currentSnapshot.IsReadOnly
                        IsOffline = $script:currentSnapshot.IsOffline
                    })
                Partitions = @([pscustomobject]@{
                        StableId = $script:currentSnapshot.Partitions[0].StableId
                        DiskNumber = 7
                        OffsetBytes = $script:currentSnapshot.Partitions[0].OffsetBytes
                        SizeBytes = $script:currentSnapshot.Partitions[0].SizeBytes
                        Type = $script:currentSnapshot.Partitions[0].Type
                    })
            }
        }
    }

    It 'executes only the confirmed mutations and returns separate verification' {
        $result = Invoke-RecoveryGptLayoutReconstruction `
            -Plan $executionPlan -Challenge $challenge `
            -ConfirmedPlanId $executionPlan.OperationId `
            -ConfirmationText $challenge.RequiredPhrase `
            -Providers @($provider) -Confirm:$false

        $result.Status | Should -Be 'SucceededWithWarnings'
        $calls.Count | Should -Be 8
        $calls[0] | Should -Be 'clear:7'
        $calls[1] | Should -Be 'initialize:7'
        $calls[2] | Should -Be 'normalize:7'
        $result.Data.Journal.State | Should -Be 'Completed'
        $result.Data.Journal.LastCompletedMutationSequence | Should -Be 8
        $result.Data.VerificationPlan.OperationType | Should -Be 'VerifyGptDiskLayout'
        $result.Data.CreatedPartitionReferences.Count | Should -Be 3
    }

    It 'rejects stale confirmation and mutation drift before calling a provider' {
        { Invoke-RecoveryGptLayoutReconstruction `
                -Plan $executionPlan -Challenge $challenge `
                -ConfirmedPlanId $executionPlan.OperationId `
                -ConfirmationText wrong -Providers @($provider) `
                -Confirm:$false } | Should -Throw '*exactly match*'
        $calls.Count | Should -Be 0

        $executionPlan.PlannedMutations[0].Source = 'different-snapshot'
        { Invoke-RecoveryGptLayoutReconstruction `
                -Plan $executionPlan -Challenge $challenge `
                -ConfirmedPlanId $executionPlan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase `
                -Providers @($provider) -Confirm:$false } |
            Should -Throw '*do not match*'
        $calls.Count | Should -Be 0
    }

    It 'rejects a changed or unsafe selected disk before mutation' {
        $script:currentSnapshot.Partitions[0].SizeBytes = [UInt64]499999999
        { Invoke-RecoveryGptLayoutReconstruction `
                -Plan $executionPlan -Challenge $challenge `
                -ConfirmedPlanId $executionPlan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase `
                -Providers @($provider) -Confirm:$false } |
            Should -Throw '*snapshot changed*'
        $calls.Count | Should -Be 0

        $script:currentSnapshot.Partitions[0].SizeBytes = [UInt64]500000000
        $script:currentSnapshot.IsSystem = $true
        { Invoke-RecoveryGptLayoutReconstruction `
                -Plan $executionPlan -Challenge $challenge `
                -ConfirmedPlanId $executionPlan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase `
                -Providers @($provider) -Confirm:$false } |
            Should -Throw '*unsafe at execution: IsSystem*'
        $calls.Count | Should -Be 0
    }

    It 'rejects WinRE plans before any provider mutation' {
        $winRe = [pscustomobject]@{
            Reference = 'planned-winre-4'; Order = 4; Role = 'WinRE'
            SizeBytes = [UInt64]100000000
            GptType = '{de94bba4-06d1-4d40-a16a-bfd50179d6ac}'
            Filesystem = 'NTFS'
        }
        $executionPlan.Parameters.PlannedPartitions += $winRe
        { Invoke-RecoveryGptLayoutReconstruction `
                -Plan $executionPlan -Challenge $challenge `
                -ConfirmedPlanId $executionPlan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase `
                -Providers @($provider) -Confirm:$false } |
            Should -Throw '*does not support WinRE*'
        $calls.Count | Should -Be 0
    }

    It 'rejects a handcrafted unsupported partition contract' {
        $executionPlan.Parameters.PlannedPartitions[0].GptType =
            '{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}'
        $challenge = New-RecoveryOperationConfirmationChallenge $executionPlan

        { Invoke-RecoveryGptLayoutReconstruction `
                -Plan $executionPlan -Challenge $challenge `
                -ConfirmedPlanId $executionPlan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase `
                -Providers @($provider) -Confirm:$false } |
            Should -Throw '*supported EFI/MSR/Windows contract*'
        $calls.Count | Should -Be 0
    }

    It 'honors cancellation before the first mutation' {
        $cancellation = New-Object System.Threading.CancellationTokenSource
        $cancellation.Cancel()
        $result = Invoke-RecoveryGptLayoutReconstruction `
            -Plan $executionPlan -Challenge $challenge `
            -ConfirmedPlanId $executionPlan.OperationId `
            -ConfirmationText $challenge.RequiredPhrase `
            -Providers @($provider) `
            -CancellationToken $cancellation.Token -Confirm:$false

        $result.Status | Should -Be 'Cancelled'
        $result.Data.Journal.State | Should -Be 'Cancelled'
        $result.Data.ReinspectionRequired | Should -BeTrue
        $calls.Count | Should -Be 0
    }
}
