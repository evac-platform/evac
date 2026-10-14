#Requires -Version 5.1

Describe 'Physical capture source and destination binding' {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '../../src/Capture/Recovery.CapturePlanning.psd1') -Force
    }
    BeforeEach {
        $source = Join-Path $TestDrive 'source'
        $destination = Join-Path $TestDrive 'destination'
        $repository = Join-Path $destination 'RecoveryImages'
        [void][IO.Directory]::CreateDirectory($source)
        [void][IO.Directory]::CreateDirectory($repository)
        $inventory = [pscustomobject]@{
            Disks = @(
                [pscustomobject]@{ StableId = 'source-disk'; DiskNumber = 7; BusType = 'NVMe'; HealthStatus = 'Healthy'; OperationalStatus = @('Online'); IsBoot = $false; IsSystem = $false; IsReadOnly = $false }
                [pscustomobject]@{ StableId = 'destination-disk'; DiskNumber = 9; BusType = 'USB'; HealthStatus = 'Healthy'; OperationalStatus = @('Online'); IsBoot = $false; IsSystem = $false; IsReadOnly = $false }
            )
            Partitions = @(
                [pscustomobject]@{ StableId = 'source-partition'; DiskNumber = 7; SizeBytes = [UInt64]4096; AccessPaths = @($source); IsBoot = $false; IsSystem = $false; IsReadOnly = $false; FileSystem = 'NTFS' }
                [pscustomobject]@{ StableId = 'destination-partition'; DiskNumber = 9; SizeBytes = [UInt64]8192; SizeRemainingBytes = [UInt64]8192; AccessPaths = @($destination); IsBoot = $false; IsSystem = $false; IsReadOnly = $false; FileSystem = 'NTFS'; VolumeHealthStatus = 'Healthy'; VolumeOperationalStatus = @('OK') }
            )
        }
        $parameters = @{
            SourceRoot = $source; SourcePartitionStableId = 'source-partition'
            SourceDiskStableId = 'source-disk'; SourceSizeBytes = [UInt64]4096
            RepositoryPath = $repository; DestinationDiskStableId = 'destination-disk'
            DestinationPartitionStableId = 'destination-partition'; Inventory = $inventory
        }
    }
    It 'accepts explicit identities after disk enumeration order changes' {
        $inventory.Disks[0].DiskNumber = 22
        $inventory.Partitions[0].DiskNumber = 22
        (Get-RecoveryCaptureStorageBinding @parameters).SourceDiskStableId | Should -Be 'source-disk'
    }
    It 'accepts an all-digit USB stable identity only by exact inventory identity' {
        $parameters.DestinationDiskStableId = '03046424112125063741'
        $inventory.Disks[1].StableId = $parameters.DestinationDiskStableId
        (Get-RecoveryCaptureStorageBinding @parameters).DestinationDiskStableId |
            Should -Be '03046424112125063741'
    }
    It 'rejects a numeric disk number instead of resolving it as a stable identity' {
        $parameters.DestinationDiskStableId = '9'
        { Get-RecoveryCaptureStorageBinding @parameters } | Should -Throw '*stable identity*'
    }
    It 'rejects a duplicated numeric stable disk identity' {
        $parameters.DestinationDiskStableId = '03046424112125063741'
        $inventory.Disks[1].StableId = $parameters.DestinationDiskStableId
        $inventory.Disks += $inventory.Disks[1]
        { Get-RecoveryCaptureStorageBinding @parameters } | Should -Throw '*stable identity*'
    }
    It 'refuses two different partitions on the same physical disk' {
        $parameters.DestinationDiskStableId = 'source-disk'
        $inventory.Partitions[1].DiskNumber = 7
        { Get-RecoveryCaptureStorageBinding @parameters } | Should -Throw '*different physical disks*'
    }
    It 'refuses a destination partition moved to the source disk' {
        $inventory.Partitions[1].DiskNumber = 7
        { Get-RecoveryCaptureStorageBinding @parameters } | Should -Throw '*identity*'
    }
    It 'refuses duplicate stable disk identities' {
        $inventory.Disks += $inventory.Disks[1]
        { Get-RecoveryCaptureStorageBinding @parameters } | Should -Throw '*ambiguous*'
    }
    It 'refuses duplicate stable partition identities' {
        $inventory.Partitions += $inventory.Partitions[1]
        { Get-RecoveryCaptureStorageBinding @parameters } | Should -Throw '*ambiguous*'
    }
    It 'refuses a source path that belongs to a different selected partition' {
        $parameters.SourceRoot = $destination
        { Get-RecoveryCaptureStorageBinding @parameters } | Should -Throw '*access path*'
    }
    It 'refuses a source subdirectory rather than a volume root' {
        $parameters.SourceRoot = Join-Path $source 'Windows'
        { Get-RecoveryCaptureStorageBinding @parameters } | Should -Throw '*access path*'
    }
    It 'refuses a repository on an unselected nested volume mount' {
        $inventory.Partitions[0].AccessPaths += $repository
        { Get-RecoveryCaptureStorageBinding @parameters } | Should -Throw '*access path*'
    }
    It 'refuses a repository junction beneath its native volume root' {
        Mock -ModuleName Recovery.CapturePlanning Get-Item {
            [pscustomobject]@{ Attributes = [IO.FileAttributes]::ReparsePoint }
        }
        { Get-RecoveryCaptureStorageBinding @parameters } | Should -Throw '*reparse*'
    }
    It 'refuses a running Windows source' {
        $inventory.Partitions[0].IsBoot = $true
        { Get-RecoveryCaptureStorageBinding @parameters } | Should -Throw '*running Windows*'
    }
    It 'refuses virtual backing storage whose physical separation is unknown' {
        $inventory.Disks[1].BusType = 'File Backed Virtual'
        { Get-RecoveryCaptureStorageBinding @parameters } | Should -Throw '*backing storage*'
    }
    It 'refuses FAT32 destination storage for the single-WIM physical qualification' {
        $inventory.Partitions[1].FileSystem = 'FAT32'
        { Get-RecoveryCaptureStorageBinding @parameters } | Should -Throw '*NTFS*'
    }
    It 'refuses a destination disk with unhealthy storage status' {
        $inventory.Disks[1].HealthStatus = 'Warning'
        { Get-RecoveryCaptureStorageBinding @parameters } | Should -Throw '*destination disk with Healthy/Online status*'
    }
    It 'refuses a destination volume that needs repair' {
        $inventory.Partitions[1].VolumeHealthStatus = 'Warning'
        $inventory.Partitions[1].VolumeOperationalStatus = @('Full Repair Needed')
        { Get-RecoveryCaptureStorageBinding @parameters } | Should -Throw '*destination volume with Healthy/OK filesystem status*'
    }
    It 'refuses a destination without conservative free space' {
        $inventory.Partitions[1].SizeRemainingBytes = [UInt64]4095
        { Get-RecoveryCaptureStorageBinding @parameters } | Should -Throw '*free space*'
    }
    It 'accepts the reported 499 GB source with 62 GB occupied and 105 GB free destination' {
        $inventory.Partitions[0].SizeBytes = [UInt64]499061358592
        $inventory.Partitions[0] | Add-Member SizeRemainingBytes ([UInt64]436715094016)
        $inventory.Partitions[1].SizeRemainingBytes = [UInt64]104913776640
        $parameters.SourceSizeBytes = $inventory.Partitions[0].SizeBytes
        $binding = Get-RecoveryCaptureStorageBinding @parameters
        $binding.RequiredFreeBytes | Should -Be 68580891034
        $binding.SpaceEstimateBasis | Should -Be 'OccupiedBytesWithMargin'
    }
    It 'refuses insufficient space even when occupied data itself fits' {
        $inventory.Partitions[0].SizeBytes = [UInt64]100GB
        $inventory.Partitions[0] | Add-Member SizeRemainingBytes ([UInt64]50GB)
        $parameters.SourceSizeBytes = [UInt64]100GB
        $inventory.Partitions[1].SizeRemainingBytes = [UInt64]51GB
        { Get-RecoveryCaptureStorageBinding @parameters } | Should -Throw '*free space*'
    }
    It 'uses partition capacity when free-space evidence is invalid' {
        $inventory.Partitions[0] | Add-Member SizeRemainingBytes ([UInt64]8192)
        (Get-RecoveryCaptureStorageBinding @parameters).SpaceEstimateBasis |
            Should -Be 'PartitionCapacityFallback'
    }
    It 'still refuses changed source capacity with occupied-space evidence present' {
        $inventory.Partitions[0] | Add-Member SizeRemainingBytes ([UInt64]2048)
        $parameters.SourceSizeBytes = [UInt64]4095
        { Get-RecoveryCaptureStorageBinding @parameters } | Should -Throw '*size changed*'
    }
}
