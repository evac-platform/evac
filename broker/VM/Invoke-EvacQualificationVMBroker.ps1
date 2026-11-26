#requires -Version 5.1

<#
.SYNOPSIS
Processes allowlisted Hyper-V qualification-VM requests from a protected queue as SYSTEM.

.DESCRIPTION
This script is installed at C:\ProgramData\EvacQualificationVM and invoked by
a scheduled task with a fixed command line. It never accepts a command, script
path, or request path as an argument. Requests are claimed into a SYSTEM-only
directory before they are parsed. Every Hyper-V and WMI call in this script is
hardcoded to the single fixed virtual machine named below; no request property
can select a different VM.
#>

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$BrokerVersion = '1.0.4'
$VMName = 'EVAC-Scout-Qualification'
$BrokerRoot = 'C:\ProgramData\EvacQualificationVM'
$QueueRoot = Join-Path $BrokerRoot 'Queue'
$ProcessingRoot = Join-Path $BrokerRoot 'Processing'
$ResultRoot = Join-Path $BrokerRoot 'Results'
$LogRoot = Join-Path $BrokerRoot 'Logs'
$LogDiskRoot = Join-Path $BrokerRoot 'LogDisks'
$ExportedLogRoot = Join-Path $BrokerRoot 'ExportedLogs'
$LogFile = Join-Path $LogRoot 'broker.log'
$script:ActiveRequestId = '-'

# Read-only ISO source roots. The qualification VM only ever boots a WIM built
# by this repository, never an arbitrary path.
$AllowedIsoRoots = @(
    'C:\Dev\winpe-recovery-platform',
    'C:\WinPE-Recovery-Integration',
    'C:\DISM-Readiness-Test'
)

$AllowedOperations = @(
    'Get-VM',
    'Get-VMDvdDrive',
    'Get-VMHardDiskDrive',
    'Get-VMFirmware',
    'Get-QualificationLogDisk',
    'Export-QualificationLogFiles',
    'Set-VMDvdDrive',
    'Set-VMFirmware',
    'Start-VM',
    'Start-VMFromDvd',
    'Stop-VM',
    'Restart-VM',
    'New-VHD',
    'Add-VMHardDiskDrive',
    'Remove-VMHardDiskDrive',
    'Remove-LogDiskFile',
    'Mount-VHD',
    'Dismount-VHD',
    'Get-MountedVhdVolume',
    'Get-VhdLogListing',
    'Get-VhdLogContent',
    'Copy-VhdLogFile',
    'Checkpoint-VM',
    'Get-VMSnapshot',
    'Restore-VMSnapshot',
    'Get-VMConsoleScreenshot',
    'Send-VMKeyboardText',
    'Send-VMKeyboardKey',
    'Send-VMCtrlAltDel'
)

# Property allowlist per operation; every operation implicitly allows Id,
# Operation, and CreatedAt on top of the properties listed here.
$OperationRequestProperties = @{
    'Get-VM' = @()
    'Get-VMDvdDrive' = @()
    'Get-VMHardDiskDrive' = @()
    'Get-VMFirmware' = @()
    'Get-QualificationLogDisk' = @()
    'Export-QualificationLogFiles' = @()
    'Set-VMDvdDrive' = @('IsoPath')
    'Set-VMFirmware' = @()
    'Start-VM' = @()
    'Start-VMFromDvd' = @()
    'Stop-VM' = @()
    'Restart-VM' = @()
    'New-VHD' = @('FileName', 'SizeBytes')
    'Add-VMHardDiskDrive' = @('FileName')
    'Remove-VMHardDiskDrive' = @('FileName')
    'Remove-LogDiskFile' = @('FileName')
    'Mount-VHD' = @('FileName')
    'Dismount-VHD' = @('FileName')
    'Get-MountedVhdVolume' = @('FileName')
    'Get-VhdLogListing' = @('FileName', 'RelativePath')
    'Get-VhdLogContent' = @('FileName', 'RelativePath')
    'Copy-VhdLogFile' = @('FileName', 'RelativePath')
    'Checkpoint-VM' = @('SnapshotName')
    'Get-VMSnapshot' = @()
    'Restore-VMSnapshot' = @('SnapshotName')
    'Get-VMConsoleScreenshot' = @()
    'Send-VMKeyboardText' = @('Text')
    'Send-VMKeyboardKey' = @('KeyName')
    'Send-VMCtrlAltDel' = @()
}

$AllowedRequestProperties = @(
    'Id', 'Operation', 'CreatedAt', 'IsoPath', 'FileName', 'SizeBytes',
    'RelativePath', 'SnapshotName', 'Text', 'KeyName'
)

$AllowedKeyNames = [ordered]@{
    ENTER = 0x0D
    TAB = 0x09
    ESCAPE = 0x1B
    SPACE = 0x20
    BACKSPACE = 0x08
    DELETE = 0x2E
    UP = 0x26
    DOWN = 0x28
    LEFT = 0x25
    RIGHT = 0x27
    HOME = 0x24
    END = 0x23
    PAGEUP = 0x21
    PAGEDOWN = 0x22
    F1 = 0x70
    F2 = 0x71
    F3 = 0x72
    F4 = 0x73
    F5 = 0x74
    F6 = 0x75
    F7 = 0x76
    F8 = 0x77
    F9 = 0x78
    F10 = 0x79
}


# Imported before any function below is defined: several parameter blocks
# reference [Microsoft.HyperV.PowerShell.VMState], which PowerShell resolves
# when the function is defined, not when it is later called.
Import-Module Hyper-V -ErrorAction Stop

function Write-BrokerLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Message,

        [ValidateSet('INFO', 'WARN', 'ERROR')]
        [string]$Level = 'INFO'
    )

    $timestamp = [DateTime]::UtcNow.ToString('o')
    $singleLine = $Message -replace '[\r\n]+', ' '
    Add-Content -LiteralPath $LogFile -Encoding UTF8 -Value (
        '[{0}] [{1}] [{2}] {3}' -f $timestamp, $Level, $script:ActiveRequestId, $singleLine
    )
}

function ConvertTo-NormalizedLocalPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    if ([string]::IsNullOrWhiteSpace($Path)) {
        throw 'A required path is empty.'
    }

    if ($Path.Length -gt 240) {
        throw 'Paths longer than 240 characters are not accepted by this broker.'
    }

    if ($Path -match '[\x00-\x1f]' -or $Path.IndexOfAny([IO.Path]::GetInvalidPathChars()) -ge 0) {
        throw 'The path contains invalid or control characters.'
    }

    if ($Path -notmatch '^[A-Za-z]:\\') {
        throw 'Only absolute, drive-letter local paths are allowed. UNC and provider paths are rejected.'
    }

    if ($Path.Substring(2).Contains(':')) {
        throw 'NTFS alternate data stream paths are not allowed.'
    }

    foreach ($segment in ($Path.Substring(3) -split '\\')) {
        if ($segment.EndsWith('.') -or $segment.EndsWith(' ')) {
            throw 'Path segments ending in a dot or space are not allowed.'
        }
    }

    $fullPath = [IO.Path]::GetFullPath($Path)
    $volumeRoot = [IO.Path]::GetPathRoot($fullPath)
    if (-not $fullPath.Equals($volumeRoot, [StringComparison]::OrdinalIgnoreCase)) {
        $fullPath = $fullPath.TrimEnd('\')
    }

    return $fullPath
}

function Test-IsPathWithinRoot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [string]$Root,

        [switch]$AllowRootItself
    )

    $normalizedRoot = ConvertTo-NormalizedLocalPath -Path $Root

    if ($Path.Equals($normalizedRoot, [StringComparison]::OrdinalIgnoreCase)) {
        return [bool]$AllowRootItself
    }

    $rootWithSeparator = $normalizedRoot
    if (-not $rootWithSeparator.EndsWith('\')) {
        $rootWithSeparator += '\'
    }

    return $Path.StartsWith($rootWithSeparator, [StringComparison]::OrdinalIgnoreCase)
}

function Assert-NoExistingReparsePoint {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $current = $Path
    $volumeRoot = [IO.Path]::GetPathRoot($Path)

    while ($true) {
        if (Test-Path -LiteralPath $current) {
            $item = Get-Item -LiteralPath $current -Force
            if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw "Reparse points and junctions are not allowed in broker paths: $current"
            }
        }

        if ($current.Equals($volumeRoot, [StringComparison]::OrdinalIgnoreCase)) {
            break
        }

        $parent = [IO.Directory]::GetParent($current)
        if ($null -eq $parent) {
            throw "Could not validate the path ancestry: $Path"
        }

        $current = $parent.FullName
    }
}

function Resolve-AllowlistedIsoPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $fullPath = ConvertTo-NormalizedLocalPath -Path $Path
    $isAllowed = $false
    foreach ($root in $AllowedIsoRoots) {
        if (Test-IsPathWithinRoot -Path $fullPath -Root $root) {
            $isAllowed = $true
            break
        }
    }
    if (-not $isAllowed) {
        throw "ISO path is outside the broker allowlist: $fullPath"
    }

    if (-not [IO.Path]::GetExtension($fullPath).Equals('.iso', [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Only .iso files are accepted.'
    }
    if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
        throw "ISO file not found: $fullPath"
    }

    Assert-NoExistingReparsePoint -Path $fullPath
    return $fullPath
}

function Resolve-LogDiskFileName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$FileName,

        [switch]$MustExist
    )

    if ($FileName -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,119}\.vhdx$') {
        throw 'FileName must be a bare *.vhdx filename with no path separators.'
    }

    $fullPath = Join-Path $LogDiskRoot $FileName
    if (-not (Test-IsPathWithinRoot -Path (ConvertTo-NormalizedLocalPath -Path $fullPath) -Root $LogDiskRoot)) {
        throw "Resolved log disk path escaped the broker's log disk root: $fullPath"
    }

    if ($MustExist -and -not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
        throw "Log disk file not found: $fullPath"
    }

    if (Test-Path -LiteralPath $fullPath) {
        Assert-NoExistingReparsePoint -Path $fullPath
    }

    return $fullPath
}

function Resolve-VolumeRelativePath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$VolumeRoot,

        [string]$RelativePath = ''
    )

    if ([string]::IsNullOrWhiteSpace($RelativePath)) {
        $RelativePath = ''
    }
    if ($RelativePath.Length -gt 260) {
        throw 'RelativePath is too long.'
    }
    if ($RelativePath -match '[\x00-\x1f]' -or $RelativePath.IndexOfAny([IO.Path]::GetInvalidPathChars()) -ge 0) {
        throw 'RelativePath contains invalid or control characters.'
    }
    if ($RelativePath.StartsWith('\') -or $RelativePath.StartsWith('/') -or $RelativePath -match '^[A-Za-z]:' ) {
        throw 'RelativePath must be relative to the mounted volume root.'
    }
    if ($RelativePath.Contains(':')) {
        throw 'NTFS alternate data stream paths are not allowed.'
    }
    foreach ($segment in ($RelativePath -split '[\\/]')) {
        if ($segment -eq '..') {
            throw 'RelativePath must not contain parent-directory segments.'
        }
    }

    $normalizedRoot = $VolumeRoot.TrimEnd('\')
    $combined = if ($RelativePath -eq '') { $normalizedRoot } else { Join-Path $normalizedRoot $RelativePath }
    $fullPath = [IO.Path]::GetFullPath($combined)

    if (-not $fullPath.Equals($normalizedRoot, [StringComparison]::OrdinalIgnoreCase) -and
            -not $fullPath.StartsWith(($normalizedRoot + '\'), [StringComparison]::OrdinalIgnoreCase)) {
        throw "RelativePath escaped the mounted volume: $RelativePath"
    }

    Assert-NoExistingReparsePoint -Path $fullPath
    return $fullPath
}

function Get-RequiredRequestString {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [psobject]$Request,

        [Parameter(Mandatory)]
        [string]$Name
    )

    $property = $Request.PSObject.Properties[$Name]
    if ($null -eq $property -or [string]::IsNullOrWhiteSpace([string]$property.Value)) {
        throw "Request property '$Name' is required."
    }

    return [string]$property.Value
}

function Get-OptionalRequestString {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [psobject]$Request,

        [Parameter(Mandatory)]
        [string]$Name,

        [string]$Default = ''
    )

    $property = $Request.PSObject.Properties[$Name]
    if ($null -eq $property -or $null -eq $property.Value) {
        return $Default
    }
    return [string]$property.Value
}

function Assert-RequestShape {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [psobject]$Request,

        [Parameter(Mandatory)]
        [string]$FileRequestId
    )

    foreach ($property in $Request.PSObject.Properties) {
        if ($property.Name -notin $AllowedRequestProperties) {
            throw "Unexpected request property: $($property.Name)"
        }
    }

    $bodyRequestId = Get-RequiredRequestString -Request $Request -Name 'Id'
    $parsedId = [guid]::Empty
    if (-not [guid]::TryParseExact($bodyRequestId, 'D', [ref]$parsedId)) {
        throw 'Request Id is not a canonical GUID.'
    }
    if (-not $parsedId.ToString('D').Equals($FileRequestId, [StringComparison]::OrdinalIgnoreCase)) {
        throw 'The request Id does not match its queue filename.'
    }

    $operation = Get-RequiredRequestString -Request $Request -Name 'Operation'
    if ($operation -notin $AllowedOperations) {
        throw "Operation is not approved: $operation"
    }

    $allowedExtras = @('Id', 'Operation', 'CreatedAt') + $OperationRequestProperties[$operation]
    foreach ($property in $Request.PSObject.Properties) {
        if ($property.Name -notin $allowedExtras) {
            throw "Operation '$operation' does not accept request property: $($property.Name)"
        }
    }

    $createdAtText = Get-RequiredRequestString -Request $Request -Name 'CreatedAt'
    $createdAt = [DateTimeOffset]::MinValue
    if (-not [DateTimeOffset]::TryParse(
        $createdAtText,
        [Globalization.CultureInfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::RoundtripKind,
        [ref]$createdAt
    )) {
        throw 'CreatedAt must be an ISO 8601 timestamp.'
    }

    $now = [DateTimeOffset]::UtcNow
    if ($createdAt -lt $now.AddDays(-1) -or $createdAt -gt $now.AddMinutes(5)) {
        throw 'Request timestamp is outside the accepted window.'
    }

    return $operation
}

function Get-QualificationVM {
    [CmdletBinding()]
    param()

    $vm = @(Get-VM -Name $VMName -ErrorAction Stop)
    if ($vm.Count -ne 1) {
        throw "Expected exactly one virtual machine named '$VMName'; found $($vm.Count)."
    }
    return $vm[0]
}

function Assert-QualificationVMState {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [Microsoft.HyperV.PowerShell.VMState]$RequiredState
    )

    $vm = Get-QualificationVM
    if ($vm.State -ne $RequiredState) {
        throw "Virtual machine '$VMName' must be $RequiredState for this operation; current state is $($vm.State)."
    }
    return $vm
}

function ConvertTo-VMSummary {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [psobject]$VM
    )

    return [ordered]@{
        Name = $VM.Name
        State = [string]$VM.State
        Status = $VM.Status
        Generation = $VM.Generation
        Version = $VM.Version
        Uptime = $VM.Uptime.ToString()
        MemoryAssignedBytes = [int64]$VM.MemoryAssigned
        ProcessorCount = $VM.ProcessorCount
        Heartbeat = [string]$VM.Heartbeat
    }
}

function ConvertTo-VMDvdDriveSummary {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Drives
    )

    return @(
        foreach ($drive in $Drives) {
            [ordered]@{
                ControllerNumber = $drive.ControllerNumber
                ControllerLocation = $drive.ControllerLocation
                Path = $drive.Path
                DvdMediaType = [string]$drive.DvdMediaType
            }
        }
    )
}

function ConvertTo-VMHardDiskDriveSummary {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Drives
    )

    return @(
        foreach ($drive in $Drives) {
            [ordered]@{
                ControllerType = [string]$drive.ControllerType
                ControllerNumber = $drive.ControllerNumber
                ControllerLocation = $drive.ControllerLocation
                Path = $drive.Path
            }
        }
    )
}

function Get-QualificationVMSingleDvdDrive {
    [CmdletBinding()]
    param()

    $drives = @(Get-VMDvdDrive -VMName $VMName -ErrorAction Stop)
    if ($drives.Count -ne 1) {
        throw "Expected exactly one DVD drive on '$VMName'; found $($drives.Count). Provision the VM with one fixed DVD drive out of band."
    }
    return $drives[0]
}

function Get-QualificationVMLogDiskDrive {
    [CmdletBinding()]
    param()

    $drives = @(Get-VMHardDiskDrive -VMName $VMName -ControllerType SCSI `
        -ControllerNumber 0 -ErrorAction Stop | Where-Object {
            [int]$_.ControllerLocation -eq 2
        })
    if ($drives.Count -ne 1 -or [string]::IsNullOrWhiteSpace([string]$drives[0].Path)) {
        throw "Expected exactly one path-backed qualification log disk at SCSI 0:2; found $($drives.Count)."
    }
    $fullPath = ConvertTo-NormalizedLocalPath -Path ([string]$drives[0].Path)
    if (-not [IO.Path]::GetExtension($fullPath).Equals('.vhdx', [StringComparison]::OrdinalIgnoreCase) -or
            -not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
        throw "The qualification log disk at SCSI 0:2 is not an existing VHDX: $fullPath"
    }
    Assert-NoExistingReparsePoint -Path $fullPath
    return [pscustomobject]@{ Drive = $drives[0]; Path = $fullPath }
}

function Get-NextFreeScsiLocation {
    [CmdletBinding()]
    param()

    $used = @(Get-VMHardDiskDrive -VMName $VMName -ControllerType SCSI -ControllerNumber 0 -ErrorAction Stop |
        ForEach-Object { [int]$_.ControllerLocation })
    for ($location = 1; $location -lt 64; $location++) {
        if ($location -notin $used) {
            return $location
        }
    }
    throw "No free SCSI controller location was found on '$VMName'."
}

function Get-MountedVolumeRootForLogDisk {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$FullPath
    )

    $vhd = Get-VHD -Path $FullPath -ErrorAction Stop
    if (-not $vhd.Attached -or $null -eq $vhd.DiskNumber) {
        throw "Log disk is not currently mounted: $FullPath"
    }

    $partitions = @(Get-Partition -DiskNumber $vhd.DiskNumber -ErrorAction Stop |
        Where-Object { [string]$_.DriveLetter -match '^[A-Za-z]$' })
    if ($partitions.Count -ne 1) {
        throw "Expected exactly one lettered partition on the mounted log disk; found $($partitions.Count)."
    }

    $driveLetter = $partitions[0].DriveLetter
    return "${driveLetter}:\"
}

function Assert-LogDiskNotAttachedToVM {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$FullPath
    )

    $attached = @(Get-VMHardDiskDrive -VMName $VMName -ErrorAction Stop |
        Where-Object { $_.Path -and (ConvertTo-NormalizedLocalPath -Path $_.Path).Equals(
                (ConvertTo-NormalizedLocalPath -Path $FullPath), [StringComparison]::OrdinalIgnoreCase) })
    if ($attached.Count -gt 0) {
        throw "Log disk is still attached to '$VMName'; remove it with Remove-VMHardDiskDrive first: $FullPath"
    }
}

function Get-QualificationVMKeyboard {
    [CmdletBinding()]
    param()

    $computerSystem = Get-CimInstance -Namespace 'root\virtualization\v2' -ClassName 'Msvm_ComputerSystem' `
        -Filter "ElementName = '$VMName'" -ErrorAction Stop
    $computerSystem = @($computerSystem)
    if ($computerSystem.Count -ne 1) {
        throw "Expected exactly one Msvm_ComputerSystem named '$VMName'; found $($computerSystem.Count)."
    }

    $keyboard = Get-CimAssociatedInstance -InputObject $computerSystem[0] -ResultClassName 'Msvm_Keyboard' -ErrorAction Stop
    $keyboard = @($keyboard)
    if ($keyboard.Count -ne 1) {
        throw "Expected exactly one Msvm_Keyboard association for '$VMName'; found $($keyboard.Count)."
    }
    return $keyboard[0]
}

function Wait-CimJobResult {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [object]$InvokeResult,

        [int]$TimeoutSeconds = 60
    )

    $returnValue = [uint32]$InvokeResult.ReturnValue
    if ($returnValue -eq 0) {
        return
    }
    if ($returnValue -ne 4096) {
        throw "WMI method call failed with ReturnValue $returnValue."
    }

    $jobPath = $InvokeResult.Job
    if ($null -eq $jobPath) {
        throw 'WMI method reported a started job but returned no job reference.'
    }

    $stopwatch = [Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        $job = Get-CimInstance -CimInstance $jobPath -ErrorAction Stop
        $jobState = [uint16]$job.JobState
        if ($jobState -eq 7) {
            return
        }
        if ($jobState -in @(8, 9, 10)) {
            throw "WMI job failed: ErrorCode=$($job.ErrorCode) ErrorDescription=$($job.ErrorDescription)"
        }
        if ($stopwatch.Elapsed.TotalSeconds -ge $TimeoutSeconds) {
            throw "WMI job timed out after $TimeoutSeconds seconds."
        }
        Start-Sleep -Milliseconds 250
    }
}

function Get-QualificationVMConsoleThumbnail {
    [CmdletBinding()]
    param()

    $namespace = 'root\virtualization\v2'
    $managementService = @(Get-CimInstance -Namespace $namespace -ClassName 'Msvm_VirtualSystemManagementService' -ErrorAction Stop)
    if ($managementService.Count -ne 1) {
        throw "Expected exactly one Msvm_VirtualSystemManagementService instance; found $($managementService.Count)."
    }

    $computerSystem = @(Get-CimInstance -Namespace $namespace -ClassName 'Msvm_ComputerSystem' `
        -Filter "ElementName = '$VMName'" -ErrorAction Stop)
    if ($computerSystem.Count -ne 1) {
        throw "Expected exactly one Msvm_ComputerSystem named '$VMName'; found $($computerSystem.Count)."
    }

    $videoHead = @(Get-CimAssociatedInstance -InputObject $computerSystem[0] -ResultClassName 'Msvm_VideoHead' -ErrorAction SilentlyContinue)
    $width = 1024
    $height = 768
    if ($videoHead.Count -ge 1 -and
            [int]$videoHead[0].CurrentHorizontalResolution -gt 0 -and
            [int]$videoHead[0].CurrentVerticalResolution -gt 0) {
        $width = [int]$videoHead[0].CurrentHorizontalResolution
        $height = [int]$videoHead[0].CurrentVerticalResolution
    }
    # Bound the request regardless of what the guest reports, and force even
    # dimensions so a 16bpp row never needs sub-byte padding.
    if ($width % 2 -ne 0) { $width-- }
    if ($height % 2 -ne 0) { $height-- }
    $width = [Math]::Min([Math]::Max($width, 2), 1920)
    $height = [Math]::Min([Math]::Max($height, 2), 1200)

    $systemId = [string]$computerSystem[0].Name
    if ($systemId -notmatch '^[0-9a-fA-F-]{36}$') {
        throw "The virtual machine returned an invalid system identifier: $systemId"
    }
    $settingData = @(Get-CimInstance -Namespace $namespace `
        -ClassName 'Msvm_VirtualSystemSettingData' `
        -Filter "VirtualSystemIdentifier = '$systemId'" `
        -ErrorAction Stop | Where-Object {
            $_.VirtualSystemType -eq 'Microsoft:Hyper-V:System:Realized'
        })
    if ($settingData.Count -ne 1) {
        throw "Expected one current virtual system setting for '$VMName'; found $($settingData.Count)."
    }

    $result = Invoke-CimMethod -InputObject $managementService[0] -MethodName 'GetVirtualSystemThumbnailImage' -Arguments @{
        TargetSystem = $settingData[0]
        WidthPixels = [uint16]$width
        HeightPixels = [uint16]$height
    } -ErrorAction Stop

    Wait-CimJobResult -InvokeResult $result
    $imageData = [byte[]]$result.ImageData
    if ($null -eq $imageData -or $imageData.Length -lt ($width * $height * 2)) {
        throw 'The console thumbnail returned fewer bytes than the requested resolution requires.'
    }

    return [pscustomobject]@{
        Width = $width
        Height = $height
        ImageData = $imageData
    }
}

function ConvertTo-Rgb565PngBase64 {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [int]$Width,

        [Parameter(Mandatory)]
        [int]$Height,

        [Parameter(Mandatory)]
        [byte[]]$ImageData
    )

    Add-Type -AssemblyName System.Drawing -ErrorAction Stop

    $bitmap = New-Object Drawing.Bitmap($Width, $Height, [Drawing.Imaging.PixelFormat]::Format16bppRgb565)
    $bitmapData = $null
    try {
        $rect = New-Object Drawing.Rectangle(0, 0, $Width, $Height)
        $bitmapData = $bitmap.LockBits($rect, [Drawing.Imaging.ImageLockMode]::WriteOnly, [Drawing.Imaging.PixelFormat]::Format16bppRgb565)
        $rowBytes = $Width * 2
        for ($row = 0; $row -lt $Height; $row++) {
            $sourceOffset = $row * $rowBytes
            $destination = [IntPtr]::Add($bitmapData.Scan0, $row * $bitmapData.Stride)
            [Runtime.InteropServices.Marshal]::Copy($ImageData, $sourceOffset, $destination, $rowBytes)
        }
    }
    finally {
        if ($bitmapData) {
            $bitmap.UnlockBits($bitmapData)
        }
    }

    $memoryStream = New-Object IO.MemoryStream
    try {
        $bitmap.Save($memoryStream, [Drawing.Imaging.ImageFormat]::Png)
        return [Convert]::ToBase64String($memoryStream.ToArray())
    }
    finally {
        $memoryStream.Dispose()
        $bitmap.Dispose()
    }
}

function Write-ResultFile {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$RequestId,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Result
    )

    $resultPath = Join-Path $ResultRoot "$RequestId.result.json"
    if (Test-Path -LiteralPath $resultPath) {
        throw "A result already exists for request $RequestId; refusing to overwrite it."
    }

    $temporaryPath = Join-Path $ResultRoot ('.{0}.{1}.tmp' -f $RequestId, [guid]::NewGuid().ToString('N'))
    $json = $Result | ConvertTo-Json -Depth 12
    $utf8WithoutBom = New-Object Text.UTF8Encoding($false)

    try {
        [IO.File]::WriteAllText($temporaryPath, $json, $utf8WithoutBom)
        [IO.File]::Move($temporaryPath, $resultPath)
    }
    finally {
        if (Test-Path -LiteralPath $temporaryPath) {
            Remove-Item -LiteralPath $temporaryPath -Force -ErrorAction SilentlyContinue
        }
    }

    Write-BrokerLog -Message "Result written: $resultPath"
}

function Clear-StaleBrokerFile {
    [CmdletBinding(SupportsShouldProcess)]
    param()

    $resultCutoff = [DateTime]::UtcNow.AddDays(-14)
    Get-ChildItem -LiteralPath $ResultRoot -File -Force -ErrorAction SilentlyContinue |
        Where-Object {
            $_.LastWriteTimeUtc -lt $resultCutoff -and
            ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0
        } |
        ForEach-Object {
            if ($PSCmdlet.ShouldProcess($_.FullName, 'Remove stale broker file')) {
                Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
            }
        }

    $temporaryCutoff = [DateTime]::UtcNow.AddDays(-1)
    foreach ($directory in @($QueueRoot, $ProcessingRoot)) {
        Get-ChildItem -LiteralPath $directory -File -Force -ErrorAction SilentlyContinue |
            Where-Object {
                $_.LastWriteTimeUtc -lt $temporaryCutoff -and
                ($_.Name -like '*.tmp' -or $_.Name -like '*.processing.json') -and
                ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0
            } |
            ForEach-Object {
                if ($PSCmdlet.ShouldProcess($_.FullName, 'Remove stale broker file')) {
                    Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
                }
            }
    }

    # Exported logs are qualification evidence. Never delete them as routine
    # queue maintenance; the technician manages their retention explicitly.
}

function Protect-ClaimedRequest {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Path
    )

    $systemSid = New-Object Security.Principal.SecurityIdentifier('S-1-5-18')
    $administratorsSid = New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')
    $acl = New-Object Security.AccessControl.FileSecurity
    $acl.SetAccessRuleProtection($true, $false)
    $acl.SetOwner($systemSid)

    foreach ($sid in @($systemSid, $administratorsSid)) {
        $rule = New-Object Security.AccessControl.FileSystemAccessRule(
            $sid,
            [Security.AccessControl.FileSystemRights]::FullControl,
            [Security.AccessControl.AccessControlType]::Allow
        )
        [void]$acl.AddAccessRule($rule)
    }

    Set-Acl -LiteralPath $Path -AclObject $acl
}

foreach ($requiredDirectory in @($BrokerRoot, $QueueRoot, $ProcessingRoot, $ResultRoot, $LogRoot, $LogDiskRoot, $ExportedLogRoot)) {
    if (-not (Test-Path -LiteralPath $requiredDirectory -PathType Container)) {
        throw "Broker directory is missing. Re-run the installer: $requiredDirectory"
    }

    $directoryItem = Get-Item -LiteralPath $requiredDirectory -Force
    if (($directoryItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "Broker directories cannot be reparse points: $requiredDirectory"
    }
}

Clear-StaleBrokerFile
Write-BrokerLog -Message "Broker $BrokerVersion started for VM '$VMName'."

while ($true) {
    $candidate = Get-ChildItem -LiteralPath $QueueRoot -Filter '*.request.json' -File -Force |
        Where-Object { ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0 } |
        Sort-Object CreationTimeUtc, Name |
        Select-Object -First 1

    if ($null -eq $candidate) {
        break
    }

    $script:ActiveRequestId = '-'
    $claimedPath = $null
    $requestId = $null
    $operation = $null
    $startedAt = [DateTimeOffset]::UtcNow

    if ($candidate.Name -notmatch '^(?<id>[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})\.request\.json$') {
        Write-BrokerLog -Level 'WARN' -Message "Discarding a request with an invalid filename: $($candidate.Name)"
        Remove-Item -LiteralPath $candidate.FullName -Force -ErrorAction SilentlyContinue
        continue
    }

    $requestId = $Matches['id'].ToLowerInvariant()
    $script:ActiveRequestId = $requestId
    $claimedName = '{0}.{1}.processing.json' -f $requestId, [guid]::NewGuid().ToString('N')
    $claimedPath = Join-Path $ProcessingRoot $claimedName

    try {
        if (Test-Path -LiteralPath (Join-Path $ResultRoot "$requestId.result.json")) {
            throw "A result already exists for request $requestId; possible replay rejected."
        }

        Move-Item -LiteralPath $candidate.FullName -Destination $claimedPath -ErrorAction Stop
        Protect-ClaimedRequest -Path $claimedPath

        $claimedItem = Get-Item -LiteralPath $claimedPath -Force
        if ($claimedItem.Length -gt 65536) {
            throw 'Request file exceeds the 64 KiB size limit.'
        }

        $requestText = [IO.File]::ReadAllText($claimedPath, [Text.Encoding]::UTF8)
        $request = $requestText | ConvertFrom-Json -ErrorAction Stop
        $operation = Assert-RequestShape -Request $request -FileRequestId $requestId
        Write-BrokerLog -Message "Processing operation: $operation"

        $outputLines = New-Object 'Collections.Generic.List[string]'
        $operationData = $null

        switch ($operation) {
            'Get-VM' {
                $vm = Get-QualificationVM
                $operationData = ConvertTo-VMSummary -VM $vm
                $outputLines.Add("VM '$VMName' is $($vm.State).")
            }

            'Get-VMDvdDrive' {
                $drives = @(Get-VMDvdDrive -VMName $VMName -ErrorAction Stop)
                $operationData = ConvertTo-VMDvdDriveSummary -Drives $drives
                $outputLines.Add("$($drives.Count) DVD drive(s) on '$VMName'.")
            }

            'Get-VMHardDiskDrive' {
                $drives = @(Get-VMHardDiskDrive -VMName $VMName -ErrorAction Stop)
                $operationData = ConvertTo-VMHardDiskDriveSummary -Drives $drives
                $outputLines.Add("$($drives.Count) hard disk drive(s) on '$VMName'.")
            }

            'Get-VMFirmware' {
                $firmware = Get-VMFirmware -VMName $VMName -ErrorAction Stop
                $operationData = [ordered]@{
                    BootOrder = @($firmware.BootOrder | ForEach-Object { [string]$_.BootType })
                    SecureBoot = [string]$firmware.SecureBoot
                    SecureBootTemplate = [string]$firmware.SecureBootTemplate
                }
                $outputLines.Add("SecureBoot=$($firmware.SecureBoot)")
            }

            'Get-QualificationLogDisk' {
                $logDisk = Get-QualificationVMLogDiskDrive
                $vhd = Get-VHD -Path $logDisk.Path -ErrorAction Stop
                $operationData = [ordered]@{
                    ControllerType = 'SCSI'
                    ControllerNumber = 0
                    ControllerLocation = 2
                    Path = $logDisk.Path
                    VhdType = [string]$vhd.VhdType
                    SizeBytes = [int64]$vhd.Size
                    FileSizeBytes = [int64]$vhd.FileSize
                }
                $outputLines.Add("Qualification log disk is attached at SCSI 0:2: $($logDisk.Path)")
            }

            'Export-QualificationLogFiles' {
                Assert-QualificationVMState -RequiredState ([Microsoft.HyperV.PowerShell.VMState]::Off) | Out-Null
                $logDisk = Get-QualificationVMLogDiskDrive
                $removed = $false
                $mounted = $false
                $exported = New-Object 'Collections.Generic.List[object]'
                try {
                    Remove-VMHardDiskDrive -VMHardDiskDrive $logDisk.Drive `
                        -Confirm:$false -ErrorAction Stop
                    $removed = $true
                    Mount-VHD -Path $logDisk.Path -ReadOnly -ErrorAction Stop
                    $mounted = $true
                    $volumeRoot = Get-MountedVolumeRootForLogDisk -FullPath $logDisk.Path
                    $files = @(Get-ChildItem -LiteralPath $volumeRoot -Recurse -File `
                        -Force -ErrorAction Stop | Where-Object {
                            $_.Name -like 'recovery-analytics-*' -or
                            $_.Name -like 'discovery-qualification-*'
                        } | Select-Object -First 100)
                    $totalBytes = [int64]0
                    $destinationDirectory = Join-Path $ExportedLogRoot $requestId
                    [void](New-Item -ItemType Directory -Path $destinationDirectory -Force)
                    foreach ($file in $files) {
                        $totalBytes += [int64]$file.Length
                        if ($totalBytes -gt 67108864) {
                            throw 'Qualification log export exceeds the 64 MiB aggregate limit.'
                        }
                        $name = $file.Name -replace '[^A-Za-z0-9._-]', '_'
                        $destinationPath = Join-Path $destinationDirectory $name
                        Copy-Item -LiteralPath $file.FullName -Destination $destinationPath `
                            -Force -ErrorAction Stop
                        $exported.Add([ordered]@{
                            Name = $file.Name
                            SizeBytes = [int64]$file.Length
                            DestinationPath = $destinationPath
                            Sha256 = (Get-FileHash -LiteralPath $destinationPath `
                                -Algorithm SHA256).Hash.ToLowerInvariant()
                        })
                    }
                    $operationData = [ordered]@{
                        SourcePath = $logDisk.Path
                        ExportDirectory = $destinationDirectory
                        Files = $exported.ToArray()
                    }
                    $outputLines.Add("Exported $($exported.Count) qualification log file(s).")
                }
                finally {
                    try {
                        if ($mounted) {
                            Dismount-VHD -Path $logDisk.Path -ErrorAction Stop
                        }
                    }
                    finally {
                        if ($removed) {
                            Add-VMHardDiskDrive -VMName $VMName -ControllerType SCSI `
                                -ControllerNumber 0 -ControllerLocation 2 `
                                -Path $logDisk.Path -ErrorAction Stop
                        }
                    }
                }
            }

            'Set-VMDvdDrive' {
                Assert-QualificationVMState -RequiredState ([Microsoft.HyperV.PowerShell.VMState]::Off) | Out-Null
                $isoPath = Resolve-AllowlistedIsoPath -Path (
                    Get-RequiredRequestString -Request $request -Name 'IsoPath'
                )
                $dvdDrive = Get-QualificationVMSingleDvdDrive
                Set-VMDvdDrive -VMName $VMName -ControllerNumber $dvdDrive.ControllerNumber `
                    -ControllerLocation $dvdDrive.ControllerLocation -Path $isoPath -ErrorAction Stop
                $operationData = [ordered]@{ Path = $isoPath }
                $outputLines.Add("DVD drive path set to $isoPath")
            }

            'Set-VMFirmware' {
                Assert-QualificationVMState -RequiredState ([Microsoft.HyperV.PowerShell.VMState]::Off) | Out-Null
                $dvdDrive = Get-QualificationVMSingleDvdDrive
                Set-VMFirmware -VMName $VMName -FirstBootDevice $dvdDrive -ErrorAction Stop
                $firmware = Get-VMFirmware -VMName $VMName -ErrorAction Stop
                $operationData = [ordered]@{
                    BootOrder = @($firmware.BootOrder | ForEach-Object { [string]$_.BootType })
                }
                $outputLines.Add('First boot device set to the DVD drive.')
            }

            'Start-VM' {
                Assert-QualificationVMState -RequiredState ([Microsoft.HyperV.PowerShell.VMState]::Off) | Out-Null
                Start-VM -Name $VMName -ErrorAction Stop
                $vm = Get-QualificationVM
                $operationData = ConvertTo-VMSummary -VM $vm
                $outputLines.Add("VM '$VMName' started; state is $($vm.State).")
            }

            'Start-VMFromDvd' {
                Assert-QualificationVMState -RequiredState ([Microsoft.HyperV.PowerShell.VMState]::Off) | Out-Null
                $dvdDrive = Get-QualificationVMSingleDvdDrive
                [void](Resolve-AllowlistedIsoPath -Path ([string]$dvdDrive.Path))
                Set-VMFirmware -VMName $VMName -FirstBootDevice $dvdDrive -ErrorAction Stop

                # Start-VM can return after UEFI's short "press any key" window.
                # Launch it asynchronously and send Space while startup runs.
                $starter = [PowerShell]::Create()
                $handle = $null
                $accepted = 0
                try {
                    [void]$starter.AddScript({
                        param($FixedVMName)
                        Import-Module Hyper-V -ErrorAction Stop
                        Start-VM -Name $FixedVMName -ErrorAction Stop
                    }).AddArgument($VMName)
                    $handle = $starter.BeginInvoke()
                    for ($attempt = 0; $attempt -lt 60; $attempt++) {
                        try {
                            $keyboard = Get-QualificationVMKeyboard
                            $keyResult = Invoke-CimMethod -InputObject $keyboard `
                                -MethodName 'TypeKey' `
                                -Arguments @{ keyCode = [uint32]0x20 } -ErrorAction Stop
                            if ([uint32]$keyResult.ReturnValue -eq 0) {
                                $accepted++
                            }
                        }
                        catch {
                            # The synthetic keyboard can reject input before
                            # firmware starts; continue through the boot window.
                        }
                        Start-Sleep -Milliseconds 200
                    }
                    [void]$starter.EndInvoke($handle)
                }
                finally {
                    $starter.Dispose()
                }
                $vm = Get-QualificationVM
                if ($vm.State -ne [Microsoft.HyperV.PowerShell.VMState]::Running -or
                        $accepted -eq 0) {
                    throw "DVD boot did not reach a running VM with accepted keyboard input; state=$($vm.State), accepted=$accepted."
                }
                $operationData = [ordered]@{
                    State = [string]$vm.State
                    KeyAttempts = 60
                    AcceptedKeys = $accepted
                    DvdPath = [string]$dvdDrive.Path
                }
                $outputLines.Add("Started '$VMName' from DVD and sent $accepted accepted Space keystrokes during boot.")
            }

            'Stop-VM' {
                Stop-VM -Name $VMName -Force -Confirm:$false -ErrorAction Stop
                $vm = Get-QualificationVM
                $operationData = ConvertTo-VMSummary -VM $vm
                $outputLines.Add("VM '$VMName' stopped; state is $($vm.State).")
            }

            'Restart-VM' {
                Assert-QualificationVMState -RequiredState ([Microsoft.HyperV.PowerShell.VMState]::Running) | Out-Null
                Restart-VM -Name $VMName -Force -Confirm:$false -ErrorAction Stop
                $vm = Get-QualificationVM
                $operationData = ConvertTo-VMSummary -VM $vm
                $outputLines.Add("VM '$VMName' restarted; state is $($vm.State).")
            }

            'New-VHD' {
                $fileName = Get-RequiredRequestString -Request $request -Name 'FileName'
                $fullPath = Resolve-LogDiskFileName -FileName $fileName
                if (Test-Path -LiteralPath $fullPath) {
                    throw "Log disk already exists: $fullPath"
                }

                $sizeBytesText = Get-RequiredRequestString -Request $request -Name 'SizeBytes'
                $sizeBytes = 0L
                if (-not [int64]::TryParse($sizeBytesText, [ref]$sizeBytes) -or
                        $sizeBytes -lt 67108864 -or $sizeBytes -gt 34359738368) {
                    throw 'SizeBytes must be an integer between 64 MiB and 32 GiB.'
                }

                New-VHD -Path $fullPath -SizeBytes $sizeBytes -Dynamic -ErrorAction Stop | Out-Null
                Assert-NoExistingReparsePoint -Path $fullPath
                $operationData = [ordered]@{ FileName = $fileName; Path = $fullPath; SizeBytes = $sizeBytes }
                $outputLines.Add("Created log disk $fullPath ($sizeBytes bytes).")
            }

            'Add-VMHardDiskDrive' {
                Assert-QualificationVMState -RequiredState ([Microsoft.HyperV.PowerShell.VMState]::Off) | Out-Null
                $fileName = Get-RequiredRequestString -Request $request -Name 'FileName'
                $fullPath = Resolve-LogDiskFileName -FileName $fileName -MustExist
                $location = Get-NextFreeScsiLocation
                Add-VMHardDiskDrive -VMName $VMName -ControllerType SCSI -ControllerNumber 0 `
                    -ControllerLocation $location -Path $fullPath -ErrorAction Stop
                $operationData = [ordered]@{
                    FileName = $fileName
                    Path = $fullPath
                    ControllerType = 'SCSI'
                    ControllerNumber = 0
                    ControllerLocation = $location
                }
                $outputLines.Add("Attached $fullPath to SCSI 0:$location.")
            }

            'Remove-VMHardDiskDrive' {
                Assert-QualificationVMState -RequiredState ([Microsoft.HyperV.PowerShell.VMState]::Off) | Out-Null
                $fileName = Get-RequiredRequestString -Request $request -Name 'FileName'
                $fullPath = Resolve-LogDiskFileName -FileName $fileName -MustExist
                $normalizedTarget = ConvertTo-NormalizedLocalPath -Path $fullPath
                $matching = @(Get-VMHardDiskDrive -VMName $VMName -ErrorAction Stop | Where-Object {
                        $_.Path -and (ConvertTo-NormalizedLocalPath -Path $_.Path).Equals(
                            $normalizedTarget, [StringComparison]::OrdinalIgnoreCase)
                    })
                if ($matching.Count -ne 1) {
                    throw "Expected exactly one attached hard disk drive matching $fullPath; found $($matching.Count)."
                }
                Remove-VMHardDiskDrive -VMHardDiskDrive $matching[0] -Confirm:$false -ErrorAction Stop
                $operationData = [ordered]@{ FileName = $fileName; Path = $fullPath }
                $outputLines.Add("Detached $fullPath from '$VMName'.")
            }

            'Remove-LogDiskFile' {
                $fileName = Get-RequiredRequestString -Request $request -Name 'FileName'
                $fullPath = Resolve-LogDiskFileName -FileName $fileName -MustExist
                Assert-LogDiskNotAttachedToVM -FullPath $fullPath
                $vhdInfo = Get-VHD -Path $fullPath -ErrorAction Stop
                if ($vhdInfo.Attached) {
                    throw "Log disk is still mounted on the host; dismount it first: $fullPath"
                }
                Remove-Item -LiteralPath $fullPath -Force -ErrorAction Stop
                $operationData = [ordered]@{ FileName = $fileName; Path = $fullPath }
                $outputLines.Add("Deleted log disk file $fullPath.")
            }

            'Mount-VHD' {
                $fileName = Get-RequiredRequestString -Request $request -Name 'FileName'
                $fullPath = Resolve-LogDiskFileName -FileName $fileName -MustExist
                Assert-LogDiskNotAttachedToVM -FullPath $fullPath
                $existing = Get-VHD -Path $fullPath -ErrorAction Stop
                if ($existing.Attached) {
                    throw "Log disk is already mounted: $fullPath"
                }
                Mount-VHD -Path $fullPath -ReadOnly -ErrorAction Stop
                $volumeRoot = Get-MountedVolumeRootForLogDisk -FullPath $fullPath
                $operationData = [ordered]@{ FileName = $fileName; Path = $fullPath; VolumeRoot = $volumeRoot }
                $outputLines.Add("Mounted $fullPath read-only at $volumeRoot")
            }

            'Dismount-VHD' {
                $fileName = Get-RequiredRequestString -Request $request -Name 'FileName'
                $fullPath = Resolve-LogDiskFileName -FileName $fileName -MustExist
                Dismount-VHD -Path $fullPath -ErrorAction Stop
                $operationData = [ordered]@{ FileName = $fileName; Path = $fullPath }
                $outputLines.Add("Dismounted $fullPath.")
            }

            'Get-MountedVhdVolume' {
                $fileName = Get-RequiredRequestString -Request $request -Name 'FileName'
                $fullPath = Resolve-LogDiskFileName -FileName $fileName -MustExist
                $volumeRoot = Get-MountedVolumeRootForLogDisk -FullPath $fullPath
                $volume = Get-Volume -DriveLetter $volumeRoot.Substring(0, 1) -ErrorAction Stop
                $operationData = [ordered]@{
                    FileName = $fileName
                    VolumeRoot = $volumeRoot
                    FileSystem = [string]$volume.FileSystem
                    SizeBytes = [int64]$volume.Size
                    SizeRemainingBytes = [int64]$volume.SizeRemaining
                }
                $outputLines.Add("Volume at $volumeRoot is $($volume.FileSystem).")
            }

            'Get-VhdLogListing' {
                $fileName = Get-RequiredRequestString -Request $request -Name 'FileName'
                $fullPath = Resolve-LogDiskFileName -FileName $fileName -MustExist
                $volumeRoot = Get-MountedVolumeRootForLogDisk -FullPath $fullPath
                $relativePath = Get-OptionalRequestString -Request $request -Name 'RelativePath'
                $listingRoot = Resolve-VolumeRelativePath -VolumeRoot $volumeRoot -RelativePath $relativePath

                $items = @(Get-ChildItem -LiteralPath $listingRoot -Recurse -Force -ErrorAction Stop |
                    Select-Object -First 2000)
                $operationData = @(
                    foreach ($item in $items) {
                        [ordered]@{
                            RelativePath = $item.FullName.Substring($volumeRoot.TrimEnd('\').Length + 1)
                            IsDirectory = $item.PSIsContainer
                            SizeBytes = if ($item.PSIsContainer) { 0 } else { [int64]$item.Length }
                            LastWriteTimeUtc = $item.LastWriteTimeUtc.ToString('o')
                        }
                    }
                )
                $outputLines.Add("$($items.Count) item(s) under $listingRoot")
            }

            'Get-VhdLogContent' {
                $fileName = Get-RequiredRequestString -Request $request -Name 'FileName'
                $fullPath = Resolve-LogDiskFileName -FileName $fileName -MustExist
                $volumeRoot = Get-MountedVolumeRootForLogDisk -FullPath $fullPath
                $relativePath = Get-RequiredRequestString -Request $request -Name 'RelativePath'
                $sourcePath = Resolve-VolumeRelativePath -VolumeRoot $volumeRoot -RelativePath $relativePath

                if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
                    throw "Log file not found: $sourcePath"
                }
                $sourceItem = Get-Item -LiteralPath $sourcePath -Force
                if ($sourceItem.Length -gt 10485760) {
                    throw "Log file exceeds the 10 MiB read limit: $sourcePath"
                }

                $bytes = [IO.File]::ReadAllBytes($sourcePath)
                $sha256 = ([BitConverter]::ToString(
                    [Security.Cryptography.SHA256]::Create().ComputeHash($bytes)
                )).Replace('-', '').ToLowerInvariant()
                $operationData = [ordered]@{
                    RelativePath = $relativePath
                    SizeBytes = $bytes.Length
                    Sha256 = $sha256
                    ContentBase64 = [Convert]::ToBase64String($bytes)
                }
                $outputLines.Add("Read $($bytes.Length) byte(s) from $sourcePath")
            }

            'Copy-VhdLogFile' {
                $fileName = Get-RequiredRequestString -Request $request -Name 'FileName'
                $fullPath = Resolve-LogDiskFileName -FileName $fileName -MustExist
                $volumeRoot = Get-MountedVolumeRootForLogDisk -FullPath $fullPath
                $relativePath = Get-RequiredRequestString -Request $request -Name 'RelativePath'
                $sourcePath = Resolve-VolumeRelativePath -VolumeRoot $volumeRoot -RelativePath $relativePath

                if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
                    throw "Log file not found: $sourcePath"
                }
                $sourceItem = Get-Item -LiteralPath $sourcePath -Force
                if ($sourceItem.Length -gt 33554432) {
                    throw "Log file exceeds the 32 MiB export limit: $sourcePath"
                }

                $destinationDirectory = Join-Path $ExportedLogRoot $requestId
                [void] (New-Item -ItemType Directory -Path $destinationDirectory -Force)
                $sanitizedName = [IO.Path]::GetFileName($sourcePath) -replace '[^A-Za-z0-9._-]', '_'
                $destinationPath = Join-Path $destinationDirectory $sanitizedName
                Copy-Item -LiteralPath $sourcePath -Destination $destinationPath -Force -ErrorAction Stop

                $operationData = [ordered]@{ RelativePath = $relativePath; DestinationPath = $destinationPath }
                $outputLines.Add("Copied $sourcePath to $destinationPath")
            }

            'Checkpoint-VM' {
                $snapshotName = Get-RequiredRequestString -Request $request -Name 'SnapshotName'
                if ($snapshotName -notmatch '^[A-Za-z0-9][A-Za-z0-9 ._-]{0,99}$') {
                    throw 'SnapshotName must be 1-100 characters of letters, digits, space, dot, dash, or underscore.'
                }
                $snapshot = Checkpoint-VM -Name $VMName -SnapshotName $snapshotName -Confirm:$false -Passthru -ErrorAction Stop
                $operationData = [ordered]@{ Name = $snapshot.Name; CreationTime = $snapshot.CreationTime.ToString('o') }
                $outputLines.Add("Checkpoint '$snapshotName' created.")
            }

            'Get-VMSnapshot' {
                $snapshots = @(Get-VMSnapshot -VMName $VMName -ErrorAction Stop)
                $operationData = @(
                    foreach ($snapshot in $snapshots) {
                        [ordered]@{
                            Name = $snapshot.Name
                            CreationTime = $snapshot.CreationTime.ToString('o')
                            ParentSnapshotName = $snapshot.ParentSnapshotName
                        }
                    }
                )
                $outputLines.Add("$($snapshots.Count) checkpoint(s) on '$VMName'.")
            }

            'Restore-VMSnapshot' {
                Assert-QualificationVMState -RequiredState ([Microsoft.HyperV.PowerShell.VMState]::Off) | Out-Null
                $snapshotName = Get-RequiredRequestString -Request $request -Name 'SnapshotName'
                $matching = @(Get-VMSnapshot -VMName $VMName -Name $snapshotName -ErrorAction Stop)
                if ($matching.Count -ne 1) {
                    throw "Expected exactly one checkpoint named '$snapshotName' on '$VMName'; found $($matching.Count)."
                }
                Restore-VMSnapshot -VMSnapshot $matching[0] -Confirm:$false -ErrorAction Stop
                $operationData = [ordered]@{ Name = $snapshotName }
                $outputLines.Add("Restored checkpoint '$snapshotName'.")
            }

            'Get-VMConsoleScreenshot' {
                $thumbnail = Get-QualificationVMConsoleThumbnail
                $base64 = ConvertTo-Rgb565PngBase64 -Width $thumbnail.Width -Height $thumbnail.Height -ImageData $thumbnail.ImageData
                $operationData = [ordered]@{
                    Width = $thumbnail.Width
                    Height = $thumbnail.Height
                    Format = 'png'
                    ImageBase64 = $base64
                }
                $outputLines.Add("Captured a $($thumbnail.Width)x$($thumbnail.Height) console screenshot.")
            }

            'Send-VMKeyboardText' {
                $text = Get-RequiredRequestString -Request $request -Name 'Text'
                if ($text.Length -gt 500) {
                    throw 'Text must be 500 characters or fewer.'
                }
                if ($text -match '[^\x20-\x7e]') {
                    throw 'Text must contain only printable ASCII characters.'
                }
                $keyboard = Get-QualificationVMKeyboard
                $result = Invoke-CimMethod -InputObject $keyboard -MethodName 'TypeText' -Arguments @{
                    asciiText = $text
                } -ErrorAction Stop
                Wait-CimJobResult -InvokeResult $result
                $operationData = [ordered]@{ Length = $text.Length }
                $outputLines.Add("Typed $($text.Length) character(s).")
            }

            'Send-VMKeyboardKey' {
                $keyName = (Get-RequiredRequestString -Request $request -Name 'KeyName').ToUpperInvariant()
                if (-not $AllowedKeyNames.Contains($keyName)) {
                    throw "KeyName is not approved: $keyName. Allowed: $($AllowedKeyNames.Keys -join ', ')"
                }
                $keyboard = Get-QualificationVMKeyboard
                $result = Invoke-CimMethod -InputObject $keyboard -MethodName 'TypeKey' -Arguments @{
                    keyCode = [uint32]$AllowedKeyNames[$keyName]
                } -ErrorAction Stop
                Wait-CimJobResult -InvokeResult $result
                $operationData = [ordered]@{ KeyName = $keyName }
                $outputLines.Add("Sent key $keyName.")
            }

            'Send-VMCtrlAltDel' {
                $keyboard = Get-QualificationVMKeyboard
                $result = Invoke-CimMethod -InputObject $keyboard -MethodName 'TypeCtrlAltDel' -ErrorAction Stop
                Wait-CimJobResult -InvokeResult $result
                $operationData = [ordered]@{}
                $outputLines.Add('Sent Ctrl+Alt+Del.')
            }
        }

        $completedAt = [DateTimeOffset]::UtcNow
        $result = [ordered]@{
            SchemaVersion = 1
            BrokerVersion = $BrokerVersion
            Id = $requestId
            Operation = $operation
            Success = $true
            ExitCode = 0
            StartedAt = $startedAt.ToString('o')
            CompletedAt = $completedAt.ToString('o')
            DurationMs = [math]::Round(($completedAt - $startedAt).TotalMilliseconds)
            Output = @($outputLines)
            Data = $operationData
            Error = $null
        }

        Write-ResultFile -RequestId $requestId -Result $result
    }
    catch {
        $completedAt = [DateTimeOffset]::UtcNow
        Write-BrokerLog -Level 'ERROR' -Message $_.Exception.Message

        if ($null -ne $requestId -and -not (Test-Path -LiteralPath (Join-Path $ResultRoot "$requestId.result.json"))) {
            $result = [ordered]@{
                SchemaVersion = 1
                BrokerVersion = $BrokerVersion
                Id = $requestId
                Operation = $operation
                Success = $false
                ExitCode = 1
                StartedAt = $startedAt.ToString('o')
                CompletedAt = $completedAt.ToString('o')
                DurationMs = [math]::Round(($completedAt - $startedAt).TotalMilliseconds)
                Output = @()
                Data = $null
                Error = $_.Exception.Message
            }

            try {
                Write-ResultFile -RequestId $requestId -Result $result
            }
            catch {
                Write-BrokerLog -Level 'ERROR' -Message "Could not write failure result: $($_.Exception.Message)"
            }
        }
    }
    finally {
        if ($null -ne $claimedPath -and (Test-Path -LiteralPath $claimedPath)) {
            Remove-Item -LiteralPath $claimedPath -Force -ErrorAction SilentlyContinue
        }
    }
}

$script:ActiveRequestId = '-'
Write-BrokerLog -Message 'Queue drained; broker exiting.'
exit 0
