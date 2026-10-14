#Requires -Version 5.1

Describe 'Recovery.CaptureExecution' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Core/Operations/Recovery.Core.psd1') -Force
        Import-Module (Join-Path $root 'src/Core/Confirmation/Recovery.Confirmation.psd1') -Force
        Import-Module (Join-Path $root 'src/Capture/Recovery.CapturePlanning.psd1') -Force
        Import-Module (Join-Path $root 'src/Capture/Recovery.CaptureExecution.psd1') -Force
    }

    BeforeEach {
        $source = Join-Path $TestDrive ([Guid]::NewGuid().ToString())
        $repositoryRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString())
        $repository = Join-Path $repositoryRoot 'RecoveryImages'
        [void][IO.Directory]::CreateDirectory((Join-Path $source 'Windows\System32\Config'))
        [IO.File]::WriteAllText((Join-Path $source 'Windows\System32\Config\SYSTEM'), 'hive')
        [void][IO.Directory]::CreateDirectory($repository)
        $repositoryId = [Guid]::NewGuid()
        [IO.File]::WriteAllText((Join-Path $repository 'repository.json'), (@{
                    SchemaId = 'winpe-recovery.repository'; SchemaVersion = '1.0'
                    RepositoryId = $repositoryId; FriendlyName = 'test'
                    CreatedAtUtc = [DateTime]::UtcNow.ToString('o')
                    PublicationMode = 'AtomicRename'
                } | ConvertTo-Json))
        $storage = [pscustomobject]@{
            Disks = @(
                [pscustomobject]@{ StableId = 'source-disk'; DiskNumber = 7; BusType = 'NVMe'; HealthStatus = 'Healthy'; OperationalStatus = @('Online'); IsBoot = $false; IsSystem = $false; IsReadOnly = $false }
                [pscustomobject]@{ StableId = 'destination-disk'; DiskNumber = 9; BusType = 'USB'; HealthStatus = 'Healthy'; OperationalStatus = @('Online'); IsBoot = $false; IsSystem = $false; IsReadOnly = $false }
            )
            Partitions = @(
                [pscustomobject]@{ StableId = 'source-partition-id'; DiskNumber = 7; SizeBytes = [UInt64]4096; AccessPaths = @($source); IsBoot = $false; IsSystem = $false; IsReadOnly = $false; FileSystem = 'NTFS' }
                [pscustomobject]@{ StableId = 'destination-partition-id'; DiskNumber = 9; SizeBytes = [UInt64]8192; SizeRemainingBytes = [UInt64]8192; AccessPaths = @($repositoryRoot); IsBoot = $false; IsSystem = $false; IsReadOnly = $false; FileSystem = 'NTFS'; VolumeHealthStatus = 'Healthy'; VolumeOperationalStatus = @('OK') }
            )
        }
        Mock -ModuleName Recovery.CapturePlanning Get-RecoveryStorageInventory { $storage }
        $plan = New-RecoveryOfflineCapturePlan -CaptureType WindowsVolumeCapture -SourceRoot $source -SourcePartitionStableId 'source-partition-id' -SourceDiskStableId 'source-disk' -DestinationDiskStableId 'destination-disk' -DestinationPartitionStableId 'destination-partition-id' -SourceSizeBytes 4096 -RepositoryId $repositoryId -RepositoryPath $repository -ProviderId test.capture -FriendlyName 'Test capture'
        $challenge = New-RecoveryOperationConfirmationChallenge $plan
        $identity = [pscustomobject]@{ SchemaId = 'winpe-recovery.runtime-build'; PlatformVersion = '0.1.0'; GitCommit = $null }
        Mock -ModuleName Recovery.CaptureExecution Get-RecoveryStorageInventory {
            $storage
        }
    }

    It 'executes a confirmed provider capture into owned unverified staging' {
        $provider = New-RecoveryProviderDescriptor -ProviderId test.capture -Name Test -Version 1 -Capabilities @((New-RecoveryCapability -Name CaptureOfflineWindows -IsMutating $true -Formats WIM)) -Constraints @{ Available = $true } -Handlers @{ CaptureOfflineWindows = { param($SourceRoot,$ImagePath,$ImageName,$Compression); [IO.File]::WriteAllText($ImagePath, 'image'); [pscustomobject]@{ ImagePath = $ImagePath; Format = 'WIM'; SizeBytes = [UInt64](Get-Item $ImagePath).Length; ImageIndex = 1 } } }
        $result = Invoke-RecoveryOfflineCapture -Plan $plan -Challenge $challenge -ConfirmedPlanId $plan.OperationId -ConfirmationText $challenge.RequiredPhrase -RuntimeIdentity $identity -Providers @($provider) -Confirm:$false

        $result.Status | Should -Be 'SucceededWithWarnings'
        Test-Path (Join-Path $plan.Parameters.Output.StagingPath 'images\windows.wim') | Should -BeTrue
        Test-Path (Join-Path $plan.Parameters.Output.StagingPath 'manifest.json') | Should -BeTrue
        Test-Path (Join-Path $plan.Parameters.Output.StagingPath 'checksums.json') | Should -BeFalse
        $result.Data.Journal.State | Should -Be 'Completed'
        Test-Path -LiteralPath $result.Data.LatestJournalSnapshot |
            Should -BeTrue
        @(Get-ChildItem `
                -LiteralPath (Split-Path $result.Data.LatestJournalSnapshot) `
                -File `
                -Filter '*.json').Count | Should -Be 9
        $result.Data.VerificationPlan.OperationType | Should -Be 'VerifyCapturedImageSet'
    }

    It 'preserves operation-owned staging after provider failure' {
        $provider = New-RecoveryProviderDescriptor -ProviderId test.capture -Name Test -Version 1 -Capabilities @((New-RecoveryCapability -Name CaptureOfflineWindows -IsMutating $true -Formats WIM)) -Constraints @{ Available = $true } -Handlers @{ CaptureOfflineWindows = { throw 'mock capture failure' } }
        $result = Invoke-RecoveryOfflineCapture -Plan $plan -Challenge $challenge -ConfirmedPlanId $plan.OperationId -ConfirmationText $challenge.RequiredPhrase -RuntimeIdentity $identity -Providers @($provider) -Confirm:$false

        $result.Status | Should -Be 'Failed'
        $failure = Get-Content -LiteralPath (Join-Path $plan.Parameters.Output.StagingPath 'capture-failure.json') -Raw | ConvertFrom-Json
        $failure.TechnicalDetails | Should -Match 'mock capture failure'
        $result.Errors[0].TechnicalDetails | Should -Match 'mock capture failure'
        $result.Data.PreservedForInspection | Should -BeTrue
        Test-Path (Join-Path $plan.Parameters.Output.StagingPath '.capture-operation.json') | Should -BeTrue
        $result.Data.Journal.State | Should -Be 'Failed'
        Test-Path -LiteralPath $result.Data.LatestJournalSnapshot |
            Should -BeTrue
    }

    It 'honors cancellation after provider capture and preserves staged evidence' {
        $cancellation = New-Object System.Threading.CancellationTokenSource
        $provider = New-RecoveryProviderDescriptor -ProviderId test.capture -Name Test -Version 1 -Capabilities @((New-RecoveryCapability -Name CaptureOfflineWindows -IsMutating $true -Formats WIM)) -Constraints @{ Available = $true } -Handlers @{ CaptureOfflineWindows = { param($SourceRoot,$ImagePath,$ImageName,$Compression); [IO.File]::WriteAllText($ImagePath, 'image'); $cancellation.Cancel(); [pscustomobject]@{ ImagePath = $ImagePath; Format = 'WIM'; SizeBytes = [UInt64](Get-Item $ImagePath).Length; ImageIndex = 1 } }.GetNewClosure() }

        $result = Invoke-RecoveryOfflineCapture -Plan $plan -Challenge $challenge -ConfirmedPlanId $plan.OperationId -ConfirmationText $challenge.RequiredPhrase -RuntimeIdentity $identity -Providers @($provider) -CancellationToken $cancellation.Token -Confirm:$false

        $result.Status | Should -Be 'Cancelled'
        $result.Data.PreservedForInspection | Should -BeTrue
        Test-Path (Join-Path $plan.Parameters.Output.StagingPath 'images\windows.wim') | Should -BeTrue
        Test-Path (Join-Path $plan.Parameters.Output.StagingPath 'manifest.json') | Should -BeFalse
        $result.Data.Journal.State | Should -Be 'Cancelled'
        $result.Data.Journal.ActiveMutationSequence | Should -BeNullOrEmpty
        Test-Path -LiteralPath $result.Data.LatestJournalSnapshot |
            Should -BeTrue
    }

    It 'honors cancellation before mutation without creating staging' {
        $cancellation = New-Object System.Threading.CancellationTokenSource
        $cancellation.Cancel()
        $provider = New-RecoveryProviderDescriptor -ProviderId test.capture -Name Test -Version 1 -Capabilities @((New-RecoveryCapability -Name CaptureOfflineWindows -IsMutating $true -Formats WIM)) -Constraints @{ Available = $true } -Handlers @{ CaptureOfflineWindows = { throw 'must not run' } }

        $result = Invoke-RecoveryOfflineCapture -Plan $plan -Challenge $challenge -ConfirmedPlanId $plan.OperationId -ConfirmationText $challenge.RequiredPhrase -RuntimeIdentity $identity -Providers @($provider) -CancellationToken $cancellation.Token -Confirm:$false

        $result.Status | Should -Be 'Cancelled'
        $result.Data.PreservedForInspection | Should -BeFalse
        $result.Data.Journal.State | Should -Be 'Cancelled'
        $result.Data.LatestJournalSnapshot | Should -BeNullOrEmpty
        Test-Path $plan.Parameters.Output.StagingPath | Should -BeFalse
    }

    It 'rejects changed identity before creating staging' {
        $storage.Partitions[0].StableId = 'different'
        { Invoke-RecoveryOfflineCapture -Plan $plan -Challenge $challenge -ConfirmedPlanId $plan.OperationId -ConfirmationText $challenge.RequiredPhrase -RuntimeIdentity $identity -Providers @() -Confirm:$false } | Should -Throw '*changed after simulation*'
        Test-Path $plan.Parameters.Output.StagingPath | Should -BeFalse
    }

    It 'rejects an unbound historical plan before staging or provider invocation' {
        $plan.Parameters.PhysicalBinding = $null
        $challenge = New-RecoveryOperationConfirmationChallenge $plan
        { Invoke-RecoveryOfflineCapture -Plan $plan -Challenge $challenge -ConfirmedPlanId $plan.OperationId -ConfirmationText $challenge.RequiredPhrase -RuntimeIdentity $identity -Providers @() -Confirm:$false } | Should -Throw '*explicit physical*'
        Test-Path $plan.Parameters.Output.StagingPath | Should -BeFalse
    }

    It 'rejects source access path reassignment after confirmation without writes' {
        $storage.Partitions[0].AccessPaths = @('unrelated-path')
        { Invoke-RecoveryOfflineCapture -Plan $plan -Challenge $challenge -ConfirmedPlanId $plan.OperationId -ConfirmationText $challenge.RequiredPhrase -RuntimeIdentity $identity -Providers @() -Confirm:$false } | Should -Throw '*access path*'
        Test-Path $plan.Parameters.Output.StagingPath | Should -BeFalse
    }

    It 'rejects split output before confirmation or mutation' {
        $plan.Parameters.Output.Format = 'SplitWIM'
        { Invoke-RecoveryOfflineCapture -Plan $plan -Challenge $challenge -ConfirmedPlanId $plan.OperationId -ConfirmationText $challenge.RequiredPhrase -RuntimeIdentity $identity -Providers @() -Confirm:$false } | Should -Throw '*single-WIM*'
        Test-Path $plan.Parameters.Output.StagingPath | Should -BeFalse
    }

    It 'does not execute broader capture types before their metadata contract is ready' {
        $plan.Parameters.CaptureType = 'RecoverySnapshot'
        { Invoke-RecoveryOfflineCapture -Plan $plan -Challenge $challenge -ConfirmedPlanId $plan.OperationId -ConfirmationText $challenge.RequiredPhrase -RuntimeIdentity $identity -Providers @() -Confirm:$false } | Should -Throw '*only WindowsVolumeCapture*'
        Test-Path $plan.Parameters.Output.StagingPath | Should -BeFalse
    }
}
