#Requires -Version 5.1

Describe 'Recovery capture command workflow' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Core/Operations/Recovery.Core.psd1') -Force
        Import-Module (Join-Path $root 'src/Commands/Recovery.Commands.psd1') -Force
        Import-Module (Join-Path $root 'src/Repositories/Recovery.Repositories.psd1') -Force
    }

    It 'completes the bounded capture through publication sequence in isolated staging' {
        $source = Join-Path $TestDrive 'source'
        $repository = Join-Path $TestDrive 'repository\RecoveryImages'
        [void][IO.Directory]::CreateDirectory((Join-Path $source 'Windows\System32\Config'))
        [IO.File]::WriteAllText((Join-Path $source 'Windows\System32\Config\SYSTEM'), 'hive')
        [void][IO.Directory]::CreateDirectory($repository)
        $repositoryId = [Guid]::NewGuid()
        [IO.File]::WriteAllText((Join-Path $repository 'repository.json'), (@{
                    SchemaId = 'winpe-recovery.repository'; SchemaVersion = '1.0'
                    RepositoryId = [string]$repositoryId; FriendlyName = 'workflow'
                    CreatedAtUtc = [DateTime]::UtcNow.ToString('o')
                    PublicationMode = 'AtomicRename'
                } | ConvertTo-Json))
        $provider = New-RecoveryProviderDescriptor `
            -ProviderId test.capture `
            -Name Test `
            -Version 1 `
            -Capabilities @(
                (New-RecoveryCapability -Name InspectWim -Formats WIM)
                (New-RecoveryCapability `
                    -Name CaptureOfflineWindows `
                    -IsMutating $true `
                    -Formats WIM)
            ) `
            -Constraints @{ Available = $true } `
            -Handlers @{
                CaptureOfflineWindows = {
                    param($SourceRoot, $ImagePath, $ImageName, $Compression)
                    [IO.File]::WriteAllText($ImagePath, 'isolated mock WIM')
                    [pscustomobject]@{
                        ImagePath = $ImagePath
                        Format = 'WIM'
                        SizeBytes = [UInt64](Get-Item $ImagePath).Length
                        ImageIndex = 1
                    }
                }
                InspectWim = {
                    param($ImagePath)
                    [pscustomobject]@{
                        Images = @([pscustomobject]@{
                                ImageIndex = 1
                                ImageName = 'Isolated mock Windows'
                            })
                    }
                }
            }
        $context = [pscustomobject][ordered]@{
            ContextVersion = '1.0'
            SessionId = [Guid]::NewGuid()
            Environment = [pscustomobject]@{ IsWinPE = $true }
            Storage = [pscustomobject]@{}
            Networking = [pscustomobject]@{}
            Providers = @($provider)
            RuntimeIdentity = [pscustomobject]@{
                SchemaId = 'winpe-recovery.runtime-build'
                PlatformVersion = '0.1.0'
                GitCommit = $null
            }
            Diagnostics = $null
            Modules = [pscustomobject]@{}
        }
        $storage = [pscustomobject]@{
            Disks = @(
                [pscustomobject]@{ StableId = 'source-disk'; DiskNumber = 7; BusType = 'NVMe'; HealthStatus = 'Healthy'; OperationalStatus = @('Online'); IsBoot = $false; IsSystem = $false; IsReadOnly = $false }
                [pscustomobject]@{ StableId = 'destination-disk'; DiskNumber = 9; BusType = 'USB'; HealthStatus = 'Healthy'; OperationalStatus = @('Online'); IsBoot = $false; IsSystem = $false; IsReadOnly = $false }
            )
            Partitions = @(
                [pscustomobject]@{ StableId = 'source-partition-id'; DiskNumber = 7; SizeBytes = [UInt64]4096; AccessPaths = @($source); IsBoot = $false; IsSystem = $false; IsReadOnly = $false; FileSystem = 'NTFS' }
                [pscustomobject]@{ StableId = 'destination-partition-id'; DiskNumber = 9; SizeBytes = [UInt64]8192; SizeRemainingBytes = [UInt64]8192; AccessPaths = @((Split-Path $repository)); IsBoot = $false; IsSystem = $false; IsReadOnly = $false; FileSystem = 'NTFS'; VolumeHealthStatus = 'Healthy'; VolumeOperationalStatus = @('OK') }
            )
        }
        Mock -ModuleName Recovery.CaptureExecution Get-RecoveryStorageInventory { $storage }
        Mock -ModuleName Recovery.CapturePlanning Get-RecoveryStorageInventory { $storage }

        $captureSimulation = Invoke-RecoveryCommand `
            -Name capture.simulate `
            -Context $context `
            -Parameters @{
                CaptureType = 'WindowsVolumeCapture'
                SourceRoot = $source
                SourcePartitionStableId = 'source-partition-id'
                SourceDiskStableId = 'source-disk'
                DestinationDiskStableId = 'destination-disk'
                DestinationPartitionStableId = 'destination-partition-id'
                SourceSizeBytes = [UInt64]4096
                RepositoryId = $repositoryId
                RepositoryPath = $repository
                ProviderId = 'test.capture'
                FriendlyName = 'Workflow capture'
            }
        $captureChallenge = (Invoke-RecoveryCommand `
            -Name operation.confirmation `
            -Context $context `
            -Parameters @{ Plan = $captureSimulation.Data }).Data
        $capture = Invoke-RecoveryCommand `
            -Name capture.execute `
            -Context $context `
            -Parameters @{
                Plan = $captureSimulation.Data
                Challenge = $captureChallenge
                ConfirmedPlanId = $captureSimulation.Data.OperationId
                ConfirmationText = $captureChallenge.RequiredPhrase
            }
        $capture.Status | Should -Be 'SucceededWithWarnings'

        $verification = Invoke-RecoveryCommand `
            -Name capture.verify `
            -Context $context `
            -Parameters @{ VerificationPlan = $capture.Data.VerificationPlan }
        $verification.Data.Passed | Should -BeTrue

        $evidenceSimulation = Invoke-RecoveryCommand `
            -Name capture.evidence.simulate `
            -Context $context `
            -Parameters @{
                VerificationPlan = $capture.Data.VerificationPlan
                VerificationResult = $verification
            }
        $evidenceChallenge = (Invoke-RecoveryCommand `
            -Name operation.confirmation `
            -Context $context `
            -Parameters @{ Plan = $evidenceSimulation.Data }).Data
        $evidence = Invoke-RecoveryCommand `
            -Name capture.evidence.execute `
            -Context $context `
            -Parameters @{
                Plan = $evidenceSimulation.Data
                Challenge = $evidenceChallenge
                ConfirmedPlanId = $evidenceSimulation.Data.OperationId
                ConfirmationText = $evidenceChallenge.RequiredPhrase
            }
        $evidence.Status | Should -Be 'SucceededWithWarnings'

        $publicationSimulation = Invoke-RecoveryCommand `
            -Name capture.publish.simulate `
            -Context $context `
            -Parameters @{
                RepositoryPath = $repository
                StagingOperationId = $captureSimulation.Data.OperationId
            }
        $publicationChallenge = (Invoke-RecoveryCommand `
            -Name operation.confirmation `
            -Context $context `
            -Parameters @{ Plan = $publicationSimulation.Data }).Data
        $publication = Invoke-RecoveryCommand `
            -Name capture.publish.execute `
            -Context $context `
            -Parameters @{
                Plan = $publicationSimulation.Data
                Challenge = $publicationChallenge
                ConfirmedPlanId = $publicationSimulation.Data.OperationId
                ConfirmationText = $publicationChallenge.RequiredPhrase
            }

        $publication.Status | Should -Be 'Succeeded'
        Test-Path $publication.Data.PublishedPath -PathType Container |
            Should -BeTrue
        $catalog = Get-RecoveryImageCatalog -RepositoryPath $repository
        $catalog.Entries.Count | Should -Be 1
        $catalog.Entries[0].State | Should -Be 'Available'
    }
}
