#Requires -Version 5.1

Describe 'Recovery.DeploymentPlanning' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path `
            $root `
            'src/Deployment/Recovery.DeploymentPlanning.psd1'

        function Write-DeploymentTestJson {
            param (
                [Parameter(Mandatory)][string]$Path,
                [Parameter(Mandatory)][object]$Value
            )

            [System.IO.File]::WriteAllText(
                $Path,
                ($Value | ConvertTo-Json -Depth 12)
            )
        }

        function Get-DeploymentTestSha256 {
            param ([Parameter(Mandatory)][string]$Path)

            $stream = [System.IO.File]::OpenRead($Path)
            $algorithm = [Security.Cryptography.SHA256]::Create()
            try {
                return ([BitConverter]::ToString(
                        $algorithm.ComputeHash($stream)
                    )).Replace('-', '').ToLowerInvariant()
            }
            finally {
                $algorithm.Dispose()
                $stream.Dispose()
            }
        }
    }

    BeforeEach {
        Remove-Module Recovery.DeploymentPlanning -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
        # This file calls the public fingerprint API directly; do not rely on
        # another test file having imported Core into the test session.
        Import-Module (Join-Path $root 'src/Core/Operations/Recovery.Core.psd1')

        $caseRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString())
        $repositoryPath = Join-Path $caseRoot 'repository/RecoveryImages'
        $imageSetId = [Guid]::NewGuid()
        $repositoryId = [Guid]::NewGuid()
        $imageSetPath = Join-Path $repositoryPath $imageSetId.ToString()
        $imagesPath = Join-Path $imageSetPath 'images'
        [void][System.IO.Directory]::CreateDirectory($imagesPath)
        $imagePath = Join-Path $imagesPath 'windows.wim'
        [System.IO.File]::WriteAllText($imagePath, 'image')
        $imageSha256 = Get-DeploymentTestSha256 -Path $imagePath

        Write-DeploymentTestJson `
            -Path (Join-Path $repositoryPath 'repository.json') `
            -Value ([ordered]@{
                SchemaId = 'winpe-recovery.repository'
                SchemaVersion = '1.0'
                RepositoryId = $repositoryId.ToString()
                CreatedAtUtc = [DateTime]::UtcNow.ToString('o')
                FriendlyName = 'Deployment repository'
                PublicationMode = 'AtomicRename'
            })
        Write-DeploymentTestJson `
            -Path (Join-Path $imageSetPath 'manifest.json') `
            -Value ([ordered]@{
                SchemaId = 'winpe-recovery.image-set-manifest'
                SchemaVersion = '1.0'
                ImageSetId = $imageSetId.ToString()
                CreatedAtUtc = [DateTime]::UtcNow.ToString('o')
                CaptureType = 'GeneralizedDeployment'
                VerificationStatus = 'Passed'
                Images = @([ordered]@{
                    Path = 'images/windows.wim'
                    Format = 'WIM'
                    ImageIndex = 1
                    SizeBytes = 5
                })
                Provenance = [ordered]@{
                    OperationId = [Guid]::NewGuid().ToString()
                    PlatformVersion = '0.1.0'
                    GitCommit = $null
                    ProviderId = 'microsoft.dism'
                }
                GeneralizationDeclaration = [ordered]@{
                    DeclaredByTechnician = $true
                    DeclaredAtUtc = [DateTime]::UtcNow.ToString('o')
                    ConflictingEvidenceOverride = $false
                }
            })
        Write-DeploymentTestJson `
            -Path (Join-Path $imageSetPath 'metadata.json') `
            -Value ([ordered]@{
                SchemaId = 'winpe-recovery.image-set-metadata'
                SchemaVersion = '1.0'
                ImageSetId = $imageSetId.ToString()
                FriendlyName = 'Generalized Windows'
                Version = 'test'
                Description = $null
                Tags = @('deployment')
                UpdatedAtUtc = [DateTime]::UtcNow.ToString('o')
            })
        Write-DeploymentTestJson `
            -Path (Join-Path $imageSetPath 'checksums.json') `
            -Value ([ordered]@{
                SchemaId = 'winpe-recovery.image-set-checksums'
                SchemaVersion = '1.0'
                ImageSetId = $imageSetId.ToString()
                Algorithm = 'SHA-256'
                Files = @([ordered]@{
                    Path = 'images/windows.wim'
                    SizeBytes = 5
                    Sha256 = $imageSha256
                })
            })
        Write-DeploymentTestJson `
            -Path (Join-Path $imageSetPath 'layout.json') `
            -Value ([ordered]@{
                SchemaId = 'winpe-recovery.image-set-layout'
                SchemaVersion = '1.0'
                ImageSetId = $imageSetId.ToString()
                LayoutKind = 'SemanticDisk'
                BootMode = 'UEFI'
                PartitionStyle = 'GPT'
                DiskSizeBytes = 100000
                LogicalSectorSize = 512
                PhysicalSectorSize = 4096
                Partitions = @()
            })

        $windowsRoot = Join-Path $caseRoot 'target-windows'
        $systemRoot = Join-Path $caseRoot 'target-system'
        [void][System.IO.Directory]::CreateDirectory($windowsRoot)
        [void][System.IO.Directory]::CreateDirectory($systemRoot)
        $planParameters = @{
            RepositoryId = $repositoryId
            RepositoryPath = $repositoryPath
            RepositoryDiskStableId = 'repository-disk-id'
            RepositoryPartitionStableId = 'repository-partition-id'
            ImageSetId = $imageSetId
            ImageIndex = 1
            TargetDiskStableId = 'target-disk-id'
            TargetWindowsPartitionStableId = 'target-windows-partition-id'
            TargetWindowsRoot = $windowsRoot
            TargetSystemPartitionStableId = 'target-system-partition-id'
            TargetSystemRoot = $systemRoot
            TargetDiskSizeBytes = 200000
            TargetWindowsPartitionSizeBytes = 150000
            TargetLayoutSnapshot = [pscustomobject]@{
                DiskStableId = 'target-disk-id'
                PartitionStyle = 'GPT'
                BootMode = 'UEFI'
                Partitions = @(
                    [pscustomobject]@{
                        Role = 'System'
                        PartitionStableId = 'target-system-partition-id'
                    }
                    [pscustomobject]@{
                        Role = 'Windows'
                        PartitionStableId = 'target-windows-partition-id'
                    }
                )
            }
            ProviderId = 'microsoft.dism'
        }
    }

    AfterEach {
        Remove-Module Recovery.DeploymentPlanning -ErrorAction SilentlyContinue
    }

    It 'creates an immutable existing-layout UEFI deployment plan' {
        $plan = New-RecoveryOfflineDeploymentPlan @planParameters

        $plan.SchemaId | Should -Be 'winpe-recovery.operation-plan'
        $plan.OperationType | Should -Be 'DeployOfflineWindows'
        $plan.IsMutating | Should -BeTrue
        $plan.ProviderId | Should -Be 'microsoft.dism'
        $plan.Parameters.Source.ImageSetId | Should -Be $imageSetId
        $plan.Parameters.Source.ImageIndex | Should -Be 1
        $plan.Parameters.Source.Sha256 | Should -Be $imageSha256
        $plan.Parameters.Target.DiskStableId | Should -Be 'target-disk-id'
        $plan.Parameters.Target.PartitionStyle | Should -Be 'GPT'
        $plan.Parameters.Target.BootMode | Should -Be 'UEFI'
        $plan.Parameters.RepartitionDisk | Should -BeFalse
        $plan.Parameters.FormatPartitions | Should -BeFalse
        $plan.Parameters.RequiredConfirmation |
            Should -Be 'DEPLOY target-disk-id'
        $plan.PlannedMutations.Action | Should -Be @(
            'ApplyImageToExistingWindowsPartition'
            'CreateOrReplaceUefiBootFiles'
            'WriteDeploymentEvidenceMarker'
        )
        $plan.Parameters.Evidence.RelativePath |
            Should -Be 'RecoveryPlatform/deployment-evidence.json'
    }

    It 'does not alter either selected target while planning' {
        [System.IO.File]::WriteAllText(
            (Join-Path $windowsRoot 'keep.txt'),
            'keep'
        )
        $before = @(Get-ChildItem -LiteralPath $caseRoot -Recurse -File |
            Select-Object -ExpandProperty FullName)

        [void](New-RecoveryOfflineDeploymentPlan @planParameters)

        $after = @(Get-ChildItem -LiteralPath $caseRoot -Recurse -File |
            Select-Object -ExpandProperty FullName)
        $after | Should -Be $before
    }

    It 'rejects disk numbers and drive letters as stable identities' {
        foreach ($unsafe in @('0', 'C:')) {
            $unsafeParameters = $planParameters.Clone()
            $unsafeParameters.TargetDiskStableId = $unsafe
            { New-RecoveryOfflineDeploymentPlan @unsafeParameters } |
                Should -Throw '*must be a stable identity*'
        }
    }

    It 'rejects a repository partition selected as either target' {
        foreach ($targetName in @(
                'TargetWindowsPartitionStableId'
                'TargetSystemPartitionStableId'
            )) {
            $unsafeParameters = $planParameters.Clone()
            $unsafeParameters[$targetName] = 'repository-partition-id'
            { New-RecoveryOfflineDeploymentPlan @unsafeParameters } |
                Should -Throw '*repository partition cannot be a deployment target*'
        }
    }

    It 'requires the target layout to bind the selected GPT UEFI identities' {
        $unsafeParameters = $planParameters.Clone()
        $unsafeParameters.TargetLayoutSnapshot = [pscustomobject]@{
            DiskStableId = 'another-disk-id'
            PartitionStyle = 'GPT'
            BootMode = 'UEFI'
            Partitions = @()
        }
        { New-RecoveryOfflineDeploymentPlan @unsafeParameters } |
            Should -Throw '*explicitly selected stable disk identity*'

        $unsafeParameters.TargetLayoutSnapshot.DiskStableId = 'target-disk-id'
        $unsafeParameters.TargetLayoutSnapshot.PartitionStyle = 'MBR'
        { New-RecoveryOfflineDeploymentPlan @unsafeParameters } |
            Should -Throw '*requires a GPT/UEFI target*'
    }

    It 'requires explicit acknowledgement before replacing Windows' {
        $configRoot = Join-Path $windowsRoot 'Windows/System32/Config'
        [void][System.IO.Directory]::CreateDirectory($configRoot)
        [System.IO.File]::WriteAllText(
            (Join-Path $configRoot 'SYSTEM'),
            'existing Windows'
        )

        { New-RecoveryOfflineDeploymentPlan @planParameters } |
            Should -Throw '*requires explicit acknowledgement*'

        $planParameters.AcknowledgeExistingWindowsReplacement = $true
        $plan = New-RecoveryOfflineDeploymentPlan @planParameters
        $plan.Parameters.Target.ExistingWindowsDetected | Should -BeTrue
        $plan.Warnings | Should -Contain (
            'The selected Windows partition contains an installation that will be replaced.'
        )
    }

    It 'accepts only an available generalized deployment Image Set' {
        $manifestPath = Join-Path $imageSetPath 'manifest.json'
        $manifest = Get-Content -LiteralPath $manifestPath -Raw |
            ConvertFrom-Json
        $manifest.CaptureType = 'RecoverySnapshot'
        Write-DeploymentTestJson -Path $manifestPath -Value $manifest

        { New-RecoveryOfflineDeploymentPlan @planParameters } |
            Should -Throw '*only a GeneralizedDeployment*'
    }

    It 'requires the explicitly selected image index to exist uniquely' {
        $missingIndex = $planParameters.Clone()
        $missingIndex.ImageIndex = 2
        { New-RecoveryOfflineDeploymentPlan @missingIndex } |
            Should -Throw '*index 2 is absent or ambiguous*'
    }

    It 'creates a separate read-only deployment verification plan' {
        $deploymentPlan = New-RecoveryOfflineDeploymentPlan @planParameters
        $verificationPlan = New-RecoveryOfflineDeploymentVerificationPlan `
            -DeploymentPlan $deploymentPlan

        $verificationPlan.OperationType | Should -Be 'VerifyOfflineDeployment'
        $verificationPlan.IsMutating | Should -BeFalse
        $verificationPlan.ProviderId | Should -Be 'microsoft.dism'
        $verificationPlan.PlannedMutations.Count | Should -Be 0
        $verificationPlan.Parameters.Checks | Should -Contain `
            'UefiBootFilesAndBcd'
        $verificationPlan.Parameters.SuccessAssertion |
            Should -Be 'OfflineDeploymentVerification: Passed'
        $verificationPlan.Parameters.DeploymentPlanFingerprint |
            Should -Be (Get-RecoveryOperationPlanFingerprint $deploymentPlan)
        $verificationPlan.Warnings |
            Should -Contain 'Offline verification does not claim that Windows booted.'
    }

    It 'contains no deployment or storage mutation implementation' {
        $tokens = $null
        $parseErrors = $null
        $ast = [Management.Automation.Language.Parser]::ParseFile(
            (Join-Path `
                (Split-Path -Parent $modulePath) `
                'Recovery.DeploymentPlanning.psm1'),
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
                'Apply-WindowsImage'
                'Clear-Disk'
                'Dism.exe'
                'Format-Volume'
                'New-Partition'
                'Remove-Item'
                'Set-Partition'
            )) {
            $commands | Should -Not -Contain $forbidden
        }
    }
}
