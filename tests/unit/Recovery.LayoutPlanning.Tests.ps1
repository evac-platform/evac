#Requires -Version 5.1

Describe 'Recovery.LayoutPlanning' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path `
            $root `
            'src/Layout/Recovery.LayoutPlanning.psd1'
        Import-Module (Join-Path $root 'src/Core/Operations/Recovery.Core.psd1') -Force
    }

    BeforeEach {
        Remove-Module Recovery.LayoutPlanning -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force

        $imageSetId = [Guid]::NewGuid()
        $targetSnapshot = [pscustomobject]@{
            StableId = 'target-disk-unique-id'
            SizeBytes = [UInt64]1000000000
            PartitionStyle = 'GPT'
            IsBoot = $false
            IsSystem = $false
            IsReadOnly = $false
            IsOffline = $false
            Partitions = @(
                [pscustomobject]@{
                    StableId = 'old-partition-id'
                    OffsetBytes = [UInt64]1048576
                    SizeBytes = [UInt64]500000000
                    Type = 'Basic'
                }
            )
        }
        $desiredLayout = [pscustomobject]@{
            SchemaId = 'winpe-recovery.image-set-layout'
            SchemaVersion = '1.0'
            ImageSetId = $imageSetId.ToString()
            LayoutKind = 'SemanticDisk'
            BootMode = 'UEFI'
            PartitionStyle = 'GPT'
            Partitions = @(
                [pscustomobject]@{
                    Order = 1
                    Role = 'EFI'
                    SizeBytes = [UInt64]100000000
                    Filesystem = 'FAT32'
                }
                [pscustomobject]@{
                    Order = 2
                    Role = 'MSR'
                    SizeBytes = [UInt64]16000000
                    Filesystem = $null
                }
                [pscustomobject]@{
                    Order = 3
                    Role = 'Windows'
                    SizeBytes = [UInt64]700000000
                    Filesystem = 'NTFS'
                }
                [pscustomobject]@{
                    Order = 4
                    Role = 'WinRE'
                    SizeBytes = [UInt64]100000000
                    Filesystem = 'NTFS'
                }
            )
        }
        $planParameters = @{
            TargetDiskStableId = 'target-disk-unique-id'
            TargetDiskSnapshot = $targetSnapshot
            ImageSetId = $imageSetId
            DesiredLayout = $desiredLayout
            ProviderId = 'microsoft.storage'
        }
    }

    AfterEach {
        Remove-Module Recovery.LayoutPlanning -ErrorAction SilentlyContinue
    }

    It 'creates an exact destructive GPT UEFI layout plan' {
        $plan = New-RecoveryBareMetalLayoutPlan @planParameters

        $plan.OperationType | Should -Be 'ReconstructGptDiskLayout'
        $plan.IsMutating | Should -BeTrue
        $plan.ProviderId | Should -Be 'microsoft.storage'
        $plan.Parameters.RequiredConfirmation |
            Should -Be 'ERASE target-disk-unique-id'
        $plan.Parameters.DestroysAllExistingData | Should -BeTrue
        $plan.Parameters.Target.SnapshotFingerprint |
            Should -Match '^[a-f0-9]{64}$'
        $plan.Parameters.DesiredLayoutFingerprint |
            Should -Match '^[a-f0-9]{64}$'
        $plan.Parameters.PlannedPartitions.Role | Should -Be @(
            'EFI'
            'MSR'
            'Windows'
            'WinRE'
        )
        $plan.Parameters.UnallocatedBytes | Should -Be 84000000
        $plan.PlannedMutations.Action | Should -Be @(
            'ClearSelectedDisk'
            'InitializeSelectedDiskGpt'
            'NormalizeInitializedDisk'
            'CreateGptPartition'
            'FormatPlannedPartition'
            'CreateGptPartition'
            'CreateGptPartition'
            'FormatPlannedPartition'
            'CreateGptPartition'
            'FormatPlannedPartition'
            'SetWinReGptAttributes'
        )
    }

    It 'does not invoke storage commands while planning' {
        $before = $targetSnapshot | ConvertTo-Json -Depth 8 -Compress

        [void](New-RecoveryBareMetalLayoutPlan @planParameters)

        ($targetSnapshot | ConvertTo-Json -Depth 8 -Compress) |
            Should -Be $before
    }

    It 'rejects disk numbers and mismatched target identities' {
        $parameters = $planParameters.Clone()
        $parameters.TargetDiskStableId = '0'
        { New-RecoveryBareMetalLayoutPlan @parameters } |
            Should -Throw '*must be a stable identity*'

        $parameters.TargetDiskStableId = 'another-disk-id'
        { New-RecoveryBareMetalLayoutPlan @parameters } |
            Should -Throw '*does not match the explicitly selected disk*'
    }

    It 'fails closed for unknown or unsafe target disk state' {
        foreach ($property in @('IsBoot', 'IsSystem', 'IsReadOnly', 'IsOffline')) {
            $unsafeSnapshot = $targetSnapshot |
                ConvertTo-Json -Depth 8 |
                ConvertFrom-Json
            $unsafeSnapshot.$property = $true
            $parameters = $planParameters.Clone()
            $parameters.TargetDiskSnapshot = $unsafeSnapshot
            { New-RecoveryBareMetalLayoutPlan @parameters } |
                Should -Throw "*$property is true*"
        }

        $unknownSnapshot = [pscustomobject]@{
            StableId = 'target-disk-unique-id'
            SizeBytes = [UInt64]1000000000
            PartitionStyle = 'RAW'
            IsBoot = $false
            IsSystem = $false
            IsReadOnly = $false
            Partitions = @()
        }
        $parameters = $planParameters.Clone()
        $parameters.TargetDiskSnapshot = $unknownSnapshot
        { New-RecoveryBareMetalLayoutPlan @parameters } |
            Should -Throw '*explicitly report IsOffline*'

        $malformedSnapshot = $targetSnapshot |
            ConvertTo-Json -Depth 8 |
            ConvertFrom-Json
        $malformedSnapshot.IsBoot = 'false'
        $parameters.TargetDiskSnapshot = $malformedSnapshot
        { New-RecoveryBareMetalLayoutPlan @parameters } |
            Should -Throw '*IsBoot must be a Boolean value*'
    }

    It 'requires complete current partition geometry in the target snapshot' {
        $parameters = $planParameters.Clone()
        $incompleteSnapshot = $targetSnapshot |
            ConvertTo-Json -Depth 8 |
            ConvertFrom-Json
        $incompleteSnapshot.Partitions[0].Type = $null
        $parameters.TargetDiskSnapshot = $incompleteSnapshot

        { New-RecoveryBareMetalLayoutPlan @parameters } |
            Should -Throw '*incomplete current partition geometry*'
    }

    It 'requires the selected Image Set and GPT UEFI semantic layout' {
        $parameters = $planParameters.Clone()
        $layout = $desiredLayout | ConvertTo-Json -Depth 8 | ConvertFrom-Json
        $layout.ImageSetId = [Guid]::NewGuid().ToString()
        $parameters.DesiredLayout = $layout
        { New-RecoveryBareMetalLayoutPlan @parameters } |
            Should -Throw '*does not belong to the explicitly selected Image Set*'

        $layout.ImageSetId = $imageSetId.ToString()
        $layout.PartitionStyle = 'MBR'
        { New-RecoveryBareMetalLayoutPlan @parameters } |
            Should -Throw '*only GPT/UEFI layouts*'
    }

    It 'rejects ambiguous partition roles and order' {
        $parameters = $planParameters.Clone()
        $layout = $desiredLayout | ConvertTo-Json -Depth 8 | ConvertFrom-Json
        $layout.Partitions[3].Role = 'Windows'
        $parameters.DesiredLayout = $layout
        { New-RecoveryBareMetalLayoutPlan @parameters } |
            Should -Throw "*invalid count for role 'Windows'*"

        $layout = $desiredLayout | ConvertTo-Json -Depth 8 | ConvertFrom-Json
        $layout.Partitions[2].Order = 2
        $parameters.DesiredLayout = $layout
        { New-RecoveryBareMetalLayoutPlan @parameters } |
            Should -Throw '*order must be unique and consecutive*'
    }

    It 'rejects oversized or implicit partition formats' {
        $parameters = $planParameters.Clone()
        $layout = $desiredLayout | ConvertTo-Json -Depth 8 | ConvertFrom-Json
        $layout.Partitions[2].SizeBytes = [UInt64]900000000
        $parameters.DesiredLayout = $layout
        { New-RecoveryBareMetalLayoutPlan @parameters } |
            Should -Throw '*sizes exceed*'

        $layout = $desiredLayout | ConvertTo-Json -Depth 8 | ConvertFrom-Json
        $layout.Partitions[0].Filesystem = 'NTFS'
        $parameters.DesiredLayout = $layout
        { New-RecoveryBareMetalLayoutPlan @parameters } |
            Should -Throw "*'EFI' must explicitly use FAT32*"
    }

    It 'creates a separate read-only layout verification plan' {
        $layoutPlan = New-RecoveryBareMetalLayoutPlan @planParameters
        $verification = New-RecoveryLayoutVerificationPlan `
            -LayoutPlan $layoutPlan

        $verification.OperationType | Should -Be 'VerifyGptDiskLayout'
        $verification.IsMutating | Should -BeFalse
        $verification.PlannedMutations.Count | Should -Be 0
        $verification.Parameters.TargetDiskStableId |
            Should -Be 'target-disk-unique-id'
        $verification.Parameters.Checks |
            Should -Contain 'PartitionTypeGuids'
        $verification.Parameters.SuccessAssertion |
            Should -Be 'DiskLayoutVerification: Passed'
        $verification.Parameters.LayoutPlanFingerprint |
            Should -Be (Get-RecoveryOperationPlanFingerprint $layoutPlan)
    }

    It 'contains no disk mutation implementation' {
        $tokens = $null
        $parseErrors = $null
        $ast = [Management.Automation.Language.Parser]::ParseFile(
            (Join-Path `
                (Split-Path -Parent $modulePath) `
                'Recovery.LayoutPlanning.psm1'),
            [ref]$tokens,
            [ref]$parseErrors
        )
        $commands = @($ast.FindAll(
                {
                    param($node)
                    $node -is [Management.Automation.Language.CommandAst]
                },
                $true
            ) | ForEach-Object { $_.GetCommandName() })

        $parseErrors.Count | Should -Be 0
        foreach ($forbidden in @(
                'Clear-Disk'
                'Format-Volume'
                'Initialize-Disk'
                'New-Partition'
                'Remove-Partition'
                'Set-Disk'
                'Set-Partition'
            )) {
            $commands | Should -Not -Contain $forbidden
        }
    }
}
