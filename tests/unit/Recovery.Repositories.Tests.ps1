#Requires -Version 5.1

Describe 'Recovery.Repositories' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path `
            $root `
            'src/Repositories/Recovery.Repositories.psd1'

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

        function New-TestRepository {
            param (
                [Parameter(Mandatory)]
                [string]$Root,

                [ValidateSet('AtomicRename', 'CommitMarker')]
                [string]$PublicationMode = 'AtomicRename'
            )

            $repositoryPath = Join-Path $Root 'RecoveryImages'
            [void] (New-Item -Path $repositoryPath -ItemType Directory -Force)
            $repositoryId = [Guid]::NewGuid().ToString()
            Write-TestJson `
                -Path (Join-Path $repositoryPath 'repository.json') `
                -Value ([ordered]@{
                    SchemaId = 'winpe-recovery.repository'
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

                [ValidateSet('NotRun', 'Passed', 'Failed')]
                [string]$VerificationStatus = 'Passed',

                [switch]$Committed
            )

            $imageSetPath = Join-Path $RepositoryPath $ImageSetId
            $imagesPath = Join-Path $imageSetPath 'images'
            [void] (New-Item -Path $imagesPath -ItemType Directory -Force)
            $imagePath = Join-Path $imagesPath 'windows.wim'
            [System.IO.File]::WriteAllText($imagePath, 'image')

            Write-TestJson `
                -Path (Join-Path $imageSetPath 'manifest.json') `
                -Value ([ordered]@{
                    SchemaId = 'winpe-recovery.image-set-manifest'
                    SchemaVersion = '1.0'
                    ImageSetId = $ImageSetId
                    CreatedAtUtc = [DateTime]::UtcNow.ToString('o')
                    CaptureType = 'RecoverySnapshot'
                    VerificationStatus = $VerificationStatus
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
                })
            Write-TestJson `
                -Path (Join-Path $imageSetPath 'metadata.json') `
                -Value ([ordered]@{
                    SchemaId = 'winpe-recovery.image-set-metadata'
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
                    SchemaId = 'winpe-recovery.image-set-checksums'
                    SchemaVersion = '1.0'
                    ImageSetId = $ImageSetId
                    Algorithm = 'SHA-256'
                    Files = @([ordered]@{
                            Path = 'images/windows.wim'
                            SizeBytes = 5
                            Sha256 = ('a' * 64)
                        })
                })
            Write-TestJson `
                -Path (Join-Path $imageSetPath 'layout.json') `
                -Value ([ordered]@{
                    SchemaId = 'winpe-recovery.image-set-layout'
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

            return [pscustomobject]@{ Id = $ImageSetId; Path = $imageSetPath }
        }
    }

    BeforeEach {
        Remove-Module Recovery.Repositories -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
    }

    AfterEach {
        Remove-Module Recovery.Repositories -ErrorAction SilentlyContinue
    }

    It 'finds only the known marker beneath each explicit root' {
        $volumeRoot = Join-Path $TestDrive 'volume'
        $repository = New-TestRepository -Root $volumeRoot
        $nestedRoot = Join-Path $volumeRoot 'unrelated/nested/RecoveryImages'
        [void] (New-Item -Path $nestedRoot -ItemType Directory -Force)
        [System.IO.File]::WriteAllText(
            (Join-Path $nestedRoot 'repository.json'),
            '{}'
        )

        $found = @(Find-RecoveryImageRepository -SearchRoot @(
                $volumeRoot,
                $repository.Path
            ))

        $found.Count | Should -Be 1
        $found[0].RepositoryPath | Should -Be $repository.Path
        $found[0].RepositoryId | Should -Be $repository.Id
        $found[0].State | Should -Be 'Available'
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

        $found = Find-RecoveryImageRepository -SearchRoot $volumeRoot

        $found.State | Should -Be 'UnsupportedFormat'
        $found.Reason | Should -Match 'schema'
    }

    It 'builds a disposable available catalog without hashing image content' {
        $volumeRoot = Join-Path $TestDrive 'available'
        $repository = New-TestRepository -Root $volumeRoot
        $imageSet = New-TestImageSet -RepositoryPath $repository.Path

        $catalog = Get-RecoveryImageCatalog `
            -RepositoryPath $repository.Path

        $catalog.SchemaId | Should -Be 'winpe-recovery.image-catalog'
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

    It 'does not expose uncommitted sets in a commit-marker repository' {
        $volumeRoot = Join-Path $TestDrive 'commit-marker'
        $repository = New-TestRepository `
            -Root $volumeRoot `
            -PublicationMode CommitMarker
        $incomplete = New-TestImageSet -RepositoryPath $repository.Path
        $committed = New-TestImageSet `
            -RepositoryPath $repository.Path `
            -Committed

        $catalog = Get-RecoveryImageCatalog `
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

        $catalog = Get-RecoveryImageCatalog `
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

        $catalog = Get-RecoveryImageCatalog `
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

        $catalog = Get-RecoveryImageCatalog `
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

        $catalog = Get-RecoveryImageCatalog `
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
}
