#Requires -Version 5.1

Describe 'Recovery.CaptureVerification' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Core/Operations/Recovery.Core.psd1') -Force
        Import-Module (Join-Path $root 'src/Capture/Recovery.CapturePlanning.psd1') -Force
        Import-Module (Join-Path $root 'src/Capture/Recovery.CaptureVerification.psd1') -Force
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
            -FriendlyName 'Verification test'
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
                    FriendlyName = 'Verification test'; Version = $null
                    Description = $null; Tags = @(); UpdatedAtUtc = [DateTime]::UtcNow.ToString('o')
                } | ConvertTo-Json -Depth 10))
        [IO.File]::WriteAllText((Join-Path $staging 'layout.json'), ([ordered]@{
                    SchemaId = 'winpe-recovery.image-set-layout'; SchemaVersion = '1.0'
                    ImageSetId = [string]$capturePlan.Parameters.ImageSetId
                    LayoutKind = 'WindowsVolume'; BootMode = $null; PartitionStyle = $null
                    DiskSizeBytes = $null; LogicalSectorSize = $null; PhysicalSectorSize = $null
                    Partitions = @([ordered]@{
                            Order = 1; Role = 'Windows'; Type = $null
                            OffsetBytes = $null; SizeBytes = [UInt64]4096
                            Filesystem = 'NTFS'; GptAttributes = $null
                            HistoricalGuid = 'source-partition-id'
                            HistoricalDriveLetter = $null
                        })
                } | ConvertTo-Json -Depth 10))
        $provider = New-RecoveryProviderDescriptor `
            -ProviderId test.inspect `
            -Name Test `
            -Version 1 `
            -Capabilities @((New-RecoveryCapability -Name InspectWim -Formats WIM)) `
            -Constraints @{ Available = $true } `
            -Handlers @{ InspectWim = {
                    param($ImagePath)
                    [pscustomobject]@{
                        Images = @([pscustomobject]@{
                                ImageIndex = 1
                                ImageName = 'Mock Windows'
                            })
                    }
                } }
    }

    It 'returns content-bound verification evidence without changing staging' {
        $manifestPath = Join-Path $staging 'manifest.json'
        $manifestBefore = Get-Content -LiteralPath $manifestPath -Raw

        $result = Test-RecoveryCapturedImageSet `
            -Plan $verificationPlan `
            -Providers @($provider)

        $result.Status | Should -Be 'SucceededWithWarnings'
        $result.Data.Passed | Should -BeTrue
        $result.Data.CapturePlanFingerprint | Should -Be `
            (Get-RecoveryOperationPlanFingerprint $capturePlan)
        $result.Data.Image.Sha256 | Should -Match '^[a-f0-9]{64}$'
        $result.Data.ProposedEvidence.Checksums.Files[0].Path |
            Should -Be 'images/windows.wim'
        $result.Data.ProposedEvidence.Manifest.VerifiedAtUtc | Should -Be $result.Data.VerifiedAtUtc
        $result.Data.ProposedEvidence.Manifest.VerificationStatus |
            Should -Be 'Passed'
        Test-Path (Join-Path $staging 'checksums.json') | Should -BeFalse
        (Get-Content -LiteralPath $manifestPath -Raw) | Should -Be $manifestBefore
    }

    It 'fails closed when capture-plan custody does not match' {
        $markerPath = Join-Path $staging '.capture-operation.json'
        $marker = Get-Content -LiteralPath $markerPath -Raw | ConvertFrom-Json
        $marker.PlanFingerprint = '0' * 64
        [IO.File]::WriteAllText($markerPath, ($marker | ConvertTo-Json))

        $result = Test-RecoveryCapturedImageSet `
            -Plan $verificationPlan `
            -Providers @($provider)

        $result.Status | Should -Be 'Failed'
        $result.Data.Passed | Should -BeFalse
        $result.Errors[0].Code | Should -Be 'Capture.VerificationFailed'
        $result.Errors[0].TechnicalDetails | Should -Match 'ownership'
        Test-Path (Join-Path $staging 'checksums.json') | Should -BeFalse
    }

    It 'fails when the fixed provider cannot inspect the WIM' {
        $failedProvider = New-RecoveryProviderDescriptor `
            -ProviderId test.inspect `
            -Name Test `
            -Version 1 `
            -Capabilities @((New-RecoveryCapability -Name InspectWim -Formats WIM)) `
            -Constraints @{ Available = $true } `
            -Handlers @{ InspectWim = { throw 'mock inspection failure' } }

        $result = Test-RecoveryCapturedImageSet `
            -Plan $verificationPlan `
            -Providers @($failedProvider)

        $result.Status | Should -Be 'Failed'
        $result.Errors[0].TechnicalDetails | Should -Match 'mock inspection failure'
    }

    It 'rejects a verification plan whose exact staging path was changed' {
        $verificationPlan.Parameters.StagingPath = Join-Path $repository '.staging\other'

        $result = Test-RecoveryCapturedImageSet `
            -Plan $verificationPlan `
            -Providers @($provider)

        $result.Status | Should -Be 'Failed'
        $result.Errors[0].TechnicalDetails | Should -Match 'staging contract'
    }
}
