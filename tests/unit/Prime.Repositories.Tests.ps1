#Requires -Version 5.1

Describe 'Prime.Repositories' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path `
            $root `
            'src/Repositories/Prime.Repositories.psd1'
        $lifecycleModulePath = Join-Path `
            $root `
            'src/Repositories/Prime.RepositoryLifecycle.psd1'
        $lifecycleSourcePath = Join-Path `
            $root `
            'src/Repositories/Prime.RepositoryLifecycle.psm1'

        function Write-TestJson {
            param (
                [Parameter(Mandatory)]
                [string]$Path,

                [Parameter(Mandatory)]
                [object]$Value
            )

            [System.IO.File]::WriteAllText(
                $Path,
                ($Value | ConvertTo-Json -Depth 12)
            )
        }

        function Get-TestSha256 {
            param (
                [Parameter(Mandatory)]
                [string]$Path
            )

            $stream = $null
            $algorithm = $null
            try {
                $stream = [System.IO.File]::OpenRead($Path)
                $algorithm = [Security.Cryptography.SHA256]::Create()
                return ([BitConverter]::ToString(
                        $algorithm.ComputeHash($stream)
                    )).Replace('-', '').ToLowerInvariant()
            }
            finally {
                if ($algorithm) { $algorithm.Dispose() }
                if ($stream) { $stream.Dispose() }
            }
        }

        function New-TestRepository {
            param (
                [Parameter(Mandatory)]
                [string]$Root,

                [ValidateSet('AtomicRename', 'CommitMarker')]
                [string]$PublicationMode = 'AtomicRename'
            )

            $repositoryPath = Join-Path $Root 'EvacImages'
            [void] (New-Item -Path $repositoryPath -ItemType Directory -Force)
            $repositoryId = [Guid]::NewGuid().ToString()
            Write-TestJson `
                -Path (Join-Path $repositoryPath 'repository.json') `
                -Value ([ordered]@{
                    SchemaId = 'evac.repository'
                    SchemaVersion = '1.0'
                    RepositoryId = $repositoryId
                    CreatedAtUtc = [DateTime]::UtcNow.ToString('o')
                    FriendlyName = 'Test repository'
                    PublicationMode = $PublicationMode
                })

            return [pscustomobject]@{
                Path = $repositoryPath
                Id = $repositoryId
                PublicationMode = $PublicationMode
            }
        }

        function New-TestImageSet {
            param (
                [Parameter(Mandatory)]
                [string]$RepositoryPath,

                [string]$ImageSetId = [Guid]::NewGuid().ToString(),

                [string]$DirectoryName,

                [Guid]$OperationId = [Guid]::NewGuid(),

                [ValidateSet('NotRun', 'Passed', 'Failed')]
                [string]$VerificationStatus = 'Passed',

                [switch]$Committed
            )

            if ([string]::IsNullOrWhiteSpace($DirectoryName)) {
                $DirectoryName = $ImageSetId
            }
            $imageSetPath = Join-Path $RepositoryPath $DirectoryName
            $imagesPath = Join-Path $imageSetPath 'images'
            [void] (New-Item -Path $imagesPath -ItemType Directory -Force)
            $imagePath = Join-Path $imagesPath 'windows.wim'
            [System.IO.File]::WriteAllText($imagePath, 'image')

            Write-TestJson `
                -Path (Join-Path $imageSetPath 'manifest.json') `
                -Value ([ordered]@{
                    SchemaId = 'evac.image-set-manifest'
                    SchemaVersion = '1.0'
                    ImageSetId = $ImageSetId
                    CreatedAtUtc = [DateTime]::UtcNow.ToString('o')
                    CaptureType = 'PrimeSnapshot'
                    VerificationStatus = $VerificationStatus
                    Images = @([ordered]@{
                            Path = 'images/windows.wim'
                            Format = 'WIM'
                            ImageIndex = 1
                            SizeBytes = 5
                        })
                    Provenance = [ordered]@{
                        OperationId = $OperationId.ToString()
                        PlatformVersion = '0.1.0'
                        GitCommit = $null
                        ProviderId = 'microsoft.dism'
                    }
                })
            Write-TestJson `
                -Path (Join-Path $imageSetPath 'metadata.json') `
                -Value ([ordered]@{
                    SchemaId = 'evac.image-set-metadata'
                    SchemaVersion = '1.0'
                    ImageSetId = $ImageSetId
                    FriendlyName = 'Windows snapshot'
                    Version = 'test'
                    Description = $null
                    Tags = @('test')
                    UpdatedAtUtc = [DateTime]::UtcNow.ToString('o')
                })
            Write-TestJson `
                -Path (Join-Path $imageSetPath 'checksums.json') `
                -Value ([ordered]@{
                    SchemaId = 'evac.image-set-checksums'
                    SchemaVersion = '1.0'
                    ImageSetId = $ImageSetId
                    Algorithm = 'SHA-256'
                    Files = @([ordered]@{
                            Path = 'images/windows.wim'
                            SizeBytes = 5
                            Sha256 = Get-TestSha256 -Path $imagePath
                        })
                })
            Write-TestJson `
                -Path (Join-Path $imageSetPath 'layout.json') `
                -Value ([ordered]@{
                    SchemaId = 'evac.image-set-layout'
                    SchemaVersion = '1.0'
                    ImageSetId = $ImageSetId
                    LayoutKind = 'SemanticDisk'
                    BootMode = 'UEFI'
                    PartitionStyle = 'GPT'
                    DiskSizeBytes = 100000
                    LogicalSectorSize = 512
                    PhysicalSectorSize = 4096
                    Partitions = @()
                })

            if ($Committed) {
                [System.IO.File]::WriteAllText(
                    (Join-Path $imageSetPath 'COMMITTED'),
                    ''
                )
            }

            return [pscustomobject]@{
                Id = $ImageSetId
                Path = $imageSetPath
                OperationId = $OperationId
            }
        }
    }

    BeforeEach {
        Remove-Module Prime.RepositoryLifecycle -ErrorAction SilentlyContinue
        Remove-Module Prime.Repositories -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
    }

    AfterEach {
        Remove-Module Prime.RepositoryLifecycle -ErrorAction SilentlyContinue
        Remove-Module Prime.Repositories -ErrorAction SilentlyContinue
    }

    It 'finds only the known marker beneath each explicit root' {
        $volumeRoot = Join-Path $TestDrive 'volume'
        $repository = New-TestRepository -Root $volumeRoot
        $nestedRoot = Join-Path $volumeRoot 'unrelated/nested/EvacImages'
        [void] (New-Item -Path $nestedRoot -ItemType Directory -Force)
        [System.IO.File]::WriteAllText(
            (Join-Path $nestedRoot 'repository.json'),
            '{}'
        )

        $found = @(Find-PrimeImageRepository -SearchRoot @(
                $volumeRoot,
                $repository.Path
            ))

        $found.Count | Should -Be 1
        $found[0].RepositoryPath | Should -Be $repository.Path
        $found[0].RepositoryId | Should -Be $repository.Id
        $found[0].State | Should -Be 'Available'
    }

    It 'discovers a pre-EVAC RecoveryImages repository with a winpe-recovery schema in place' {
        $volumeRoot = Join-Path $TestDrive 'legacy-volume'
        $repository = New-TestRepository -Root $volumeRoot
        $legacyPath = Join-Path $volumeRoot 'RecoveryImages'
        Rename-Item -LiteralPath $repository.Path -NewName 'RecoveryImages'
        $markerPath = Join-Path $legacyPath 'repository.json'
        $marker = Get-Content -LiteralPath $markerPath -Raw | ConvertFrom-Json
        $marker.SchemaId = 'winpe-recovery.repository'
        Write-TestJson -Path $markerPath -Value $marker

        $found = @(Find-PrimeImageRepository -SearchRoot $volumeRoot)

        $found.Count | Should -Be 1
        $found[0].State | Should -Be 'Available'
        $found[0].RepositoryPath | Should -Be $legacyPath
        (Test-Path -LiteralPath (Join-Path $volumeRoot 'EvacImages')) | Should -BeFalse
    }

    It 'reports an unsupported repository schema without selecting it' {
        $volumeRoot = Join-Path $TestDrive 'unsupported-repository'
        $repository = New-TestRepository -Root $volumeRoot
        $marker = Get-Content `
            -LiteralPath (Join-Path $repository.Path 'repository.json') `
            -Raw | ConvertFrom-Json
        $marker.SchemaVersion = '2.0'
        Write-TestJson `
            -Path (Join-Path $repository.Path 'repository.json') `
            -Value $marker

        $found = Find-PrimeImageRepository -SearchRoot $volumeRoot

        $found.State | Should -Be 'UnsupportedFormat'
        $found.Reason | Should -Match 'schema'
    }

    It 'builds a disposable available catalog without hashing image content' {
        $volumeRoot = Join-Path $TestDrive 'available'
        $repository = New-TestRepository -Root $volumeRoot
        $imageSet = New-TestImageSet -RepositoryPath $repository.Path

        $catalog = Get-PrimeImageCatalog `
            -RepositoryPath $repository.Path

        $catalog.SchemaId | Should -Be 'evac.image-catalog'
        $catalog.IsDisposable | Should -BeTrue
        $catalog.RepositoryId | Should -Be $repository.Id
        $catalog.Entries.Count | Should -Be 1
        $catalog.Entries[0].ImageSetId | Should -Be $imageSet.Id
        $catalog.Entries[0].State | Should -Be 'Available'
        $catalog.Entries[0].FriendlyName | Should -Be 'Windows snapshot'

        $serialized = $catalog | ConvertTo-Json -Depth 8 | ConvertFrom-Json
        $serialized.SchemaVersion | Should -Be '1.0'
        $serialized.Entries[0].ImageSetId | Should -Be $imageSet.Id
    }

    It 'reads one available Image Set layout through the bounded catalog' {
        $volumeRoot = Join-Path $TestDrive 'layout'
        $repository = New-TestRepository -Root $volumeRoot
        $imageSet = New-TestImageSet -RepositoryPath $repository.Path

        $layout = Get-PrimeImageSetLayout `
            -RepositoryPath $repository.Path `
            -ImageSetId ([Guid]$imageSet.Id)

        $layout.SchemaId | Should -Be 'evac.image-set-layout'
        $layout.ImageSetId | Should -Be $imageSet.Id
        $layout.LayoutKind | Should -Be 'SemanticDisk'
    }

    It 'refuses to expose layout from an unavailable Image Set' {
        $volumeRoot = Join-Path $TestDrive 'unavailable-layout'
        $repository = New-TestRepository -Root $volumeRoot
        $imageSet = New-TestImageSet `
            -RepositoryPath $repository.Path `
            -VerificationStatus Failed

        { Get-PrimeImageSetLayout `
                -RepositoryPath $repository.Path `
                -ImageSetId ([Guid]$imageSet.Id) } |
            Should -Throw '*absent or unavailable*'
    }

    It 'does not expose uncommitted sets in a commit-marker repository' {
        $volumeRoot = Join-Path $TestDrive 'commit-marker'
        $repository = New-TestRepository `
            -Root $volumeRoot `
            -PublicationMode CommitMarker
        $incomplete = New-TestImageSet -RepositoryPath $repository.Path
        $committed = New-TestImageSet `
            -RepositoryPath $repository.Path `
            -Committed

        $catalog = Get-PrimeImageCatalog `
            -RepositoryPath $repository.Path

        @($catalog.Entries | Where-Object ImageSetId -eq $incomplete.Id).Count |
            Should -Be 0
        ($catalog.Entries | Where-Object ImageSetId -eq $committed.Id).State |
            Should -Be 'Available'
    }

    It 'preserves staging and trash outside the discoverable catalog' {
        $volumeRoot = Join-Path $TestDrive 'reserved'
        $repository = New-TestRepository -Root $volumeRoot
        [void] (New-Item `
                -Path (Join-Path $repository.Path '.staging/operation') `
                -ItemType Directory `
                -Force)
        [void] (New-Item `
                -Path (Join-Path $repository.Path '.trash/deleted') `
                -ItemType Directory `
                -Force)

        $catalog = Get-PrimeImageCatalog `
            -RepositoryPath $repository.Path

        $catalog.Entries.Count | Should -Be 0
        Test-Path -LiteralPath (Join-Path $repository.Path '.staging/operation') |
            Should -BeTrue
        Test-Path -LiteralPath (Join-Path $repository.Path '.trash/deleted') |
            Should -BeTrue
    }

    It 'classifies incomplete corrupt unsupported unverified and quarantined sets' {
        $volumeRoot = Join-Path $TestDrive 'states'
        $repository = New-TestRepository -Root $volumeRoot

        $incompleteId = [Guid]::NewGuid().ToString()
        [void] (New-Item `
                -Path (Join-Path $repository.Path $incompleteId) `
                -ItemType Directory)

        $corrupt = New-TestImageSet -RepositoryPath $repository.Path
        [System.IO.File]::WriteAllText(
            (Join-Path $corrupt.Path 'manifest.json'),
            '{bad json'
        )

        $unsupported = New-TestImageSet -RepositoryPath $repository.Path
        $manifestPath = Join-Path $unsupported.Path 'manifest.json'
        $manifest = Get-Content -LiteralPath $manifestPath -Raw |
            ConvertFrom-Json
        $manifest.SchemaVersion = '2.0'
        Write-TestJson -Path $manifestPath -Value $manifest

        $unverified = New-TestImageSet `
            -RepositoryPath $repository.Path `
            -VerificationStatus NotRun

        $quarantined = New-TestImageSet -RepositoryPath $repository.Path
        [System.IO.File]::WriteAllText(
            (Join-Path $quarantined.Path 'QUARANTINED'),
            ''
        )

        $catalog = Get-PrimeImageCatalog `
            -RepositoryPath $repository.Path
        $states = @{}
        foreach ($entry in $catalog.Entries) {
            $states[$entry.ImageSetId] = $entry.State
        }

        $states[$incompleteId] | Should -Be 'Incomplete'
        $states[$corrupt.Id] | Should -Be 'Corrupt'
        $states[$unsupported.Id] | Should -Be 'UnsupportedFormat'
        $states[$unverified.Id] | Should -Be 'Unverified'
        $states[$quarantined.Id] | Should -Be 'Quarantined'
    }

    It 'rejects image paths that escape the Image Set directory' {
        $volumeRoot = Join-Path $TestDrive 'unsafe-path'
        $repository = New-TestRepository -Root $volumeRoot
        $imageSet = New-TestImageSet -RepositoryPath $repository.Path
        $manifestPath = Join-Path $imageSet.Path 'manifest.json'
        $manifest = Get-Content -LiteralPath $manifestPath -Raw |
            ConvertFrom-Json
        $manifest.Images[0].Path = '../outside.wim'
        Write-TestJson -Path $manifestPath -Value $manifest

        $catalog = Get-PrimeImageCatalog `
            -RepositoryPath $repository.Path

        $catalog.Entries[0].State | Should -Be 'Corrupt'
        $catalog.Entries[0].Reason | Should -Match 'traverses'
    }

    It 'treats failed verification and recorded size drift as unusable' {
        $volumeRoot = Join-Path $TestDrive 'integrity-state'
        $repository = New-TestRepository -Root $volumeRoot
        $failed = New-TestImageSet `
            -RepositoryPath $repository.Path `
            -VerificationStatus Failed
        $sizeDrift = New-TestImageSet -RepositoryPath $repository.Path
        [System.IO.File]::AppendAllText(
            (Join-Path $sizeDrift.Path 'images/windows.wim'),
            'changed'
        )

        $catalog = Get-PrimeImageCatalog `
            -RepositoryPath $repository.Path

        ($catalog.Entries | Where-Object ImageSetId -eq $failed.Id).State |
            Should -Be 'Corrupt'
        ($catalog.Entries | Where-Object ImageSetId -eq $sizeDrift.Id).State |
            Should -Be 'Unverified'
    }

    It 'contains no recursive discovery hashing or mutation commands' {
        $tokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile(
            $modulePath,
            [ref]$tokens,
            [ref]$parseErrors
        )
        $commands = $ast.FindAll(
            {
                param($node)
                $node -is [System.Management.Automation.Language.CommandAst]
            },
            $true
        ) | ForEach-Object { $_.GetCommandName() }

        $parseErrors.Count | Should -Be 0
        foreach ($command in @(
                'Clear-Disk', 'Copy-Item', 'Format-Volume', 'Get-FileHash',
                'Move-Item', 'New-Item', 'Remove-Item', 'Set-Content'
            )) {
            $commands | Should -Not -Contain $command
        }

        $source = Get-Content -LiteralPath $modulePath -Raw
        $source | Should -Not -Match '-Recurse'
    }

    It 'plans publication from the exact operation staging directory' {
        $volumeRoot = Join-Path $TestDrive 'publication-plan'
        $repository = New-TestRepository -Root $volumeRoot
        $operationId = [Guid]::NewGuid()
        $stagingRoot = Join-Path $repository.Path '.staging'
        [void] (New-Item -Path $stagingRoot -ItemType Directory -Force)
        $staged = New-TestImageSet `
            -RepositoryPath $stagingRoot `
            -DirectoryName $operationId.ToString() `
            -OperationId $operationId
        Import-Module $lifecycleModulePath -Force

        $plan = New-PrimeImageSetPublicationPlan `
            -RepositoryPath $repository.Path `
            -StagingOperationId $operationId

        $plan.OperationType | Should -Be 'PublishImageSet'
        $plan.IsMutating | Should -BeTrue
        $plan.ProviderId | Should -Be 'builtin.repository-filesystem'
        $plan.Parameters.RepositoryId | Should -Be $repository.Id
        $plan.Parameters.ImageSetId | Should -Be $staged.Id
        $plan.Parameters.SourcePath | Should -Be $staged.Path
        $plan.Parameters.FileSnapshot.Count | Should -Be 5
        $plan.PlannedMutations.Action |
            Should -Contain 'AtomicRenameStagedImageSet'
        Test-Path -LiteralPath $plan.Parameters.DestinationPath |
            Should -BeFalse
        { $plan | ConvertTo-Json -Depth 10 -ErrorAction Stop } |
            Should -Not -Throw
    }

    It 'advertises bounded repository mutation capabilities' {
        Import-Module $lifecycleModulePath -Force

        $provider = Get-PrimeRepositoryLifecycleProvider

        $provider.ProviderId | Should -Be 'builtin.repository-filesystem'
        $provider.Capabilities.Name | Should -Contain 'PublishImageSet'
        $provider.Capabilities.Name | Should -Contain 'TrashImageSet'
        $provider.Capabilities.Name | Should -Contain 'RestoreImageSet'
        $provider.Capabilities.IsMutating | Should -Not -Contain $false
        $provider.Constraints.SupportsPermanentDeletion | Should -BeFalse
        $provider.Constraints.PreservesFailedPublication | Should -BeTrue
    }

    It 'publishes by atomic rename only after matching confirmation' {
        $volumeRoot = Join-Path $TestDrive 'atomic-publication'
        $repository = New-TestRepository -Root $volumeRoot
        $operationId = [Guid]::NewGuid()
        $stagingRoot = Join-Path $repository.Path '.staging'
        [void] (New-Item -Path $stagingRoot -ItemType Directory -Force)
        $staged = New-TestImageSet `
            -RepositoryPath $stagingRoot `
            -DirectoryName $operationId.ToString() `
            -OperationId $operationId
        Import-Module $lifecycleModulePath -Force
        $plan = New-PrimeImageSetPublicationPlan `
            -RepositoryPath $repository.Path `
            -StagingOperationId $operationId

        {
            Invoke-PrimeImageSetPublication `
                -Plan $plan `
                -ConfirmedPlanId ([Guid]::NewGuid()) `
                -Confirm:$false
        } | Should -Throw '*must exactly match*'
        Test-Path -LiteralPath $staged.Path | Should -BeTrue

        $result = Invoke-PrimeImageSetPublication `
            -Plan $plan `
            -ConfirmedPlanId $plan.OperationId `
            -Confirm:$false

        $result.Status | Should -Be 'Succeeded'
        $result.Data.StagingPreserved | Should -BeFalse
        Test-Path -LiteralPath $staged.Path | Should -BeFalse
        Test-Path -LiteralPath $plan.Parameters.DestinationPath |
            Should -BeTrue
    }

    It 'uses COMMITTED as the final publication boundary when required' {
        $volumeRoot = Join-Path $TestDrive 'marker-publication'
        $repository = New-TestRepository `
            -Root $volumeRoot `
            -PublicationMode CommitMarker
        $operationId = [Guid]::NewGuid()
        $stagingRoot = Join-Path $repository.Path '.staging'
        [void] (New-Item -Path $stagingRoot -ItemType Directory -Force)
        $staged = New-TestImageSet `
            -RepositoryPath $stagingRoot `
            -DirectoryName $operationId.ToString() `
            -OperationId $operationId
        Import-Module $lifecycleModulePath -Force
        $plan = New-PrimeImageSetPublicationPlan `
            -RepositoryPath $repository.Path `
            -StagingOperationId $operationId

        $result = Invoke-PrimeImageSetPublication `
            -Plan $plan `
            -ConfirmedPlanId $plan.OperationId `
            -Confirm:$false

        $result.Status | Should -Be 'Succeeded'
        $result.Data.StagingPreserved | Should -BeTrue
        Test-Path -LiteralPath $staged.Path | Should -BeTrue
        Test-Path `
            -LiteralPath (Join-Path $plan.Parameters.DestinationPath 'COMMITTED') `
            -PathType Leaf | Should -BeTrue
        (Get-PrimeImageCatalog -RepositoryPath $repository.Path).
            Entries.Count | Should -Be 1
    }

    It 'preserves failed marker-mode publication for technician inspection' {
        $volumeRoot = Join-Path $TestDrive 'marker-failure'
        $repository = New-TestRepository `
            -Root $volumeRoot `
            -PublicationMode CommitMarker
        $operationId = [Guid]::NewGuid()
        $stagingRoot = Join-Path $repository.Path '.staging'
        [void] (New-Item -Path $stagingRoot -ItemType Directory -Force)
        $staged = New-TestImageSet `
            -RepositoryPath $stagingRoot `
            -DirectoryName $operationId.ToString() `
            -OperationId $operationId
        Import-Module $lifecycleModulePath -Force
        $plan = New-PrimeImageSetPublicationPlan `
            -RepositoryPath $repository.Path `
            -StagingOperationId $operationId
        Mock -ModuleName Prime.RepositoryLifecycle `
            -CommandName Copy-PrimeLifecycleSnapshot `
            -MockWith {
                param($SourcePath, $DestinationPath, $Files)
                [void][IO.Directory]::CreateDirectory($DestinationPath)
                [IO.File]::WriteAllText(
                    (Join-Path $DestinationPath 'partial.txt'),
                    'partial'
                )
                throw 'Simulated publication interruption.'
            }

        {
            Invoke-PrimeImageSetPublication `
                -Plan $plan `
                -ConfirmedPlanId $plan.OperationId `
                -Confirm:$false
        } | Should -Throw '*Simulated publication interruption*'

        Test-Path -LiteralPath $staged.Path | Should -BeTrue
        Test-Path -LiteralPath $plan.Parameters.DestinationPath |
            Should -BeTrue
        Test-Path `
            -LiteralPath (Join-Path $plan.Parameters.DestinationPath 'COMMITTED') |
            Should -BeFalse
        (Get-PrimeImageCatalog -RepositoryPath $repository.Path).
            Entries.Count | Should -Be 0
    }

    It 'refuses publication when staged content changes after planning' {
        $volumeRoot = Join-Path $TestDrive 'publication-tamper'
        $repository = New-TestRepository -Root $volumeRoot
        $operationId = [Guid]::NewGuid()
        $stagingRoot = Join-Path $repository.Path '.staging'
        [void] (New-Item -Path $stagingRoot -ItemType Directory -Force)
        $staged = New-TestImageSet `
            -RepositoryPath $stagingRoot `
            -DirectoryName $operationId.ToString() `
            -OperationId $operationId
        Import-Module $lifecycleModulePath -Force
        $plan = New-PrimeImageSetPublicationPlan `
            -RepositoryPath $repository.Path `
            -StagingOperationId $operationId
        [System.IO.File]::AppendAllText(
            (Join-Path $staged.Path 'images/windows.wim'),
            'tampered'
        )

        {
            Invoke-PrimeImageSetPublication `
                -Plan $plan `
                -ConfirmedPlanId $plan.OperationId `
                -Confirm:$false
        } | Should -Throw '*no longer publishable*'
        Test-Path -LiteralPath $plan.Parameters.DestinationPath |
            Should -BeFalse
    }

    It 'moves an exact published Image Set to recoverable repository trash' {
        $volumeRoot = Join-Path $TestDrive 'trash'
        $repository = New-TestRepository -Root $volumeRoot
        $imageSet = New-TestImageSet -RepositoryPath $repository.Path
        Import-Module $lifecycleModulePath -Force

        $plan = New-PrimeImageSetTrashPlan `
            -RepositoryPath $repository.Path `
            -ImageSetId $imageSet.Id
        $whatIf = Invoke-PrimeImageSetTrash -Plan $plan -WhatIf

        $whatIf.Status | Should -Be 'WhatIf'
        Test-Path -LiteralPath $imageSet.Path | Should -BeTrue
        $plan.PlannedMutations.Action | Should -Contain 'MoveImageSetToTrash'

        $result = Invoke-PrimeImageSetTrash `
            -Plan $plan `
            -ConfirmedPlanId $plan.OperationId `
            -Confirm:$false

        $result.Status | Should -Be 'Succeeded'
        $result.Data.Recoverable | Should -BeTrue
        Test-Path -LiteralPath $imageSet.Path | Should -BeFalse
        Test-Path -LiteralPath $result.Data.TrashPath | Should -BeTrue
        (Get-PrimeImageCatalog -RepositoryPath $repository.Path).
            Entries.Count | Should -Be 0
    }

    It 'rejects trash plan path and identity changes before mutation' {
        $volumeRoot = Join-Path $TestDrive 'trash-tamper'
        $repository = New-TestRepository -Root $volumeRoot
        $imageSet = New-TestImageSet -RepositoryPath $repository.Path
        Import-Module $lifecycleModulePath -Force
        $plan = New-PrimeImageSetTrashPlan `
            -RepositoryPath $repository.Path `
            -ImageSetId $imageSet.Id
        $plan.Parameters.TrashRoot = Join-Path $TestDrive 'outside'

        {
            Invoke-PrimeImageSetTrash `
                -Plan $plan `
                -ConfirmedPlanId $plan.OperationId `
                -Confirm:$false
        } | Should -Throw '*Trash root does not match*'
        Test-Path -LiteralPath $imageSet.Path | Should -BeTrue
        Test-Path -LiteralPath $plan.Parameters.TrashRoot | Should -BeFalse

        $plan = New-PrimeImageSetTrashPlan `
            -RepositoryPath $repository.Path `
            -ImageSetId $imageSet.Id
        [System.IO.File]::AppendAllText(
            (Join-Path $imageSet.Path 'manifest.json'),
            ' '
        )
        {
            Invoke-PrimeImageSetTrash `
                -Plan $plan `
                -ConfirmedPlanId $plan.OperationId `
                -Confirm:$false
        } | Should -Throw '*identity changed*'
        Test-Path -LiteralPath $imageSet.Path | Should -BeTrue
    }

    It 'restores an exact trashed Image Set only after matching confirmation' {
        $volumeRoot = Join-Path $TestDrive 'restore'
        $repository = New-TestRepository -Root $volumeRoot
        $imageSet = New-TestImageSet -RepositoryPath $repository.Path
        Import-Module $lifecycleModulePath -Force
        $trashPlan = New-PrimeImageSetTrashPlan `
            -RepositoryPath $repository.Path `
            -ImageSetId $imageSet.Id
        [void](Invoke-PrimeImageSetTrash `
                -Plan $trashPlan `
                -ConfirmedPlanId $trashPlan.OperationId `
                -Confirm:$false)

        $restorePlan = New-PrimeImageSetRestorePlan `
            -RepositoryPath $repository.Path `
            -ImageSetId $imageSet.Id
        $whatIf = Invoke-PrimeImageSetRestore `
            -Plan $restorePlan `
            -WhatIf
        $whatIf.Status | Should -Be 'WhatIf'
        Test-Path -LiteralPath $restorePlan.Parameters.SourcePath |
            Should -BeTrue
        Test-Path -LiteralPath $restorePlan.Parameters.DestinationPath |
            Should -BeFalse

        {
            Invoke-PrimeImageSetRestore `
                -Plan $restorePlan `
                -ConfirmedPlanId ([Guid]::NewGuid()) `
                -Confirm:$false
        } | Should -Throw '*must exactly match*'

        $result = Invoke-PrimeImageSetRestore `
            -Plan $restorePlan `
            -ConfirmedPlanId $restorePlan.OperationId `
            -Confirm:$false
        $result.Status | Should -Be 'Succeeded'
        $result.Data.RestoredPath | Should -Be $imageSet.Path
        Test-Path -LiteralPath $restorePlan.Parameters.SourcePath |
            Should -BeFalse
        Test-Path -LiteralPath $imageSet.Path | Should -BeTrue
        (Get-PrimeImageCatalog -RepositoryPath $repository.Path).
            Entries.Count | Should -Be 1
    }

    It 'refuses restoration when the published identity already exists' {
        $volumeRoot = Join-Path $TestDrive 'restore-collision'
        $repository = New-TestRepository -Root $volumeRoot
        $imageSet = New-TestImageSet -RepositoryPath $repository.Path
        Import-Module $lifecycleModulePath -Force
        $trashPlan = New-PrimeImageSetTrashPlan `
            -RepositoryPath $repository.Path `
            -ImageSetId $imageSet.Id
        [void](Invoke-PrimeImageSetTrash `
                -Plan $trashPlan `
                -ConfirmedPlanId $trashPlan.OperationId `
                -Confirm:$false)
        [void][IO.Directory]::CreateDirectory($imageSet.Path)

        {
            New-PrimeImageSetRestorePlan `
                -RepositoryPath $repository.Path `
                -ImageSetId $imageSet.Id
        } | Should -Throw '*already contains this ImageSetId*'
        Test-Path -LiteralPath $trashPlan.Parameters.DestinationPath |
            Should -BeTrue
    }

    It 'preserves the publication marker when restoring marker-mode content' {
        $volumeRoot = Join-Path $TestDrive 'restore-marker'
        $repository = New-TestRepository `
            -Root $volumeRoot `
            -PublicationMode CommitMarker
        $imageSet = New-TestImageSet `
            -RepositoryPath $repository.Path `
            -Committed
        Import-Module $lifecycleModulePath -Force
        $trashPlan = New-PrimeImageSetTrashPlan `
            -RepositoryPath $repository.Path `
            -ImageSetId $imageSet.Id
        [void](Invoke-PrimeImageSetTrash `
                -Plan $trashPlan `
                -ConfirmedPlanId $trashPlan.OperationId `
                -Confirm:$false)
        $restorePlan = New-PrimeImageSetRestorePlan `
            -RepositoryPath $repository.Path `
            -ImageSetId $imageSet.Id

        $result = Invoke-PrimeImageSetRestore `
            -Plan $restorePlan `
            -ConfirmedPlanId $restorePlan.OperationId `
            -Confirm:$false

        $result.Status | Should -Be 'Succeeded'
        Test-Path `
            -LiteralPath (Join-Path $result.Data.RestoredPath 'COMMITTED') `
            -PathType Leaf | Should -BeTrue
        (Get-PrimeImageCatalog -RepositoryPath $repository.Path).
            Entries.Count | Should -Be 1
    }

    It 'revalidates trashed content and destination immediately before restore' {
        $volumeRoot = Join-Path $TestDrive 'restore-revalidation'
        $repository = New-TestRepository -Root $volumeRoot
        $imageSet = New-TestImageSet -RepositoryPath $repository.Path
        Import-Module $lifecycleModulePath -Force
        $trashPlan = New-PrimeImageSetTrashPlan `
            -RepositoryPath $repository.Path `
            -ImageSetId $imageSet.Id
        [void](Invoke-PrimeImageSetTrash `
                -Plan $trashPlan `
                -ConfirmedPlanId $trashPlan.OperationId `
                -Confirm:$false)
        $restorePlan = New-PrimeImageSetRestorePlan `
            -RepositoryPath $repository.Path `
            -ImageSetId $imageSet.Id
        [System.IO.File]::AppendAllText(
            (Join-Path $restorePlan.Parameters.SourcePath 'images/windows.wim'),
            'changed'
        )

        {
            Invoke-PrimeImageSetRestore `
                -Plan $restorePlan `
                -ConfirmedPlanId $restorePlan.OperationId `
                -Confirm:$false
        } | Should -Throw '*not safely restorable*'
        Test-Path -LiteralPath $restorePlan.Parameters.SourcePath |
            Should -BeTrue
        Test-Path -LiteralPath $restorePlan.Parameters.DestinationPath |
            Should -BeFalse

        $imageSet2 = New-TestImageSet -RepositoryPath $repository.Path
        $trashPlan2 = New-PrimeImageSetTrashPlan `
            -RepositoryPath $repository.Path `
            -ImageSetId $imageSet2.Id
        [void](Invoke-PrimeImageSetTrash `
                -Plan $trashPlan2 `
                -ConfirmedPlanId $trashPlan2.OperationId `
                -Confirm:$false)
        $restorePlan2 = New-PrimeImageSetRestorePlan `
            -RepositoryPath $repository.Path `
            -ImageSetId $imageSet2.Id
        [void][IO.Directory]::CreateDirectory(
            $restorePlan2.Parameters.DestinationPath
        )
        {
            Invoke-PrimeImageSetRestore `
                -Plan $restorePlan2 `
                -ConfirmedPlanId $restorePlan2.OperationId `
                -Confirm:$false
        } | Should -Throw '*appeared after planning*'
        Test-Path -LiteralPath $restorePlan2.Parameters.SourcePath |
            Should -BeTrue
    }

    It 'implements no disk mutation or permanent deletion command' {
        $tokens = $null
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile(
            $lifecycleSourcePath,
            [ref]$tokens,
            [ref]$parseErrors
        )
        $commands = $ast.FindAll(
            {
                param($node)
                $node -is [System.Management.Automation.Language.CommandAst]
            },
            $true
        ) | ForEach-Object { $_.GetCommandName() }

        $parseErrors.Count | Should -Be 0
        foreach ($command in @(
                'Clear-Disk', 'Format-Volume', 'Initialize-Disk',
                'New-Partition', 'Remove-Item', 'Remove-Partition'
            )) {
            $commands | Should -Not -Contain $command
        }
        $source = Get-Content -LiteralPath $lifecycleSourcePath -Raw
        $source | Should -Not -Match '\[IO\.Directory\]::Delete'
        $source | Should -Match 'SupportsShouldProcess\s*=\s*\$true'
        $source | Should -Match "ConfirmImpact\s*=\s*'High'"
    }
}
