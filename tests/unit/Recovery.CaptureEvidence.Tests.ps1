#Requires -Version 5.1

Describe 'Recovery.CaptureEvidence' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Core/Operations/Recovery.Core.psd1') -Force
        Import-Module (Join-Path $root 'src/Core/Confirmation/Recovery.Confirmation.psd1') -Force
        Import-Module (Join-Path $root 'src/Capture/Recovery.CapturePlanning.psd1') -Force
        Import-Module (Join-Path $root 'src/Capture/Recovery.CaptureVerification.psd1') -Force
        Import-Module (Join-Path $root 'src/Capture/Recovery.CaptureEvidence.psd1') -Force
    }

    BeforeEach {
        $source = Join-Path $TestDrive 'source'
        $repository = Join-Path $TestDrive 'repository\RecoveryImages'
        [void][IO.Directory]::CreateDirectory((Join-Path $source 'Windows\System32\Config'))
        [IO.File]::WriteAllText((Join-Path $source 'Windows\System32\Config\SYSTEM'), 'hive')
        [void][IO.Directory]::CreateDirectory($repository)
        $repositoryId = [Guid]::NewGuid()
        [IO.File]::WriteAllText((Join-Path $repository 'repository.json'), (@{
                    SchemaId = 'winpe-recovery.repository'; SchemaVersion = '1.0'
                    RepositoryId = [string]$repositoryId; FriendlyName = 'test'
                    CreatedAtUtc = [DateTime]::UtcNow.ToString('o')
                    PublicationMode = 'AtomicRename'
                } | ConvertTo-Json))
        $capturePlan = New-RecoveryOfflineCapturePlan `
            -CaptureType WindowsVolumeCapture `
            -SourceRoot $source `
            -SourcePartitionStableId 'source-partition-id' `
            -SourceSizeBytes 4096 `
            -RepositoryId $repositoryId `
            -RepositoryPath $repository `
            -ProviderId test.inspect `
            -FriendlyName 'Evidence test'
        $verificationPlan = New-RecoveryCaptureVerificationPlan $capturePlan
        $staging = [string]$capturePlan.Parameters.Output.StagingPath
        [void][IO.Directory]::CreateDirectory((Join-Path $staging 'images'))
        $imagePath = [string]$capturePlan.Parameters.Output.ImagePath
        [IO.File]::WriteAllText($imagePath, 'mock-wim')
        $imageSize = [UInt64](Get-Item $imagePath).Length
        [IO.File]::WriteAllText((Join-Path $staging '.capture-operation.json'), (@{
                    OperationId = [string]$capturePlan.OperationId
                    PlanFingerprint = Get-RecoveryOperationPlanFingerprint $capturePlan
                } | ConvertTo-Json))
        [IO.File]::WriteAllText((Join-Path $staging 'manifest.json'), ([ordered]@{
                    SchemaId = 'winpe-recovery.image-set-manifest'; SchemaVersion = '1.0'
                    ImageSetId = [string]$capturePlan.Parameters.ImageSetId
                    CreatedAtUtc = [DateTime]::UtcNow.ToString('o')
                    CaptureType = 'WindowsVolumeCapture'; VerificationStatus = 'NotRun'
                    ParentImageSetId = $null
                    Images = @([ordered]@{ Path = 'images/windows.wim'; Format = 'WIM'; ImageIndex = 1; SizeBytes = $imageSize })
                    Provenance = [ordered]@{ OperationId = [string]$capturePlan.OperationId; PlatformVersion = '0.1.0'; GitCommit = $null; ProviderId = 'test.inspect' }
                    GeneralizationDeclaration = $null
                } | ConvertTo-Json -Depth 10))
        [IO.File]::WriteAllText((Join-Path $staging 'metadata.json'), ([ordered]@{
                    SchemaId = 'winpe-recovery.image-set-metadata'; SchemaVersion = '1.0'
                    ImageSetId = [string]$capturePlan.Parameters.ImageSetId
                    FriendlyName = 'Evidence test'; Version = $null
                    Description = $null; Tags = @(); UpdatedAtUtc = [DateTime]::UtcNow.ToString('o')
                } | ConvertTo-Json -Depth 10))
        [IO.File]::WriteAllText((Join-Path $staging 'layout.json'), ([ordered]@{
                    SchemaId = 'winpe-recovery.image-set-layout'; SchemaVersion = '1.0'
                    ImageSetId = [string]$capturePlan.Parameters.ImageSetId
                    LayoutKind = 'WindowsVolume'; BootMode = $null; PartitionStyle = $null
                    DiskSizeBytes = $null; LogicalSectorSize = $null; PhysicalSectorSize = $null
                    Partitions = @([ordered]@{
                            Order = 1; Role = 'Windows'; Type = $null; OffsetBytes = $null
                            SizeBytes = [UInt64]4096; Filesystem = 'NTFS'; GptAttributes = $null
                            HistoricalGuid = 'source-partition-id'; HistoricalDriveLetter = $null
                        })
                } | ConvertTo-Json -Depth 10))
        $provider = New-RecoveryProviderDescriptor `
            -ProviderId test.inspect -Name Test -Version 1 `
            -Capabilities @((New-RecoveryCapability -Name InspectWim -Formats WIM)) `
            -Constraints @{ Available = $true } `
            -Handlers @{ InspectWim = {
                    param($ImagePath)
                    [pscustomobject]@{ Images = @([pscustomobject]@{
                                ImageIndex = 1; ImageName = 'Mock Windows'
                            }) }
                } }
        $verificationResult = Test-RecoveryCapturedImageSet `
            -Plan $verificationPlan `
            -Providers @($provider)
    }

    It 'creates a confirmed two-stage persistence plan without changing staging' {
        $plan = New-RecoveryCaptureEvidencePersistencePlan `
            -VerificationPlan $verificationPlan `
            -VerificationResult $verificationResult

        $plan.OperationType | Should -Be 'RecordCaptureVerification'
        $plan.IsMutating | Should -BeTrue
        $plan.ProviderId | Should -Be 'builtin.capture-evidence'
        $plan.PlannedMutations.Action | Should -Be @(
            'WriteVerificationChecksums'
            'RecordVerificationPassed'
        )
        $plan.Parameters.RequiredConfirmation | Should -Match '^RECORD VERIFICATION '
        Test-Path (Join-Path $staging 'checksums.json') | Should -BeFalse
        (Get-Content (Join-Path $staging 'manifest.json') -Raw |
            ConvertFrom-Json).VerificationStatus | Should -Be 'NotRun'
    }

    It 'persists exact evidence and returns a separate publication plan' {
        $plan = New-RecoveryCaptureEvidencePersistencePlan `
            -VerificationPlan $verificationPlan `
            -VerificationResult $verificationResult
        $challenge = New-RecoveryOperationConfirmationChallenge $plan

        $result = Invoke-RecoveryCaptureEvidencePersistence `
            -Plan $plan `
            -Challenge $challenge `
            -ConfirmedPlanId $plan.OperationId `
            -ConfirmationText $challenge.RequiredPhrase `
            -Providers @($provider) `
            -Confirm:$false

        $result.Status | Should -Be 'SucceededWithWarnings'
        $result.Data.Journal.State | Should -Be 'Completed'
        $result.Data.PublicationPlan.OperationType | Should -Be 'PublishImageSet'
        (Get-Content (Join-Path $staging 'manifest.json') -Raw |
            ConvertFrom-Json).VerificationStatus | Should -Be 'Passed'
        $savedManifest=Get-Content (Join-Path $staging 'manifest.json') -Raw | ConvertFrom-Json
        [DateTimeOffset]$verifiedDate=[DateTimeOffset]::MinValue
        [DateTimeOffset]::TryParse([string]$savedManifest.VerifiedAtUtc,[ref]$verifiedDate) | Should -BeTrue
        $checksums = Get-Content (Join-Path $staging 'checksums.json') -Raw |
            ConvertFrom-Json
        $checksums.Files[0].Sha256 | Should -Be $verificationResult.Data.Image.Sha256
        Test-Path $result.Data.PublicationPlan.Parameters.DestinationPath |
            Should -BeFalse
    }

    It 'rejects a saved verification date that disagrees with the report' {
        $verificationResult.Data.ProposedEvidence.Manifest.VerifiedAtUtc='1999-01-01T00:00:00Z'
        { New-RecoveryCaptureEvidencePersistencePlan -VerificationPlan $verificationPlan -VerificationResult $verificationResult } | Should -Throw '*verification date*'
    }

    It 'rejects stale verified image content before writing evidence' {
        $plan = New-RecoveryCaptureEvidencePersistencePlan `
            -VerificationPlan $verificationPlan `
            -VerificationResult $verificationResult
        $challenge = New-RecoveryOperationConfirmationChallenge $plan
        [IO.File]::WriteAllText($imagePath, 'tampered')

        {
            Invoke-RecoveryCaptureEvidencePersistence `
                -Plan $plan `
                -Challenge $challenge `
                -ConfirmedPlanId $plan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase `
                -Providers @($provider) `
                -Confirm:$false
        } | Should -Throw '*did not match*'
        Test-Path (Join-Path $staging 'checksums.json') | Should -BeFalse
    }

    It 'requires exact confirmation before writing evidence' {
        $plan = New-RecoveryCaptureEvidencePersistencePlan `
            -VerificationPlan $verificationPlan `
            -VerificationResult $verificationResult
        $challenge = New-RecoveryOperationConfirmationChallenge $plan

        {
            Invoke-RecoveryCaptureEvidencePersistence `
                -Plan $plan `
                -Challenge $challenge `
                -ConfirmedPlanId $plan.OperationId `
                -ConfirmationText 'wrong' `
                -Providers @($provider) `
                -Confirm:$false
        } | Should -Throw '*Confirmation phrase*'
        Test-Path (Join-Path $staging 'checksums.json') | Should -BeFalse
    }
}
