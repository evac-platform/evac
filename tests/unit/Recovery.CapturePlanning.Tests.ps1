#Requires -Version 5.1

Describe 'Recovery.CapturePlanning' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module `
            (Join-Path $root 'src/Core/Operations/Recovery.Core.psd1') `
            -Force
        $modulePath = Join-Path `
            $root `
            'src/Capture/Recovery.CapturePlanning.psd1'
    }

    BeforeEach {
        Remove-Module Recovery.CapturePlanning -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
        $sourceRoot = Join-Path $TestDrive 'offline-windows'
        $configRoot = Join-Path $sourceRoot 'Windows/System32/Config'
        [void][System.IO.Directory]::CreateDirectory($configRoot)
        [System.IO.File]::WriteAllText(
            (Join-Path $configRoot 'SYSTEM'),
            'offline hive placeholder'
        )
        $repositoryPath = Join-Path $TestDrive 'repository/RecoveryImages'
        [void][System.IO.Directory]::CreateDirectory($repositoryPath)
        $repositoryId = [Guid]::NewGuid()
        [System.IO.File]::WriteAllText(
            (Join-Path $repositoryPath 'repository.json'),
            ([ordered]@{
                    SchemaId = 'winpe-recovery.repository'
                    SchemaVersion = '1.0'
                    RepositoryId = $repositoryId.ToString()
                    CreatedAtUtc = [DateTime]::UtcNow.ToString('o')
                    FriendlyName = 'Capture test repository'
                    PublicationMode = 'AtomicRename'
                } | ConvertTo-Json)
        )
    }

    AfterEach {
        Remove-Module Recovery.CapturePlanning -ErrorAction SilentlyContinue
    }

    It 'binds each compression priority to an unexecuted single-WIM plan' -ForEach @(
        @{Mode='Speed'},@{Mode='Balanced'},@{Mode='Maximum'}
    ) {
        $plan = New-RecoveryOfflineCapturePlan `
            -CaptureType WindowsVolumeCapture `
            -SourceRoot $sourceRoot `
            -SourcePartitionStableId 'partition-guid-1' `
            -SourceSizeBytes 1000000 `
            -RepositoryId $repositoryId `
            -RepositoryPath $repositoryPath `
            -ProviderId microsoft.dism `
            -FriendlyName 'Workstation capture' -Compression $Mode

        $plan.SchemaId | Should -Be 'winpe-recovery.operation-plan'
        $plan.OperationType | Should -Be 'CaptureOfflineWindows'
        $plan.IsMutating | Should -BeTrue
        $plan.ProviderId | Should -Be 'microsoft.dism'
        $plan.Parameters.Source.PartitionStableId |
            Should -Be 'partition-guid-1'
        $plan.Parameters.Output.Format | Should -Be 'WIM'
        $plan.Parameters.Output.FormatStrategy | Should -Be 'SingleWim'
        $plan.Parameters.Compression | Should -Be $Mode
        $plan.Parameters.VerificationRequired | Should -BeTrue
        $plan.Parameters.PublishAfterVerification | Should -BeFalse
        $plan.PlannedMutations.Action |
            Should -Contain 'CaptureSourceVolumeToWim'
        Test-Path -LiteralPath $plan.Parameters.Output.StagingPath |
            Should -BeFalse
    }

    It 'plans split WIM output for an advertised repository file limit' {
        $plan = New-RecoveryOfflineCapturePlan `
            -CaptureType WindowsVolumeCapture `
            -SourceRoot $sourceRoot `
            -SourcePartitionStableId 'partition-guid-1' `
            -SourceSizeBytes 5000 `
            -RepositoryId $repositoryId `
            -RepositoryPath $repositoryPath `
            -ProviderId microsoft.dism `
            -FriendlyName 'Split capture' `
            -RepositoryMaximumFileBytes 4096

        $plan.Parameters.Output.Format | Should -Be 'SplitWIM'
        $plan.Parameters.Output.FormatStrategy |
            Should -Be 'SplitForAdvertisedFileLimit'
        $plan.Parameters.Output.ImagePath | Should -Match 'windows\.swm$'
        $plan.PlannedMutations.Action |
            Should -Contain 'CaptureSourceVolumeToSplitWim'
    }

    It 'requires an affirmative declaration for generalized deployment' {
        $parameters = @{
            CaptureType = 'GeneralizedDeployment'
            SourceRoot = $sourceRoot
            SourcePartitionStableId = 'partition-guid-1'
            SourceSizeBytes = 1000
            RepositoryId = $repositoryId
            RepositoryPath = $repositoryPath
            ProviderId = 'microsoft.dism'
            FriendlyName = 'Deployment image'
        }
        { New-RecoveryOfflineCapturePlan @parameters } |
            Should -Throw '*affirmative technician generalization declaration*'

        $plan = New-RecoveryOfflineCapturePlan `
            @parameters `
            -ConfirmGeneralized
        $plan.Parameters.GeneralizationDeclaration.DeclaredByTechnician |
            Should -BeTrue
    }

    It 'requires an explicit override for conflicting generalization evidence' {
        $base = @{
            CaptureType = 'GeneralizedDeployment'
            SourceRoot = $sourceRoot
            SourcePartitionStableId = 'partition-guid-1'
            SourceSizeBytes = 1000
            RepositoryId = $repositoryId
            RepositoryPath = $repositoryPath
            ProviderId = 'microsoft.dism'
            FriendlyName = 'Deployment image'
            ConfirmGeneralized = $true
            ConflictingGeneralizationEvidence = $true
        }
        { New-RecoveryOfflineCapturePlan @base } |
            Should -Throw '*requires an explicit override*'

        $base.OverrideConflictingGeneralizationEvidence = $true
        $plan = New-RecoveryOfflineCapturePlan @base
        $plan.Parameters.GeneralizationDeclaration.
            ConflictingEvidenceOverride | Should -BeTrue
    }

    It 'binds recovery snapshots to explicit disk identity and layout' {
        $layout = [pscustomobject]@{
            DiskStableId = 'disk-unique-id'
            PartitionStyle = 'GPT'
            Partitions = @([pscustomobject]@{
                    Role = 'Windows'
                    PartitionStableId = 'partition-guid-1'
                    SizeBytes = 1000
                })
        }
        $plan = New-RecoveryOfflineCapturePlan `
            -CaptureType RecoverySnapshot `
            -SourceRoot $sourceRoot `
            -SourcePartitionStableId 'partition-guid-1' `
            -SourceDiskStableId 'disk-unique-id' `
            -SourceSizeBytes 1000 `
            -RepositoryId $repositoryId `
            -RepositoryPath $repositoryPath `
            -ProviderId microsoft.dism `
            -FriendlyName 'Recovery snapshot' `
            -LayoutSnapshot $layout

        $plan.Parameters.LayoutSnapshot.DiskStableId |
            Should -Be 'disk-unique-id'
    }

    It 'rejects nested source and repository paths' {
        $nestedRepository = Join-Path $sourceRoot 'repository'
        [void][System.IO.Directory]::CreateDirectory($nestedRepository)
        [System.IO.File]::Copy(
            (Join-Path $repositoryPath 'repository.json'),
            (Join-Path $nestedRepository 'repository.json')
        )

        {
            New-RecoveryOfflineCapturePlan `
                -CaptureType WindowsVolumeCapture `
                -SourceRoot $sourceRoot `
                -SourcePartitionStableId 'partition-guid-1' `
                -SourceSizeBytes 1000 `
                -RepositoryId $repositoryId `
                -RepositoryPath $nestedRepository `
                -ProviderId microsoft.dism `
                -FriendlyName 'Unsafe capture'
        } | Should -Throw '*must be independent paths*'
    }

    It 'rejects drive letters and disk numbers as stable identities' {
        foreach ($unsafeIdentity in @('C:', '0')) {
            {
                New-RecoveryOfflineCapturePlan `
                    -CaptureType WindowsVolumeCapture `
                    -SourceRoot $sourceRoot `
                    -SourcePartitionStableId $unsafeIdentity `
                    -SourceSizeBytes 1000 `
                    -RepositoryId $repositoryId `
                    -RepositoryPath $repositoryPath `
                    -ProviderId microsoft.dism `
                    -FriendlyName 'Unsafe identity'
            } | Should -Throw '*must be a stable identity*'
        }
    }

    It 'rejects a repair-needed destination volume during fresh physical binding' {
        $inventory = [pscustomobject]@{
            Disks = @(
                [pscustomobject]@{ DiskNumber=0; StableId='source-disk'; BusType='NVMe'; HealthStatus='Healthy'; OperationalStatus=@('Online'); IsBoot=$false; IsReadOnly=$false }
                [pscustomobject]@{ DiskNumber=4; StableId='destination-disk'; BusType='USB'; HealthStatus='Healthy'; OperationalStatus=@('Online'); IsBoot=$false; IsReadOnly=$false }
            )
            Partitions = @(
                [pscustomobject]@{ DiskNumber=0; StableId='source-partition'; SizeBytes=[UInt64]1000; IsBoot=$false; IsReadOnly=$false; AccessPaths=@($sourceRoot); FileSystem='NTFS' }
                [pscustomobject]@{ DiskNumber=4; StableId='destination-partition'; SizeBytes=[UInt64]2000; SizeRemainingBytes=[UInt64]2000; IsBoot=$false; IsReadOnly=$false; AccessPaths=@($repositoryPath); FileSystem='NTFS'; VolumeHealthStatus='Warning'; VolumeOperationalStatus=@('Full Repair Needed') }
            )
        }

        {
            Get-RecoveryCaptureStorageBinding `
                -SourceRoot $sourceRoot `
                -SourcePartitionStableId 'source-partition' `
                -SourceDiskStableId 'source-disk' `
                -SourceSizeBytes 1000 `
                -RepositoryPath $repositoryPath `
                -DestinationPartitionStableId 'destination-partition' `
                -DestinationDiskStableId 'destination-disk' `
                -Inventory $inventory
        } | Should -Throw '*Healthy/OK filesystem status*'
    }

    It 'plans capture with numeric native disk identities bound to fresh storage discovery' {
        $script:numericCaptureInventory = [pscustomobject]@{
            Disks = @(
                [pscustomobject]@{DiskNumber=0;StableId='123456789';BusType='NVMe';IsBoot=$false;IsReadOnly=$false}
                [pscustomobject]@{DiskNumber=4;StableId='03046424112125063741';BusType='USB';IsBoot=$false;IsReadOnly=$false;HealthStatus='Healthy';OperationalStatus=@('Online')}
            )
            Partitions = @(
                [pscustomobject]@{DiskNumber=0;StableId='source-partition';SizeBytes=[UInt64]1000;IsBoot=$false;AccessPaths=@($sourceRoot);FileSystem='NTFS'}
                [pscustomobject]@{DiskNumber=4;StableId='destination-partition';SizeBytes=[UInt64]2000;SizeRemainingBytes=[UInt64]2000;IsReadOnly=$false;AccessPaths=@($repositoryPath);FileSystem='NTFS';VolumeHealthStatus='Healthy';VolumeOperationalStatus=@('OK')}
            )
        }
        Mock -ModuleName Recovery.CapturePlanning Get-RecoveryStorageInventory { $script:numericCaptureInventory }
        $plan=New-RecoveryOfflineCapturePlan -CaptureType WindowsVolumeCapture `
            -SourceRoot $sourceRoot -SourcePartitionStableId source-partition `
            -SourceDiskStableId '123456789' -SourceSizeBytes 1000 `
            -RepositoryId $repositoryId -RepositoryPath $repositoryPath `
            -DestinationDiskStableId '03046424112125063741' `
            -DestinationPartitionStableId destination-partition `
            -ProviderId microsoft.dism -FriendlyName 'Numeric identity regression'
        $plan.Parameters.PhysicalBinding.DestinationDiskStableId | Should -Be '03046424112125063741'
        Test-Path -LiteralPath $plan.Parameters.Output.StagingPath | Should -BeFalse
    }

    It 'creates a separate read-only verification plan' {
        $capturePlan = New-RecoveryOfflineCapturePlan `
            -CaptureType WindowsVolumeCapture `
            -SourceRoot $sourceRoot `
            -SourcePartitionStableId 'partition-guid-1' `
            -SourceSizeBytes 1000 `
            -RepositoryId $repositoryId `
            -RepositoryPath $repositoryPath `
            -ProviderId microsoft.dism `
            -FriendlyName 'Verify separately'

        $verificationPlan = New-RecoveryCaptureVerificationPlan `
            -CapturePlan $capturePlan

        $verificationPlan.OperationType | Should -Be 'VerifyCapturedImageSet'
        $verificationPlan.IsMutating | Should -BeFalse
        $verificationPlan.ProviderId | Should -Be 'microsoft.dism'
        $verificationPlan.Parameters.CaptureOperationId |
            Should -Be $capturePlan.OperationId
        $verificationPlan.Parameters.CapturePlanFingerprint |
            Should -Be (Get-RecoveryOperationPlanFingerprint $capturePlan)
        $verificationPlan.Parameters.CaptureType |
            Should -Be 'WindowsVolumeCapture'
        $verificationPlan.Parameters.RepositoryId |
            Should -Be $capturePlan.Parameters.Repository.RepositoryId
        $verificationPlan.Parameters.ExpectedSourceSizeBytes |
            Should -Be $capturePlan.Parameters.Source.SizeBytes
        $verificationPlan.PlannedMutations.Count | Should -Be 0
    }

    It 'contains no capture or filesystem mutation implementation' {
        $tokens = $null
        $parseErrors = $null
        $ast = [Management.Automation.Language.Parser]::ParseFile(
            (Join-Path `
                (Split-Path -Parent $modulePath) `
                'Recovery.CapturePlanning.psm1'),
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
                'Add-WindowsImage'
                'Dism.exe'
                'Export-WindowsImage'
                'New-Item'
                'Remove-Item'
                'Set-Content'
            )) {
            $commands | Should -Not -Contain $forbidden
        }
    }
}
