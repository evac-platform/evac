#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'


function Get-RecoveryStorageProperty {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$InputObject,

        [Parameter(Mandatory)]
        [string]$Name
    )

    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) {
        return $null
    }

    return $property.Value
}


function ConvertTo-RecoveryStringArray {
    [CmdletBinding()]
    param (
        [AllowNull()]
        [object]$Value
    )

    if ($null -eq $Value) {
        return @()
    }

    return @($Value | ForEach-Object { [string]$_ })
}


function Test-RecoveryStorageCommand {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Name
    )

    return $null -ne (Get-Command -Name $Name -ErrorAction SilentlyContinue)
}


function Invoke-RecoveryDiskQuery {
    [CmdletBinding()]
    param()

    $command = Get-Command -Name 'Get-Disk' -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        return
    }

    & $command -ErrorAction Stop
}


function Invoke-RecoveryPartitionQuery {
    [CmdletBinding()]
    param (
        [int]$DiskNumber,

        [switch]$FilterByDisk
    )

    $command = Get-Command -Name 'Get-Partition' -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        return
    }

    if ($FilterByDisk) {
        & $command -DiskNumber $DiskNumber -ErrorAction Stop
    }
    else {
        & $command -ErrorAction Stop
    }
}

function Invoke-RecoveryVolumeQuery {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$Partition)

    $command = Get-Command -Name 'Get-Volume' -ErrorAction SilentlyContinue
    if ($null -eq $command) { return }
    try {
        & $command -Partition $Partition -ErrorAction Stop
    }
    catch {
        Write-Verbose "No volume metadata is available for the discovered partition."
    }
}


function Get-RecoveryDisk {
    <#
    .SYNOPSIS
    Enumerates disks without selecting or modifying any disk.

    .DESCRIPTION
    Normalizes data returned by the Windows Storage module. Disk numbers are
    included for display only; StableId is never synthesized from enumeration
    order. No storage mutation commands are called.
    #>
    [CmdletBinding()]
    param()

    $sourceDisks = @(Invoke-RecoveryDiskQuery)
    foreach ($disk in $sourceDisks) {
        $uniqueId = Get-RecoveryStorageProperty -InputObject $disk -Name 'UniqueId'
        $guid = Get-RecoveryStorageProperty -InputObject $disk -Name 'Guid'
        $serialNumber = Get-RecoveryStorageProperty `
            -InputObject $disk `
            -Name 'SerialNumber'

        $stableId = $null
        $identityKind = $null
        foreach ($candidate in @(
                @{ Kind = 'UniqueId'; Value = $uniqueId }
                @{ Kind = 'Guid'; Value = $guid }
                @{ Kind = 'SerialNumber'; Value = $serialNumber }
            )) {
            if (-not [string]::IsNullOrWhiteSpace([string]$candidate.Value)) {
                $stableId = ([string]$candidate.Value).Trim()
                $identityKind = $candidate.Kind
                break
            }
        }

        $size = Get-RecoveryStorageProperty -InputObject $disk -Name 'Size'
        if ($null -ne $size) {
            $size = [UInt64]$size
        }

        [pscustomobject]@{
            StableId         = $stableId
            IdentityKind     = $identityKind
            DiskNumber       = Get-RecoveryStorageProperty -InputObject $disk -Name 'Number'
            UniqueId         = $uniqueId
            Guid             = $guid
            SerialNumber     = $serialNumber
            FriendlyName     = Get-RecoveryStorageProperty -InputObject $disk -Name 'FriendlyName'
            Manufacturer     = Get-RecoveryStorageProperty -InputObject $disk -Name 'Manufacturer'
            Model            = Get-RecoveryStorageProperty -InputObject $disk -Name 'Model'
            SizeBytes        = $size
            PartitionStyle   = Get-RecoveryStorageProperty -InputObject $disk -Name 'PartitionStyle'
            BusType          = Get-RecoveryStorageProperty -InputObject $disk -Name 'BusType'
            OperationalStatus = ConvertTo-RecoveryStringArray `
                (Get-RecoveryStorageProperty -InputObject $disk -Name 'OperationalStatus')
            HealthStatus     = Get-RecoveryStorageProperty -InputObject $disk -Name 'HealthStatus'
            IsBoot           = Get-RecoveryStorageProperty -InputObject $disk -Name 'IsBoot'
            IsSystem         = Get-RecoveryStorageProperty -InputObject $disk -Name 'IsSystem'
            IsOffline        = Get-RecoveryStorageProperty -InputObject $disk -Name 'IsOffline'
            IsReadOnly       = Get-RecoveryStorageProperty -InputObject $disk -Name 'IsReadOnly'
            Location         = Get-RecoveryStorageProperty -InputObject $disk -Name 'Location'
            DevicePath       = Get-RecoveryStorageProperty -InputObject $disk -Name 'Path'
        }
    }
}


function Get-RecoveryPartition {
    <#
    .SYNOPSIS
    Enumerates partitions without selecting or modifying them.

    .PARAMETER DiskNumber
    Optionally limits discovery to an explicitly supplied disk number. Omitting
    this parameter enumerates all partitions; no default disk is inferred.
    #>
    [CmdletBinding()]
    param (
        [ValidateRange(0, [int]::MaxValue)]
        [int]$DiskNumber
    )

    if ($PSBoundParameters.ContainsKey('DiskNumber')) {
        $sourcePartitions = @(
            Invoke-RecoveryPartitionQuery `
                -DiskNumber $DiskNumber `
                -FilterByDisk
        )
    }
    else {
        $sourcePartitions = @(Invoke-RecoveryPartitionQuery)
    }

    foreach ($partition in $sourcePartitions) {
        $volume = @(Invoke-RecoveryVolumeQuery -Partition $partition)
        $volumeRecord = if ($volume.Count -eq 1) { $volume[0] } else { $null }
        $size = Get-RecoveryStorageProperty -InputObject $partition -Name 'Size'
        if ($null -ne $size) {
            $size = [UInt64]$size
        }

        $offset = Get-RecoveryStorageProperty -InputObject $partition -Name 'Offset'
        if ($null -ne $offset) {
            $offset = [UInt64]$offset
        }

        $driveLetter = Get-RecoveryStorageProperty `
            -InputObject $partition `
            -Name 'DriveLetter'
        if ([string]::IsNullOrWhiteSpace([string]$driveLetter)) {
            $driveLetter = $null
        }
        else {
            $driveLetter = [string]$driveLetter
        }

        $partitionGuid = Get-RecoveryStorageProperty `
            -InputObject $partition `
            -Name 'Guid'

        [pscustomobject]@{
            StableId        = if ($partitionGuid) { [string]$partitionGuid } else { $null }
            DiskNumber      = Get-RecoveryStorageProperty -InputObject $partition -Name 'DiskNumber'
            PartitionNumber = Get-RecoveryStorageProperty -InputObject $partition -Name 'PartitionNumber'
            Guid            = $partitionGuid
            Type            = Get-RecoveryStorageProperty -InputObject $partition -Name 'Type'
            GptType         = Get-RecoveryStorageProperty -InputObject $partition -Name 'GptType'
            SizeBytes       = $size
            OffsetBytes     = $offset
            DriveLetter     = $driveLetter
            AccessPaths     = ConvertTo-RecoveryStringArray `
                (Get-RecoveryStorageProperty -InputObject $partition -Name 'AccessPaths')
            IsActive        = Get-RecoveryStorageProperty -InputObject $partition -Name 'IsActive'
            IsBoot          = Get-RecoveryStorageProperty -InputObject $partition -Name 'IsBoot'
            IsHidden        = Get-RecoveryStorageProperty -InputObject $partition -Name 'IsHidden'
            NoDefaultDriveLetter = Get-RecoveryStorageProperty -InputObject $partition -Name 'NoDefaultDriveLetter'
            IsOffline       = Get-RecoveryStorageProperty -InputObject $partition -Name 'IsOffline'
            IsReadOnly      = Get-RecoveryStorageProperty -InputObject $partition -Name 'IsReadOnly'
            IsSystem        = Get-RecoveryStorageProperty -InputObject $partition -Name 'IsSystem'
            FileSystem      = if ($null -ne $volumeRecord) {
                Get-RecoveryStorageProperty -InputObject $volumeRecord -Name 'FileSystem'
            } else { $null }
            FileSystemLabel = if ($null -ne $volumeRecord) {
                Get-RecoveryStorageProperty -InputObject $volumeRecord -Name 'FileSystemLabel'
            } else { $null }
            SizeRemainingBytes = if ($null -ne $volumeRecord) {
                Get-RecoveryStorageProperty -InputObject $volumeRecord -Name 'SizeRemaining'
            } else { $null }
        }
    }
}


function Get-RecoveryWindowsInstallation {
    <#
    .SYNOPSIS
    Discovers offline Windows installations using read-only filesystem checks.

    .PARAMETER SearchRoot
    Optional explicit roots to inspect. When omitted, all access paths returned
    by partition discovery are inspected. No drive letter is assumed.
    #>
    [CmdletBinding()]
    param (
        [string[]]$SearchRoot,

        [object]$Inventory
    )

    $candidates = New-Object System.Collections.Generic.List[object]
    if ($PSBoundParameters.ContainsKey('SearchRoot')) {
        foreach ($root in $SearchRoot) {
            $candidates.Add([pscustomobject]@{
                    RootPath        = $root
                    DiskNumber      = $null
                    PartitionNumber = $null
                    PartitionStableId = $null
                    DiskStableId = $null
                })
        }
    }
    else {
        if ($null -eq $Inventory) { $Inventory = Get-RecoveryStorageInventory }
        foreach ($partition in @($Inventory.Partitions)) {
            $disks = @($Inventory.Disks | Where-Object { $_.DiskNumber -eq $partition.DiskNumber })
            foreach ($accessPath in $partition.AccessPaths) {
                $candidates.Add([pscustomobject]@{
                        RootPath        = $accessPath
                        DiskNumber      = $partition.DiskNumber
                        PartitionNumber = $partition.PartitionNumber
                        PartitionStableId = $partition.StableId
                        DiskStableId = if ($disks.Count -eq 1) { $disks[0].StableId } else { $null }
                    })
            }
        }
    }

    $seen = New-Object 'System.Collections.Generic.HashSet[string]' `
        ([StringComparer]::OrdinalIgnoreCase)

    foreach ($candidate in $candidates) {
        if ([string]::IsNullOrWhiteSpace($candidate.RootPath)) {
            continue
        }

        if (-not $seen.Add([string]$candidate.RootPath)) {
            continue
        }

        try {
            $windowsPath = Join-Path $candidate.RootPath 'Windows'
            $configPath = Join-Path $windowsPath 'System32\Config'
            $systemHivePath = Join-Path $configPath 'SYSTEM'
            $softwareHivePath = Join-Path $configPath 'SOFTWARE'

            if (-not (Test-Path -LiteralPath $windowsPath -PathType Container)) {
                continue
            }

            if (-not (Test-Path -LiteralPath $systemHivePath -PathType Leaf)) {
                continue
            }

            [pscustomobject]@{
                RootPath         = [string]$candidate.RootPath
                WindowsPath      = $windowsPath
                DiskNumber       = $candidate.DiskNumber
                PartitionNumber  = $candidate.PartitionNumber
                PartitionStableId = $candidate.PartitionStableId
                DiskStableId = $candidate.DiskStableId
                SystemHivePath   = $systemHivePath
                HasSoftwareHive  = Test-Path `
                    -LiteralPath $softwareHivePath `
                    -PathType Leaf
            }
        }
        catch {
            Write-Verbose `
                "Unable to inspect Windows candidate '$($candidate.RootPath)': $($_.Exception.Message)"
        }
    }
}


function Get-RecoveryImageFile {
    <#
    .SYNOPSIS
    Discovers native Windows image files beneath explicitly supplied roots.

    .DESCRIPTION
    Finds WIM, ESD, and split-WIM files. Search roots are always explicit so
    image discovery never implies a source or target selection.

    .PARAMETER SearchRoot
    One or more existing directories or image files to inspect.

    .PARAMETER Recurse
    Searches beneath supplied directories. Reparse-point traversal behavior is
    controlled by the host filesystem provider.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string[]]$SearchRoot,

        [switch]$Recurse
    )

    $supportedExtensions = @{
        '.wim' = 'WIM'
        '.esd' = 'ESD'
        '.swm' = 'SplitWIM'
    }
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' `
        ([StringComparer]::OrdinalIgnoreCase)

    foreach ($root in $SearchRoot) {
        if (-not (Test-Path -LiteralPath $root)) {
            Write-Warning "Image search root does not exist: $root"
            continue
        }

        $rootItem = Get-Item -LiteralPath $root -ErrorAction Stop
        if ($rootItem.PSIsContainer) {
            $parameters = @{
                LiteralPath = $rootItem.FullName
                File        = $true
                ErrorAction = 'SilentlyContinue'
            }
            if ($Recurse) {
                $parameters.Recurse = $true
            }

            $items = @(Get-ChildItem @parameters)
        }
        else {
            $items = @($rootItem)
        }

        foreach ($item in $items) {
            $extension = [string]$item.Extension
            if (-not $supportedExtensions.ContainsKey($extension)) {
                continue
            }

            if (-not $seen.Add([string]$item.FullName)) {
                continue
            }

            [pscustomobject]@{
                Path             = [string]$item.FullName
                Name             = [string]$item.Name
                ImageType        = $supportedExtensions[$extension]
                SizeBytes        = [UInt64]$item.Length
                LastWriteTimeUtc = $item.LastWriteTimeUtc
            }
        }
    }
}


function Get-RecoveryStorageInventory {
    <#
    .SYNOPSIS
    Returns a point-in-time read-only disk and partition inventory.
    #>
    [CmdletBinding()]
    param()

    return [pscustomobject]@{
        DetectedAtUtc            = [DateTime]::UtcNow
        StorageCmdletsAvailable  = (
            (Test-RecoveryStorageCommand -Name 'Get-Disk') -and
            (Test-RecoveryStorageCommand -Name 'Get-Partition')
        )
        Disks                    = @(Get-RecoveryDisk)
        Partitions               = @(Get-RecoveryPartition)
    }
}


function Initialize-RecoveryStorage {
    <#
    .SYNOPSIS
    Performs the initial read-only storage inventory.
    #>
    [CmdletBinding()]
    param()

    return Get-RecoveryStorageInventory
}


Export-ModuleMember -Function @(
    'Get-RecoveryDisk'
    'Get-RecoveryImageFile'
    'Get-RecoveryPartition'
    'Get-RecoveryStorageInventory'
    'Get-RecoveryWindowsInstallation'
    'Initialize-RecoveryStorage'
)
