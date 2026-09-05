#Requires -Version 5.1

Describe 'Recovery.Storage' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path `
            $root `
            'src/Storage/Recovery.Storage.psm1'
    }

    BeforeEach {
        Remove-Module Recovery.Storage -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
    }

    AfterEach {
        Remove-Module Recovery.Storage -ErrorAction SilentlyContinue
    }

    It 'normalizes disks without treating disk number as a stable identity' {
        Mock -ModuleName Recovery.Storage `
            -CommandName Invoke-RecoveryDiskQuery `
            -MockWith {
                [pscustomobject]@{
                    Number            = 0
                    UniqueId          = '  disk-unique-id  '
                    SerialNumber      = 'serial'
                    FriendlyName      = 'Example Disk'
                    Size              = 1024
                    PartitionStyle    = 'GPT'
                    BusType           = 'USB'
                    OperationalStatus = @('Online')
                    HealthStatus      = 'Healthy'
                    IsBoot            = $false
                    IsSystem          = $false
                    IsOffline         = $false
                    IsReadOnly        = $true
                }
            }

        $disk = Get-RecoveryDisk

        $disk.DiskNumber | Should -Be 0
        $disk.StableId | Should -Be 'disk-unique-id'
        $disk.IdentityKind | Should -Be 'UniqueId'
        $disk.IsReadOnly | Should -BeTrue
    }

    It 'leaves stable identity empty when the provider has none' {
        Mock -ModuleName Recovery.Storage `
            -CommandName Invoke-RecoveryDiskQuery `
            -MockWith {
                [pscustomobject]@{
                    Number = 7
                    Size = 2048
                }
            }

        $disk = Get-RecoveryDisk

        $disk.DiskNumber | Should -Be 7
        $disk.StableId | Should -BeNullOrEmpty
        $disk.IdentityKind | Should -BeNullOrEmpty
    }

    It 'only filters partitions when a disk number is explicit' {
        Mock -ModuleName Recovery.Storage `
            -CommandName Invoke-RecoveryPartitionQuery `
            -MockWith { @() }

        [void] (Get-RecoveryPartition)
        [void] (Get-RecoveryPartition -DiskNumber 4)

        Should -Invoke -ModuleName Recovery.Storage `
            -CommandName Invoke-RecoveryPartitionQuery `
            -ParameterFilter { -not $FilterByDisk } `
            -Times 1
        Should -Invoke -ModuleName Recovery.Storage `
            -CommandName Invoke-RecoveryPartitionQuery `
            -ParameterFilter { $FilterByDisk -and $DiskNumber -eq 4 } `
            -Times 1
    }

    It 'adds read-only filesystem and WinRE visibility metadata to partitions' {
        Mock -ModuleName Recovery.Storage Invoke-RecoveryPartitionQuery {
            [pscustomobject]@{
                DiskNumber = 2; PartitionNumber = 4
                Guid = '{partition-id}'; Size = [UInt64]1024
                Offset = [UInt64]2048; Type = 'Recovery'; GptType = '{winre-type}'
                IsHidden = $true; NoDefaultDriveLetter = $true
            }
        }
        Mock -ModuleName Recovery.Storage Invoke-RecoveryVolumeQuery {
            [pscustomobject]@{ FileSystem = 'NTFS'; FileSystemLabel = 'Recovery' }
        }

        $partition = Get-RecoveryPartition -DiskNumber 2
        $partition.FileSystem | Should -Be 'NTFS'
        $partition.FileSystemLabel | Should -Be 'Recovery'
        $partition.GptType | Should -Be '{winre-type}'
        $partition.IsHidden | Should -BeTrue
        $partition.NoDefaultDriveLetter | Should -BeTrue
    }

    It 'discovers Windows installations beneath explicit roots' {
        $installationRoot = Join-Path $TestDrive 'offline-os'
        $configPath = Join-Path $installationRoot 'Windows/System32/Config'
        [void] (New-Item -Path $configPath -ItemType Directory -Force)
        [void] (New-Item -Path (Join-Path $configPath 'SYSTEM') -ItemType File)
        [void] (New-Item -Path (Join-Path $configPath 'SOFTWARE') -ItemType File)

        $installation = Get-RecoveryWindowsInstallation `
            -SearchRoot $installationRoot

        $installation.RootPath | Should -Be $installationRoot
        $installation.HasSoftwareHive | Should -BeTrue
        $installation.DiskNumber | Should -BeNullOrEmpty
    }

    It 'ignores directories that do not contain an offline SYSTEM hive' {
        $candidateRoot = Join-Path $TestDrive 'not-windows'
        [void] (New-Item `
                -Path (Join-Path $candidateRoot 'Windows') `
                -ItemType Directory `
                -Force)

        @(Get-RecoveryWindowsInstallation -SearchRoot $candidateRoot).Count |
            Should -Be 0
    }

    It 'preserves explicit snapshot identities in offline Windows discovery' {
        $installationRoot = Join-Path $TestDrive 'identified-os'
        $configPath = Join-Path $installationRoot 'Windows/System32/Config'
        [void][IO.Directory]::CreateDirectory($configPath)
        [IO.File]::WriteAllText((Join-Path $configPath 'SYSTEM'), 'fixture')
        $inventory = [pscustomobject]@{
            Disks = @([pscustomobject]@{ DiskNumber = 14; StableId = 'disk-guid' })
            Partitions = @([pscustomobject]@{
                DiskNumber = 14; PartitionNumber = 3; StableId = 'partition-guid'
                AccessPaths = @($installationRoot)
            })
        }
        $installation = Get-RecoveryWindowsInstallation -Inventory $inventory
        $installation.DiskStableId | Should -Be 'disk-guid'
        $installation.PartitionStableId | Should -Be 'partition-guid'
        $inventory.Disks += $inventory.Disks[0]
        (Get-RecoveryWindowsInstallation -Inventory $inventory).DiskStableId | Should -BeNullOrEmpty
    }

    It 'finds native image files only beneath explicit search roots' {
        $imageRoot = Join-Path $TestDrive 'images'
        $nestedRoot = Join-Path $imageRoot 'nested'
        [void] (New-Item -Path $nestedRoot -ItemType Directory -Force)
        [void] (New-Item -Path (Join-Path $imageRoot 'base.wim') -ItemType File)
        [void] (New-Item -Path (Join-Path $nestedRoot 'install.esd') -ItemType File)
        [void] (New-Item -Path (Join-Path $nestedRoot 'notes.txt') -ItemType File)

        $topLevel = @(Get-RecoveryImageFile -SearchRoot $imageRoot)
        $recursive = @(Get-RecoveryImageFile -SearchRoot $imageRoot -Recurse)

        $topLevel.Count | Should -Be 1
        $topLevel[0].ImageType | Should -Be 'WIM'
        $recursive.Count | Should -Be 2
        $recursive.ImageType | Should -Contain 'ESD'
    }

    It 'contains no storage mutation commands' {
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
        $forbidden = @(
            'Clear-Disk'
            'Format-Volume'
            'Initialize-Disk'
            'New-Partition'
            'Remove-Partition'
            'Set-Disk'
            'Set-Partition'
        )

        $parseErrors.Count | Should -Be 0
        foreach ($command in $forbidden) {
            $commands | Should -Not -Contain $command
        }
    }
}
