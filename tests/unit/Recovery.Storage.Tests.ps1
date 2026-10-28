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
        Mock -ModuleName Recovery.Storage Invoke-RecoveryBitLockerQuery { $null }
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
                    LogicalSectorSize = 512
                    PhysicalSectorSize = 4096
                }
            }

        $disk = Get-RecoveryDisk

        $disk.DiskNumber | Should -Be 0
        $disk.StableId | Should -Be 'disk-unique-id'
        $disk.IdentityKind | Should -Be 'UniqueId'
        $disk.IsReadOnly | Should -BeTrue
        $disk.LogicalSectorSize | Should -Be 512
        $disk.PhysicalSectorSize | Should -Be 4096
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
        $disk.LogicalSectorSize | Should -BeNullOrEmpty
        $disk.PhysicalSectorSize | Should -BeNullOrEmpty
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

    It 'keeps two same-model Ventoy disks distinct and safety-blocks no-media slots' {
        Mock -ModuleName Recovery.Storage Invoke-RecoveryDiskQuery {
            @(
                [pscustomobject]@{ Number=0; UniqueId='eui.internal'; FriendlyName='Samsung SSD'; SerialNumber='internal'; Size=[UInt64]500107862016; BusType='NVMe'; PartitionStyle='GPT'; OperationalStatus=@('Online'); HealthStatus='Healthy'; IsOffline=$false; IsReadOnly=$false }
                [pscustomobject]@{ Number=1; UniqueId='USB'; FriendlyName='USB SanDisk 3.2Gen1'; SerialNumber='03046424112125063741'; Size=[UInt64]494182072320; BusType='USB'; PartitionStyle='MBR'; OperationalStatus=@('Online'); HealthStatus='Healthy'; IsOffline=$false; IsReadOnly=$false }
                [pscustomobject]@{ Number=2; UniqueId='reader-slot-0'; FriendlyName='Generic MassStorageClass'; SerialNumber='slot'; Size=[UInt64]0; BusType='USB'; PartitionStyle='RAW'; OperationalStatus=@('No Media'); HealthStatus='Healthy'; IsOffline=$true; IsReadOnly=$false }
                [pscustomobject]@{ Number=3; UniqueId='reader-slot-1'; FriendlyName='Generic MassStorageClass'; SerialNumber='slot'; Size=[UInt64]0; BusType='USB'; PartitionStyle='RAW'; OperationalStatus=@('No Media'); HealthStatus='Healthy'; IsOffline=$true; IsReadOnly=$false }
                [pscustomobject]@{ Number=4; UniqueId='USBSTOR\second-sandisk'; FriendlyName='USB SanDisk 3.2Gen1'; SerialNumber='090150781c98d2ef6c0e'; Size=[UInt64]250047627264; BusType='USB'; PartitionStyle='MBR'; OperationalStatus=@('Online'); HealthStatus='Healthy'; IsOffline=$false; IsReadOnly=$false }
            )
        }
        Mock -ModuleName Recovery.Storage Invoke-RecoveryPartitionQuery {
            @(
                [pscustomobject]@{ DiskNumber=0; PartitionNumber=1; Guid='{efi}'; Size=[UInt64]200MB; Offset=[UInt64]1MB; GptType='{efi}'; AccessPaths=@() }
                [pscustomobject]@{ DiskNumber=0; PartitionNumber=2; Guid='{msr}'; Size=[UInt64]16MB; Offset=[UInt64]201MB; GptType='{msr}'; AccessPaths=@() }
                [pscustomobject]@{ DiskNumber=0; PartitionNumber=3; Guid='{windows}'; Size=[UInt64]464GB; Offset=[UInt64]217MB; GptType='{basic}'; AccessPaths=@('C:\') }
                [pscustomobject]@{ DiskNumber=0; PartitionNumber=4; Guid='{recovery}'; Size=[UInt64]780MB; Offset=[UInt64]464GB; GptType='{recovery}'; AccessPaths=@() }
                [pscustomobject]@{ DiskNumber=1; PartitionNumber=1; Guid=$null; Size=[UInt64]360GB; Offset=[UInt64]1MB; AccessPaths=@('D:\') }
                [pscustomobject]@{ DiskNumber=1; PartitionNumber=2; Guid=$null; Size=[UInt64]32MB; Offset=[UInt64]360GB; AccessPaths=@('E:\') }
                [pscustomobject]@{ DiskNumber=1; PartitionNumber=3; Guid=$null; Size=[UInt64]100GB; Offset=[UInt64]361GB; AccessPaths=@('F:\') }
                [pscustomobject]@{ DiskNumber=4; PartitionNumber=1; Guid=$null; Size=[UInt64]232GB; Offset=[UInt64]1MB; AccessPaths=@('I:\') }
                [pscustomobject]@{ DiskNumber=4; PartitionNumber=2; Guid=$null; Size=[UInt64]32MB; Offset=[UInt64]232GB; AccessPaths=@('J:\') }
            )
        }
        Mock -ModuleName Recovery.Storage Invoke-RecoveryVolumeQuery {
            param($Partition)
            if ($Partition.DiskNumber -eq 4 -and $Partition.PartitionNumber -eq 1) {
                return [pscustomobject]@{ FileSystem='exFAT'; FileSystemLabel='Ventoy'; SizeRemaining=[UInt64]208GB; HealthStatus='Warning'; OperationalStatus=@('Full Repair Needed'); Path='I:\' }
            }
            return [pscustomobject]@{ FileSystem='NTFS'; SizeRemaining=[UInt64]1GB; HealthStatus='Healthy'; OperationalStatus=@('OK') }
        }

        $inventory = Get-RecoveryStorageInventory

        $inventory.Disks.Count | Should -Be 5
        @($inventory.Disks | Where-Object FriendlyName -eq 'USB SanDisk 3.2Gen1').Count | Should -Be 2
        ($inventory.Disks | Where-Object DiskNumber -eq 1).StableId | Should -Be '03046424112125063741'
        ($inventory.Disks | Where-Object DiskNumber -eq 4).StableId | Should -Be 'USBSTOR\second-sandisk'
        foreach ($number in 2,3) {
            $slot = $inventory.Disks | Where-Object DiskNumber -eq $number
            $slot.IsEligibleForGuardedMutation | Should -BeFalse
            $slot.SafetyFlags | Should -Contain 'NoMedia'
            $slot.SafetyFlags | Should -Contain 'ZeroSize'
        }
        $repairNeeded = $inventory.Partitions | Where-Object { $_.DiskNumber -eq 4 -and $_.PartitionNumber -eq 1 }
        $repairNeeded.VolumeHealthStatus | Should -Be 'Warning'
        $repairNeeded.VolumeOperationalStatus | Should -Contain 'Full Repair Needed'
        $repairNeeded.IsEligibleForGuardedMutation | Should -BeFalse
        $repairNeeded.SafetyFlags | Should -Contain 'VolumeHealthNotHealthy'
    }

    It 'treats an MSR without a filesystem or volume as a normal structural partition' {
        Mock -ModuleName Recovery.Storage Invoke-RecoveryDiskQuery {
            [pscustomobject]@{
                Number=7; UniqueId='external-disk'; Size=[UInt64]64GB
                BusType='USB'; PartitionStyle='GPT'; OperationalStatus=@('Online')
                HealthStatus='Healthy'; IsOffline=$false; IsReadOnly=$false
            }
        }
        Mock -ModuleName Recovery.Storage Invoke-RecoveryPartitionQuery {
            [pscustomobject]@{
                DiskNumber=7; PartitionNumber=2; Guid='{msr-guid}'
                Size=[UInt64]16MB; Offset=[UInt64]201MB
                GptType='{e3c9e316-0b5c-4db8-817d-f92df00215ae}'
                AccessPaths=@()
            }
        }
        Mock -ModuleName Recovery.Storage Invoke-RecoveryVolumeQuery { $null }

        $partition = (Get-RecoveryStorageInventory).Partitions[0]

        $partition.PartitionRole | Should -Be 'MicrosoftReserved'
        $partition.VolumeSemanticState | Should -Be 'NotApplicable'
        $partition.SafetyFlags | Should -Not -Contain 'NoFileSystem'
        $partition.SafetyFlags | Should -Not -Contain 'VolumeHealthUnknown'
        $partition.SafetyFlags | Should -Not -Contain `
            'VolumeOperationalStatusNotHealthy'
        $partition.AddressableForMutation | Should -BeTrue
        $partition.ProtectedReasons | Should -Contain 'ReservedPartition'
        $partition.IsEligibleForGuardedMutation | Should -BeFalse
    }

    It 'creates deterministic derived identities for MBR partitions' {
        Mock -ModuleName Recovery.Storage Invoke-RecoveryDiskQuery {
            [pscustomobject]@{
                Number=4; UniqueId='usb-stable'; Size=[UInt64]128GB
                BusType='USB'; PartitionStyle='MBR'; OperationalStatus=@('Online')
                HealthStatus='Healthy'; IsOffline=$false; IsReadOnly=$false
            }
        }
        Mock -ModuleName Recovery.Storage Invoke-RecoveryPartitionQuery {
            @(
                [pscustomobject]@{
                    DiskNumber=4; PartitionNumber=1; Guid=$null
                    Size=[UInt64]64GB; Offset=[UInt64]1MB; MbrType='IFS'
                    AccessPaths=@()
                }
                [pscustomobject]@{
                    DiskNumber=4; PartitionNumber=2; Guid=$null
                    Size=[UInt64]32GB; Offset=[UInt64]65GB; MbrType='IFS'
                    AccessPaths=@()
                }
            )
        }
        Mock -ModuleName Recovery.Storage Invoke-RecoveryVolumeQuery { $null }

        $first = Get-RecoveryStorageInventory
        $second = Get-RecoveryStorageInventory

        $first.Partitions[0].StableId | Should -Match `
            '^derived:mbr:sha256:[0-9a-f]{64}$'
        $first.Partitions[0].IdentityKind | Should -Be 'DerivedMbrPartition'
        $first.Partitions[0].IdentityIsNative | Should -BeFalse
        $first.Partitions[0].StableId | Should -Be $second.Partitions[0].StableId
        $first.Partitions[0].StableId | Should -Not -Be `
            $first.Partitions[1].StableId
        $first.Partitions[0].SafetyFlags | Should -Not -Contain `
            'MissingStableIdentity'
    }

    It 'protects internal disks even when WinPE boot and system flags are false' {
        Mock -ModuleName Recovery.Storage Invoke-RecoveryDiskQuery {
            [pscustomobject]@{
                Number=0; UniqueId='internal-stable'; Size=[UInt64]512GB
                BusType='NVMe'; PartitionStyle='GPT'; OperationalStatus=@('Online')
                HealthStatus='Healthy'; IsBoot=$false; IsSystem=$false
                IsOffline=$false; IsReadOnly=$false
            }
        }
        Mock -ModuleName Recovery.Storage Invoke-RecoveryPartitionQuery { @() }

        $disk = (Get-RecoveryStorageInventory).Disks[0]

        $disk.AddressableForMutation | Should -BeTrue
        $disk.ProtectedReasons | Should -Contain 'InternalDisk'
        $disk.IsEligibleForGuardedMutation | Should -BeFalse
    }

    It 'protects a partition and parent disk containing detected Windows' {
        $installationRoot = Join-Path $TestDrive 'protected-windows'
        $configPath = Join-Path $installationRoot 'Windows/System32/Config'
        [void][IO.Directory]::CreateDirectory($configPath)
        [IO.File]::WriteAllText((Join-Path $configPath 'SYSTEM'), 'fixture')
        Mock -ModuleName Recovery.Storage Invoke-RecoveryDiskQuery {
            [pscustomobject]@{
                Number=8; UniqueId='external-windows'; Size=[UInt64]64GB
                BusType='USB'; PartitionStyle='GPT'; OperationalStatus=@('Online')
                HealthStatus='Healthy'; IsOffline=$false; IsReadOnly=$false
            }
        }
        Mock -ModuleName Recovery.Storage Invoke-RecoveryPartitionQuery {
            [pscustomobject]@{
                DiskNumber=8; PartitionNumber=3; Guid='{windows-guid}'
                Size=[UInt64]60GB; Offset=[UInt64]1GB
                GptType='{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}'
                AccessPaths=@($installationRoot)
            }
        }
        Mock -ModuleName Recovery.Storage Invoke-RecoveryVolumeQuery {
            [pscustomobject]@{
                FileSystem='NTFS'; HealthStatus='Healthy'
                OperationalStatus=@('OK')
            }
        }

        $inventory = Get-RecoveryStorageInventory `
            -IncludeProtectionAssessment

        $inventory.WindowsInstallations.Count | Should -Be 1
        $inventory.Partitions[0].ProtectedReasons | Should -Contain `
            'ContainsDetectedWindowsInstallation'
        $inventory.Disks[0].ProtectedReasons | Should -Contain `
            'ContainsDetectedWindowsInstallation'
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
        $installation.WindowsPresence | Should -Be 'Confirmed'
    }

    It 'maps read-only BitLocker provider states without changing the volume' {
        Mock -ModuleName Recovery.Storage Invoke-RecoveryBitLockerQuery {
            [pscustomobject]@{
                Provider='Get-BitLockerVolume'; VolumeStatus='FullyEncrypted'
                LockStatus='Unlocked'; ProtectionStatus='On'; EncryptionPercentage=100
            }
        }
        (Recovery.Storage\Get-RecoveryBitLockerAssessment -MountPoint 'C:\').Status |
            Should -Be 'EncryptedUnlocked'

        Mock -ModuleName Recovery.Storage Invoke-RecoveryBitLockerQuery {
            [pscustomobject]@{
                Provider='Get-BitLockerVolume'; VolumeStatus='FullyEncrypted'
                LockStatus='Locked'; ProtectionStatus='On'; EncryptionPercentage=100
            }
        }
        (Recovery.Storage\Get-RecoveryBitLockerAssessment -MountPoint 'C:\').Status |
            Should -Be 'EncryptedLocked'

        Mock -ModuleName Recovery.Storage Invoke-RecoveryBitLockerQuery {
            [pscustomobject]@{
                Provider='Get-BitLockerVolume'; VolumeStatus='FullyEncrypted'
                LockStatus='Unlocked'; ProtectionStatus='Off'; EncryptionPercentage=100
            }
        }
        (Recovery.Storage\Get-RecoveryBitLockerAssessment -MountPoint 'C:\').Status |
            Should -Be 'ProtectionSuspended'
    }

    It 'returns actionable BitLocker assessment failure without modifying state' {
        Mock -ModuleName Recovery.Storage Invoke-RecoveryBitLockerQuery {
            throw 'Provider query failed.'
        }
        $assessment = Recovery.Storage\Get-RecoveryBitLockerAssessment -MountPoint 'C:\'
        $assessment.Status | Should -Be 'AssessmentFailed'
        $assessment.Error.Type | Should -Not -BeNullOrEmpty
        $assessment.Error.Message | Should -Be 'Provider query failed.'
    }

    It 'reports a locked encrypted partition without pretending Windows is broken' {
        Mock -ModuleName Recovery.Storage Get-RecoveryBitLockerAssessment {
            [pscustomobject]@{ Status='EncryptedLocked'; Provider='fixture'; Error=$null }
        }
        $inventory = [pscustomobject]@{
            Disks=@([pscustomobject]@{ DiskNumber=4; StableId='disk-4' })
            Partitions=@([pscustomobject]@{
                DiskNumber=4; PartitionNumber=3; StableId='partition-4'
                AccessPaths=@('Q:\')
            })
        }
        $candidate = Get-RecoveryWindowsInstallation -Inventory $inventory
        $candidate.WindowsPresence | Should -Be 'UnknownLockedVolume'
        $candidate.IsAccessible | Should -BeFalse
        $candidate.BitLockerAssessment.Status | Should -Be 'EncryptedLocked'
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

    It 'reports one Windows installation per stable partition across multiple access paths' {
        $installationRoot = Join-Path $TestDrive 'identified-os-alias'
        $aliasRoot = Join-Path $TestDrive 'identified-os-volume-guid'
        $configPath = Join-Path $installationRoot 'Windows/System32/Config'
        [void][IO.Directory]::CreateDirectory($configPath)
        [IO.File]::WriteAllText((Join-Path $configPath 'SYSTEM'), 'fixture')
        [IO.File]::WriteAllText((Join-Path $configPath 'SOFTWARE'), 'fixture')
        [void][IO.Directory]::CreateDirectory((Join-Path $aliasRoot 'Windows/System32/Config'))
        [IO.File]::WriteAllText((Join-Path $aliasRoot 'Windows/System32/Config/SYSTEM'), 'fixture')
        $inventory = [pscustomobject]@{
            Disks = @([pscustomobject]@{ DiskNumber=0; StableId='disk-stable' })
            Partitions = @([pscustomobject]@{ DiskNumber=0; PartitionNumber=3; StableId='partition-stable'; AccessPaths=@($installationRoot,$aliasRoot) })
        }

        $installations = @(Get-RecoveryWindowsInstallation -Inventory $inventory)

        $installations.Count | Should -Be 1
        $installations[0].RootPath | Should -Be $installationRoot
        $installations[0].HasSoftwareHive | Should -BeTrue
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

    It 'never treats guarded-mutation eligibility as operation authorization' {
        $mutationModules = Get-ChildItem -LiteralPath (Join-Path $root 'src') `
            -Recurse -File -Filter '*Execution.psm1'
        foreach ($module in $mutationModules) {
            (Get-Content -LiteralPath $module.FullName -Raw) |
                Should -Not -Match 'IsEligibleForGuardedMutation'
        }
        $storageContent = Get-Content -LiteralPath $modulePath -Raw
        $storageContent | Should -Match 'IsEligibleForGuardedMutation'
        $storageContent | Should -Not -Match 'IsUsableForMutation'
    }

    It 'resolves partition volumes from one Get-Volume query with safe fallback' {
        InModuleScope Recovery.Storage {
            $script:allVolumeCalls = 0
            $script:perPartitionCalls = 0
            function Get-Volume {
                [CmdletBinding()]
                param ([object]$Partition)
                if ($PSBoundParameters.ContainsKey('Partition')) {
                    $script:perPartitionCalls++
                    return
                }
                $script:allVolumeCalls++
                [pscustomobject]@{ UniqueId = '\\?\Volume{AAA}\'; FileSystem = 'NTFS' }
                [pscustomobject]@{ UniqueId = '\\?\Volume{BBB}\'; FileSystem = 'FAT32' }
            }
            $lookup = @{}
            $ntfs = [pscustomobject]@{ AccessPaths = @('C:\', '\\?\Volume{aaa}\') }
            $fat = [pscustomobject]@{ AccessPaths = @('\\?\Volume{bbb}\') }
            $reserved = [pscustomobject]@{ AccessPaths = @() }
            $unknown = [pscustomobject]@{ AccessPaths = @('\\?\Volume{ccc}\') }
            $noPaths = [pscustomobject]@{ Size = 1 }

            @(Invoke-RecoveryVolumeQuery -Partition $ntfs -Lookup $lookup)[0].FileSystem |
                Should -Be 'NTFS'
            @(Invoke-RecoveryVolumeQuery -Partition $fat -Lookup $lookup)[0].FileSystem |
                Should -Be 'FAT32'
            @(Invoke-RecoveryVolumeQuery -Partition $reserved -Lookup $lookup).Count |
                Should -Be 0
            $script:allVolumeCalls | Should -Be 1
            $script:perPartitionCalls | Should -Be 0

            # Unmatched or unknown-path partitions keep the original query.
            [void](Invoke-RecoveryVolumeQuery -Partition $unknown -Lookup $lookup)
            [void](Invoke-RecoveryVolumeQuery -Partition $noPaths -Lookup $lookup)
            $script:perPartitionCalls | Should -Be 2
            # Without a lookup every call is the original per-partition query.
            [void](Invoke-RecoveryVolumeQuery -Partition $ntfs)
            $script:perPartitionCalls | Should -Be 3
            $script:allVolumeCalls | Should -Be 1
        }
    }
}
