#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$timeModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Core/Time/Recovery.Time.psd1'
Import-Module $timeModule -ErrorAction Stop
$coreModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Core/Operations/Recovery.Core.psd1'
Import-Module $coreModule -ErrorAction Stop
$confirmationModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Core/Confirmation/Recovery.Confirmation.psd1'
Import-Module $confirmationModule -ErrorAction Stop


function Get-RecoveryDriverProperty {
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


function Get-RecoveryDriverProvider {
    [CmdletBinding()]
    param()

    if (Get-Command -Name 'Get-WindowsDriver' -ErrorAction SilentlyContinue) {
        return 'PowerShellDism'
    }
    if (Get-Command -Name 'dism.exe' -ErrorAction SilentlyContinue) {
        return 'DismExe'
    }

    return $null
}


function Invoke-RecoveryDriverQuery {
    [CmdletBinding()]
    param()

    $getWindowsDriver = Get-Command -Name 'Get-WindowsDriver' `
        -ErrorAction SilentlyContinue
    if ($null -ne $getWindowsDriver) {
        & $getWindowsDriver -Online -All -ErrorAction Stop
        return
    }
    $dism = Get-Command -Name 'dism.exe' -ErrorAction SilentlyContinue
    if ($null -eq $dism) { return }
    $output = @(& $dism.Source '/Online' '/Get-Drivers' '/All' '/English' `
            '/Format:List' 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw "dism.exe driver inventory failed with exit code $LASTEXITCODE`: $($output -join ' ')"
    }
    $record = [ordered]@{}
    foreach ($line in @($output | ForEach-Object { [string]$_ })) {
        if ([string]::IsNullOrWhiteSpace($line)) {
            if ($record.Count -gt 0) {
                [pscustomobject]$record
                $record = [ordered]@{}
            }
            continue
        }
        if ($line -match '^\s*([^:]+?)\s*:\s*(.*)$') {
            $record[$matches[1].Trim()] = $matches[2].Trim()
        }
    }
    if ($record.Count -gt 0) {
        [pscustomobject]$record
    }
}


function Get-RecoveryDriver {
    <#
    .SYNOPSIS
    Returns a normalized read-only inventory of installed driver packages.

    .DESCRIPTION
    Uses the PowerShell DISM provider and falls back to dism.exe. PnP device
    state is intentionally inventoried by a separate provider.
    #>
    [CmdletBinding()]
    param()

    foreach ($driver in @(Invoke-RecoveryDriverQuery)) {
        [pscustomobject]@{
            PublishedName = $(if (Get-RecoveryDriverProperty $driver 'Driver') {
                    Get-RecoveryDriverProperty $driver 'Driver'
                }
                else { Get-RecoveryDriverProperty $driver 'Published Name' })
            OriginalFileName = $(if (Get-RecoveryDriverProperty $driver `
                        'OriginalFileName') {
                    Get-RecoveryDriverProperty $driver 'OriginalFileName'
                }
                else { Get-RecoveryDriverProperty $driver 'Original File Name' })
            ProviderName = $(if (Get-RecoveryDriverProperty $driver `
                        'ProviderName') {
                    Get-RecoveryDriverProperty $driver 'ProviderName'
                }
                else { Get-RecoveryDriverProperty $driver 'Provider Name' })
            ClassName = $(if (Get-RecoveryDriverProperty $driver 'ClassName') {
                    Get-RecoveryDriverProperty $driver 'ClassName'
                }
                else { Get-RecoveryDriverProperty $driver 'Class Name' })
            ClassGuid = Get-RecoveryDriverProperty $driver 'ClassGuid'
            Version = $(if (Get-RecoveryDriverProperty $driver 'Version') {
                    Get-RecoveryDriverProperty $driver 'Version'
                }
                else { Get-RecoveryDriverProperty $driver 'DriverVersion' })
            Date = $(if (Get-RecoveryDriverProperty $driver 'Date') {
                    Get-RecoveryDriverProperty $driver 'Date'
                }
                else { Get-RecoveryDriverProperty $driver 'DriverDate' })
            Inbox = Get-RecoveryDriverProperty $driver 'Inbox'
            BootCritical = $(if ($null -ne (Get-RecoveryDriverProperty $driver `
                            'BootCritical')) {
                    Get-RecoveryDriverProperty $driver 'BootCritical'
                }
                else { Get-RecoveryDriverProperty $driver 'Boot Critical' })
            Source = 'InstalledDriverPackage'
        }
    }
}

function Get-RecoveryDeviceProvider {
    [CmdletBinding()]
    param()
    if (Get-Command -Name 'Get-PnpDevice' -ErrorAction SilentlyContinue) {
        return 'PnpDevice'
    }
    if (Get-Command -Name 'Get-CimInstance' -ErrorAction SilentlyContinue) {
        return 'CIM'
    }
    if (Get-Command -Name 'Get-WmiObject' -ErrorAction SilentlyContinue) {
        return 'WMI'
    }
    return $null
}

function Invoke-RecoveryDeviceQuery {
    [CmdletBinding()]
    param()
    $getPnp = Get-Command -Name 'Get-PnpDevice' -ErrorAction SilentlyContinue
    if ($null -ne $getPnp) {
        & $getPnp -PresentOnly -ErrorAction Stop
        return
    }
    $getCim = Get-Command -Name 'Get-CimInstance' -ErrorAction SilentlyContinue
    if ($null -ne $getCim) {
        & $getCim -ClassName 'Win32_PnPEntity' -ErrorAction Stop
        return
    }
    $getWmi = Get-Command -Name 'Get-WmiObject' -ErrorAction SilentlyContinue
    if ($null -ne $getWmi) {
        & $getWmi -Class 'Win32_PnPEntity' -ErrorAction Stop
    }
}

function Get-RecoveryDetectedDevice {
    [CmdletBinding()]
    param()
    foreach ($device in @(Invoke-RecoveryDeviceQuery)) {
        $instanceId = Get-RecoveryDriverProperty $device 'InstanceId'
        if ([string]::IsNullOrWhiteSpace([string]$instanceId)) {
            $instanceId = Get-RecoveryDriverProperty $device 'PNPDeviceID'
        }
        [pscustomobject][ordered]@{
            FriendlyName = $(if (Get-RecoveryDriverProperty $device `
                        'FriendlyName') {
                    Get-RecoveryDriverProperty $device 'FriendlyName'
                }
                else { Get-RecoveryDriverProperty $device 'Name' })
            InstanceId = $instanceId
            Class = $(if (Get-RecoveryDriverProperty $device 'Class') {
                    Get-RecoveryDriverProperty $device 'Class'
                }
                else { Get-RecoveryDriverProperty $device 'PNPClass' })
            Status = Get-RecoveryDriverProperty $device 'Status'
            ProblemCode = $(if ($null -ne (Get-RecoveryDriverProperty $device `
                            'ProblemCode')) {
                    Get-RecoveryDriverProperty $device 'ProblemCode'
                }
                else { Get-RecoveryDriverProperty $device 'ConfigManagerErrorCode' })
            HardwareIds = @($(if ($null -ne (Get-RecoveryDriverProperty $device `
                            'HardwareIds')) {
                        Get-RecoveryDriverProperty $device 'HardwareIds'
                    }
                    else { Get-RecoveryDriverProperty $device 'HardwareID' }))
            CompatibleIds = @($(if ($null -ne (Get-RecoveryDriverProperty $device `
                            'CompatibleIds')) {
                        Get-RecoveryDriverProperty $device 'CompatibleIds'
                    }
                    else { Get-RecoveryDriverProperty $device 'CompatibleID' }))
            Manufacturer = Get-RecoveryDriverProperty $device 'Manufacturer'
            Service = Get-RecoveryDriverProperty $device 'Service'
            Present = Get-RecoveryDriverProperty $device 'Present'
            Source = 'DetectedOrLoadedDevice'
        }
    }
}


function Get-RecoveryDriverInventory {
    <#
    .SYNOPSIS
    Returns a point-in-time read-only installed-driver inventory.
    #>
    [CmdletBinding()]
    param()

    $provider = Get-RecoveryDriverProvider
    $drivers = @()
    $inventoryError = $null
    $warnings = New-Object System.Collections.Generic.List[string]
    $inventoryState = if ($null -eq $provider) { 'Unavailable' } else { 'Available' }
    $inventoryReason = if ($null -eq $provider) {
        'InventoryProviderUnavailable'
    }
    else { 'InventoryProviderAvailable' }
    if ($null -ne $provider) {
        try {
            $drivers = @(Get-RecoveryDriver)
        }
        catch {
            $isMissingClass = $_.FullyQualifiedErrorId -match '0x80041010' -or
                $_.Exception.Message -match '(?i)invalid class'
            $inventoryState = if ($isMissingClass) { 'Unavailable' } else { 'Degraded' }
            $inventoryReason = if ($isMissingClass) {
                'InstalledDriverPackageProviderUnavailable'
            }
            else { 'InventoryQueryFailed' }
            $inventoryError = [pscustomobject][ordered]@{
                Type = $_.Exception.GetType().FullName
                Message = $_.Exception.Message
                FullyQualifiedErrorId = $_.FullyQualifiedErrorId
                ScriptStackTrace = $_.ScriptStackTrace
            }
            $warnings.Add(('Installed driver-package inventory is {0}: {1}' -f
                    $inventoryReason, $_.Exception.Message))
        }
    }
    $deviceProvider = Get-RecoveryDeviceProvider
    $devices = @()
    $deviceError = $null
    $deviceState = if ($null -eq $deviceProvider) { 'Unavailable' } else { 'Available' }
    $deviceReason = if ($null -eq $deviceProvider) {
        'DetectedDeviceProviderUnavailable'
    }
    else { 'DetectedDeviceProviderAvailable' }
    if ($null -ne $deviceProvider) {
        try { $devices = @(Get-RecoveryDetectedDevice) }
        catch {
            $deviceState = 'Degraded'
            $deviceReason = 'DetectedDeviceQueryFailed'
            $deviceError = [pscustomobject][ordered]@{
                Type = $_.Exception.GetType().FullName
                Message = $_.Exception.Message
                FullyQualifiedErrorId = $_.FullyQualifiedErrorId
                ScriptStackTrace = $_.ScriptStackTrace
            }
            $warnings.Add("Detected-device inventory failed: $($_.Exception.Message)")
        }
    }
    $nativeLoader = Get-RecoveryDriverLoader

    return [pscustomobject][ordered]@{
        DetectedAtUtc = Get-RecoveryUtcNow
        CommandStatus = 'Succeeded'
        CapabilityState = $inventoryState
        CapabilityReason = $inventoryReason
        Provider      = $provider
        Drivers       = $drivers
        InstalledDriverPackageProvider = $provider
        InstalledDriverPackageCapabilityState = $inventoryState
        InstalledDriverPackageCapabilityReason = $inventoryReason
        InstalledDriverPackages = $drivers
        InventoryError = $inventoryError
        DetectedDeviceProvider = $deviceProvider
        DetectedDeviceCapabilityState = $deviceState
        DetectedDeviceCapabilityReason = $deviceReason
        DetectedDevices = $devices
        DetectedDeviceError = $deviceError
        Warnings = $warnings.ToArray()
        DriverLoadCapabilityState = $(if ($null -eq $nativeLoader) {
                'Unavailable'
            }
            else { 'Available' })
        DriverLoadCapabilityReason = $(if ($null -eq $nativeLoader) {
                'NativeLoaderUnavailable'
            }
            else { 'ExplicitConfirmedInfLoadAvailable' })
        NativeLoader = $(if ($null -eq $nativeLoader) { $null } else {
                [string]$nativeLoader.Source
            })
    }
}

function Get-RecoveryDriverLoader {
    [CmdletBinding()]
    param()

    return Get-Command -Name 'drvload.exe' -ErrorAction SilentlyContinue
}

function Get-RecoveryDriverInfSnapshot {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Path,
        [string[]]$HardwareId = @()
    )

    $resolved = $ExecutionContext.SessionState.Path.
        GetUnresolvedProviderPathFromPSPath($Path)
    if ([IO.Directory]::Exists($resolved)) {
        $selectionType = 'Directory'
        $directoryPath = $resolved
        $files = @(Get-ChildItem -LiteralPath $resolved -Filter '*.inf' `
                -ErrorAction Stop | Where-Object { -not $_.PSIsContainer } |
            Sort-Object FullName)
    }
    elseif ([IO.File]::Exists($resolved) -and
            [IO.Path]::GetExtension($resolved).Equals(
                '.inf', [StringComparison]::OrdinalIgnoreCase)) {
        $selectionType = 'InfFile'
        $directoryPath = Split-Path -Parent $resolved
        $files = @(Get-Item -LiteralPath $resolved -ErrorAction Stop)
    }
    else {
        throw "Driver path is not an existing directory or INF file: $resolved"
    }
    if ($files.Count -eq 0) {
        throw "Driver directory contains no INF files at its top level: $resolved"
    }
    $normalizedIds = @($HardwareId | Where-Object {
            -not [string]::IsNullOrWhiteSpace([string]$_)
        } | ForEach-Object { ([string]$_).Trim() } | Select-Object -Unique)
    return [pscustomobject][ordered]@{
        SelectionType = $selectionType
        SelectedPath = $resolved
        DirectoryPath = $directoryPath
        HardwareIds = $normalizedIds
        InfFiles = @($files | ForEach-Object {
                $content = Get-Content -LiteralPath $_.FullName -Raw `
                    -ErrorAction Stop
                $matches = @($normalizedIds | Where-Object {
                        $content.IndexOf([string]$_,
                            [StringComparison]::OrdinalIgnoreCase) -ge 0
                    })
                [pscustomobject][ordered]@{
                    Path = $_.FullName
                    Sha256 = (Get-FileHash -LiteralPath $_.FullName `
                            -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
                    MatchedHardwareIds = $matches
                }
            })
    }
}

function ConvertTo-RecoveryDriverId {
    [CmdletBinding()]
    param ([AllowNull()][object]$Value)

    if ($null -eq $Value) { return $null }
    return ([string]$Value).Trim().Trim('"').ToUpperInvariant()
}

function Get-RecoveryOfflineDriverInfMetadata {
    <#
    .SYNOPSIS Reads bounded matching metadata from one offline Driver Store INF.
    #>
    [CmdletBinding()]
    param ([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Path)

    $content = Get-Content -LiteralPath $Path -Raw -ErrorAction Stop
    if ($content -notmatch '(?im)^\s*\[Version\]\s*$') {
        throw 'The file does not contain a [Version] section.'
    }
    $class = if ($content -match '(?im)^\s*Class\s*=\s*([^;\r\n]+)') {
        $Matches[1].Trim().Trim('"')
    }
    else { $null }
    $provider = if ($content -match '(?im)^\s*Provider\s*=\s*([^;\r\n]+)') {
        $Matches[1].Trim()
    }
    else { $null }
    $driverVersion = if ($content -match '(?im)^\s*DriverVer\s*=\s*([^;\r\n]+)') {
        $Matches[1].Trim()
    }
    else { $null }
    $driverDate = $null
    if (-not [string]::IsNullOrWhiteSpace([string]$driverVersion)) {
        $dateText = ([string]$driverVersion -split ',')[0].Trim()
        [DateTime]$parsedDate = [DateTime]::MinValue
        if ([DateTime]::TryParse($dateText,
                [Globalization.CultureInfo]::InvariantCulture,
                [Globalization.DateTimeStyles]::None, [ref]$parsedDate)) {
            $driverDate = $parsedDate
        }
    }
    $architectures = New-Object System.Collections.Generic.List[string]
    if ($content -match '(?i)\.NTamd64(?:\.|\]|\s|$)') { $architectures.Add('amd64') }
    if ($content -match '(?i)\.NTarm64(?:\.|\]|\s|$)') { $architectures.Add('arm64') }
    if ($content -match '(?i)\.NTx86(?:\.|\]|\s|$)') { $architectures.Add('x86') }
    $ids = @([regex]::Matches($content,
            '(?im)(?:^|[=,\s])(?<Id>(?:PCI|USB|PCMCIA|SD|ACPI)\\[A-Z0-9_&\\.\-]+)') |
        ForEach-Object {
            ConvertTo-RecoveryDriverId $_.Groups['Id'].Value
        } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
        Select-Object -Unique)
    return [pscustomobject][ordered]@{
        Path = $Path
        Class = $class
        Provider = $provider
        DriverVersion = $driverVersion
        DriverDate = $driverDate
        Architectures = $architectures.ToArray()
        HardwareIds = $ids
    }
}

function Get-RecoveryDriverRecoveryTarget {
    <# .SYNOPSIS Selects missing-driver devices that matter to recovery workflows. #>
    [CmdletBinding()]
    param ([Alias('Device')][object[]]$InputDevice = @((Get-RecoveryDetectedDevice)), [switch]$IncludeOther)

    $targets = New-Object System.Collections.Generic.List[object]
    foreach ($deviceRecord in @($InputDevice)) {
        if ([int](Get-RecoveryDriverProperty $deviceRecord 'ProblemCode') -ne 28) { continue }
        $name = [string](Get-RecoveryDriverProperty $deviceRecord 'FriendlyName')
        $class = [string](Get-RecoveryDriverProperty $deviceRecord 'Class')
        $instanceId = [string](Get-RecoveryDriverProperty $deviceRecord 'InstanceId')
        $hardwareIds = @((Get-RecoveryDriverProperty $deviceRecord 'HardwareIds') |
            ForEach-Object { ConvertTo-RecoveryDriverId $_ } |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        if ($hardwareIds.Count -eq 0 -and -not [string]::IsNullOrWhiteSpace($instanceId)) {
            $hardwareIds = @(ConvertTo-RecoveryDriverId (($instanceId -split '\\')[0..1] -join '\'))
        }
        $compatibleIds = @((Get-RecoveryDriverProperty $deviceRecord 'CompatibleIds') |
            ForEach-Object { ConvertTo-RecoveryDriverId $_ } |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        $allIds = @($hardwareIds) + @($compatibleIds)
        $category = $null; $priority = 99; $expectedClass = $null
        if ($class -match '(?i)^Net$' -or $name -match '(?i)network|ethernet|wireless|wi-?fi|802\.11' -or
                @($allIds | Where-Object { $_ -match '(?i)PCI\\CC_02' }).Count) {
            $category='Network'; $priority=1; $expectedClass='Net'
        }
        elseif ($class -match '(?i)SCSIAdapter|HDC|Storage|DiskDrive' -or
                $name -match '(?i)storage|SATA|NVMe|RAID|SCSI.*controller') {
            $category='Storage'; $priority=2; $expectedClass=$class
        }
        elseif ($class -match '(?i)^USB$' -or
                $name -match '(?i)USB.*controller|USB4|Thunderbolt') {
            $category='UsbController'; $priority=3; $expectedClass='USB'
        }
        elseif ($IncludeOther) { $category='Other'; $priority=4; $expectedClass=$class }
        else { continue }
        $targets.Add([pscustomobject][ordered]@{
                InstanceId=$instanceId; FriendlyName=$name; Class=$class
                ProblemCode=28; Status=Get-RecoveryDriverProperty $deviceRecord 'Status'
                HardwareIds=$hardwareIds; CompatibleIds=$compatibleIds
                Category=$category; Priority=$priority; ExpectedInfClass=$expectedClass
            })
    }
    return @($targets.ToArray() | Sort-Object Priority, FriendlyName, InstanceId)
}

function Get-RecoveryDriverMatchCandidate {
    <# .SYNOPSIS Scores one INF's metadata against one device target; $null when it does not match. #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$Metadata,
        [Parameter(Mandatory)][object]$Target,
        [Parameter(Mandatory)][string]$Architecture,
        [Parameter(Mandatory)][string]$SourcePath
    )
    $infArchitectures = @($Metadata.Architectures)
    $hardwareIds = @((Get-RecoveryDriverProperty $Target 'HardwareIds') |
        ForEach-Object { ConvertTo-RecoveryDriverId $_ } |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
        Select-Object -Unique)
    $compatibleIds = @((Get-RecoveryDriverProperty $Target 'CompatibleIds') |
        ForEach-Object { ConvertTo-RecoveryDriverId $_ } |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
        Select-Object -Unique)
    $bestScore=0; $kind=$null; $matchedDeviceId=$null; $matchedInfId=$null
    foreach ($infId in @($Metadata.HardwareIds)) {
        foreach ($id in $hardwareIds) {
            if ($infId -eq $id -and $bestScore -lt 1000) {
                $bestScore=1000; $kind='ExactHardwareId'
                $matchedDeviceId=$id; $matchedInfId=$infId
            }
            elseif (($id.StartsWith($infId + '&') -or
                    $infId.StartsWith($id + '&')) -and $bestScore -lt 400) {
                $bestScore=400; $kind='CompatibleHardwarePrefix'
                $matchedDeviceId=$id; $matchedInfId=$infId
            }
        }
        foreach ($id in $compatibleIds) {
            if ($infId -eq $id -and $bestScore -lt 700) {
                $bestScore=700; $kind='ExactCompatibleId'
                $matchedDeviceId=$id; $matchedInfId=$infId
            }
        }
    }
    if ($bestScore -eq 0) { return $null }
    $expectedClass = [string](Get-RecoveryDriverProperty $Target 'ExpectedInfClass')
    $classMatch = -not [string]::IsNullOrWhiteSpace($expectedClass) -and
        [string]::Equals($expectedClass, [string]$Metadata.Class,
            [StringComparison]::OrdinalIgnoreCase)
    $classScore = $(if ($classMatch) { 100 } else { 0 })
    $architectureScore = $(if ($infArchitectures -contains $Architecture) { 50 } else { 25 })
    return [pscustomobject][ordered]@{
        TargetInstanceId = Get-RecoveryDriverProperty $Target 'InstanceId'
        TargetName = Get-RecoveryDriverProperty $Target 'FriendlyName'
        TargetCategory = Get-RecoveryDriverProperty $Target 'Category'
        TargetPriority = Get-RecoveryDriverProperty $Target 'Priority'
        Path=$Metadata.Path; WindowsPath=$SourcePath
        Score=$bestScore + $classScore + $architectureScore
        MatchScore=$bestScore; ClassScore=$classScore
        ArchitectureScore=$architectureScore; MatchKind=$kind
        MatchedDeviceId=$matchedDeviceId; MatchedInfId=$matchedInfId
        InfClass=$Metadata.Class; ClassMatch=$classMatch
        Architecture=$Architecture; InfArchitectures=$infArchitectures
        Provider=$Metadata.Provider; DriverVersion=$Metadata.DriverVersion
        DriverDate=$Metadata.DriverDate
        RankingReason=('{0}; class={1}; architecture={2}; date={3}' -f
            $kind, $(if ($classMatch) {'match'} else {'neutral'}),
            $(if ($infArchitectures.Count) {$Architecture} else {'neutral'}),
            $Metadata.DriverDate)
        Sha256=(Get-FileHash -LiteralPath $Metadata.Path `
                -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
    }
}

function Find-RecoveryExternalDriver {
    <#
    .SYNOPSIS Recursively finds and ranks compatible INFs beneath explicit external roots.

    .DESCRIPTION
    Read-only. Searches only the supplied roots (for example a technician-selected
    USB drive), never follows reparse points, and is bounded by depth and INF count.
    It returns candidates only; it never loads a driver.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string[]]$SearchRoot,
        [Parameter(Mandatory)][object[]]$DeviceTarget,
        [ValidateSet('amd64','arm64','x86')][string]$Architecture = 'amd64',
        [ValidateRange(1, 100000)][int]$MaximumInfFiles = 5000,
        [ValidateRange(1, 32)][int]$MaximumDepth = 10
    )
    $skipDirectories = @('$RECYCLE.BIN', 'System Volume Information')
    $candidateResults = New-Object System.Collections.Generic.List[object]
    $warnings = New-Object System.Collections.Generic.List[string]
    $roots = New-Object System.Collections.Generic.List[object]
    $scanned = 0
    $truncated = $false
    foreach ($root in @($SearchRoot)) {
        $rootPath = [IO.Path]::GetFullPath($root)
        $record = [pscustomobject][ordered]@{ Root=$rootPath; IsAccessible=$false; InfCount=0 }
        $roots.Add($record)
        if (-not [IO.Directory]::Exists($rootPath)) {
            $warnings.Add("Search root was not found and was skipped: $rootPath")
            continue
        }
        $record.IsAccessible = $true
        $files = New-Object System.Collections.Generic.List[string]
        $pending = New-Object 'System.Collections.Generic.Queue[object]'
        $pending.Enqueue([pscustomobject]@{ Path=$rootPath; Depth=0 })
        while ($pending.Count -gt 0 -and -not $truncated) {
            $current = $pending.Dequeue()
            try {
                foreach ($item in @(Get-ChildItem -LiteralPath $current.Path -Force -ErrorAction Stop)) {
                    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                    if ($item.PSIsContainer) {
                        if ($current.Depth -lt $MaximumDepth -and $skipDirectories -notcontains $item.Name) {
                            $pending.Enqueue([pscustomobject]@{ Path=$item.FullName; Depth=$current.Depth + 1 })
                        }
                    }
                    elseif ($item.Extension -ieq '.inf') {
                        if ($files.Count -ge $MaximumInfFiles) { $truncated = $true; break }
                        $files.Add($item.FullName)
                    }
                }
            }
            catch {
                $warnings.Add("Directory could not be enumerated: $($current.Path) ($($_.Exception.Message))")
            }
        }
        $record.InfCount = $files.Count
        $scanned += $files.Count
        foreach ($file in ($files | Sort-Object)) {
            try {
                $metadata = Get-RecoveryOfflineDriverInfMetadata -Path $file
                $infArchitectures = @($metadata.Architectures)
                if ($infArchitectures.Count -gt 0 -and $infArchitectures -notcontains $Architecture) { continue }
                foreach ($target in @($DeviceTarget)) {
                    $candidate = Get-RecoveryDriverMatchCandidate -Metadata $metadata `
                        -Target $target -Architecture $Architecture -SourcePath $rootPath
                    if ($null -ne $candidate) { $candidateResults.Add($candidate) }
                }
            }
            catch {
                $warnings.Add("INF could not be inspected and was skipped: $file ($($_.Exception.Message))")
            }
        }
    }
    if ($truncated) {
        $warnings.Add("The search stopped after $MaximumInfFiles INF files; narrow the source folder to search the rest.")
    }
    $ranked = @($candidateResults.ToArray() | Sort-Object `
            @{Expression='TargetPriority';Descending=$false}, `
            @{Expression='Score';Descending=$true}, `
            @{Expression='DriverDate';Descending=$true}, `
            @{Expression='Path';Descending=$false})
    return [pscustomobject][ordered]@{
        SearchedAtUtc = Get-RecoveryUtcNow
        DeviceTargets = @($DeviceTarget)
        SearchRoots = $roots.ToArray()
        InfFilesScanned = $scanned
        Truncated = $truncated
        Matches = $ranked
        Recommended = $(if ($ranked.Count -gt 0) { $ranked[0] } else { $null })
        MatchCount = $ranked.Count
        FallbackRecommended = $ranked.Count -eq 0
        Warnings = $warnings.ToArray()
    }
}

function Find-RecoveryOfflineDriver {
    <#
    .SYNOPSIS Finds and ranks compatible INFs for explicit recovery targets.

    .DESCRIPTION
    Searches only FileRepository directories belonging to discovered, accessible
    offline Windows installations. It reads INF metadata and returns candidates;
    it never loads a driver and never treats a directory as an instruction to
    load every INF.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$WindowsInstallation,
        [Parameter(Mandatory)][object[]]$DeviceTarget,
        [ValidateSet('amd64','arm64','x86')][string]$Architecture = 'amd64'
    )
    $candidateResults = New-Object System.Collections.Generic.List[object]
    $warnings = New-Object System.Collections.Generic.List[string]
    $installations = New-Object System.Collections.Generic.List[object]

    foreach ($installation in @($WindowsInstallation)) {
        $windowsPath = [string](Get-RecoveryDriverProperty $installation 'WindowsPath')
        $isAccessible = Get-RecoveryDriverProperty $installation 'IsAccessible'
        if ([string]::IsNullOrWhiteSpace($windowsPath) -or $isAccessible -eq $false) {
            $warnings.Add('An offline Windows installation was inaccessible and was skipped.')
            continue
        }
        $store = Join-Path $windowsPath 'System32\DriverStore\FileRepository'
        $record = [pscustomobject][ordered]@{
            WindowsPath = $windowsPath
            DriverStorePath = $store
            IsAccessible = $false
            InfCount = 0
        }
        $installations.Add($record)
        try {
            if (-not (Test-Path -LiteralPath $store -PathType Container)) {
                $warnings.Add("Offline Driver Store was not found: $store")
                continue
            }
            $files = @(Get-ChildItem -LiteralPath $store -Filter '*.inf' -File `
                    -Recurse -ErrorAction Stop | Sort-Object FullName)
            $record.IsAccessible = $true
            $record.InfCount = $files.Count
        }
        catch {
            $warnings.Add("Offline Driver Store could not be enumerated: $store ($($_.Exception.Message))")
            continue
        }
        foreach ($file in $files) {
            try {
                $metadata = Get-RecoveryOfflineDriverInfMetadata -Path $file.FullName
                $infArchitectures = @($metadata.Architectures)
                if ($infArchitectures.Count -gt 0 -and
                        $infArchitectures -notcontains $Architecture) { continue }
                foreach ($target in @($DeviceTarget)) {
                    $candidate = Get-RecoveryDriverMatchCandidate -Metadata $metadata `
                        -Target $target -Architecture $Architecture -SourcePath $windowsPath
                    if ($null -ne $candidate) { $candidateResults.Add($candidate) }
                }
            }
            catch {
                $warnings.Add("INF could not be inspected and was skipped: $($file.FullName) ($($_.Exception.Message))")
            }
        }
    }
    $ranked = @($candidateResults.ToArray() | Sort-Object `
            @{Expression='TargetPriority';Descending=$false}, `
            @{Expression='Score';Descending=$true}, `
            @{Expression='DriverDate';Descending=$true}, `
            @{Expression='WindowsPath';Descending=$false}, `
            @{Expression='Path';Descending=$false})
    return [pscustomobject][ordered]@{
        SearchedAtUtc = Get-RecoveryUtcNow
        DeviceTargets = @($DeviceTarget)
        WindowsInstallations = $installations.ToArray()
        Matches = $ranked
        Recommended = $(if ($ranked.Count -gt 0) { $ranked[0] } else { $null })
        MatchCount = $ranked.Count
        FallbackRecommended = $ranked.Count -eq 0
        Warnings = $warnings.ToArray()
    }
}

function Find-RecoveryOfflineNetworkDriver {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object[]]$WindowsInstallation,
        [Parameter(Mandatory)][object[]]$HardwareCandidate
    )
    $targets = @($HardwareCandidate | ForEach-Object {
            [pscustomobject][ordered]@{
                InstanceId=Get-RecoveryDriverProperty $_ 'InstanceId'
                FriendlyName=$(if (Get-RecoveryDriverProperty $_ 'Name') {
                        Get-RecoveryDriverProperty $_ 'Name'
                    } else { Get-RecoveryDriverProperty $_ 'FriendlyName' })
                Category='Network'; Priority=1; ExpectedInfClass='Net'
                HardwareIds=@(Get-RecoveryDriverProperty $_ 'HardwareIds')
                CompatibleIds=@(Get-RecoveryDriverProperty $_ 'CompatibleIds')
            }
        })
    $result = Find-RecoveryOfflineDriver -WindowsInstallation $WindowsInstallation `
        -DeviceTarget $targets -Architecture amd64
    $result | Add-Member -NotePropertyName HardwareIds -NotePropertyValue `
        @($targets | ForEach-Object { @($_.HardwareIds) } | Select-Object -Unique)
    $result | Add-Member -NotePropertyName CompatibleIds -NotePropertyValue `
        @($targets | ForEach-Object { @($_.CompatibleIds) } | Select-Object -Unique)
    return $result
}

function New-RecoveryDriverLoadPlan {
    <#
    .SYNOPSIS
    Creates a content-bound plan for loading only top-level INF files.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Path,
        [string[]]$HardwareId = @(),
        [Guid]$OperationId = [Guid]::NewGuid()
    )

    if ($null -eq (Get-RecoveryDriverLoader)) {
        throw 'drvload.exe is unavailable in this runtime.'
    }
    $snapshot = Get-RecoveryDriverInfSnapshot `
        -Path $Path -HardwareId $HardwareId
    $mutations = New-Object System.Collections.Generic.List[object]
    $sequence = 1
    foreach ($inf in @($snapshot.InfFiles)) {
        $mutations.Add([pscustomobject][ordered]@{
                Sequence = $sequence
                Action = 'LoadRuntimeDriver'
                Target = $inf.Path
                Effect = 'Load this exact INF into the active WinPE session.'
            })
        $sequence++
    }
    $leaf = Split-Path -Leaf $snapshot.SelectedPath
    $matchedCount = @($snapshot.InfFiles | Where-Object {
            @($_.MatchedHardwareIds).Count -gt 0
        }).Count
    $hardwareMatchState = if ($snapshot.HardwareIds.Count -eq 0) {
        'NotRequested'
    }
    elseif ($matchedCount -gt 0) { 'Matched' }
    else { 'NoMatch' }
    $warnings = New-Object System.Collections.Generic.List[string]
    $warnings.Add('Drivers affect only the active WinPE session. Subdirectories are not scanned.')
    if ($hardwareMatchState -eq 'NoMatch') {
        $warnings.Add('No selected INF text matched the supplied hardware IDs; review before confirming.')
    }
    return New-RecoveryOperationPlan `
        -OperationId $OperationId `
        -OperationType 'RuntimeDriverLoad' `
        -IsMutating $true `
        -ProviderId 'microsoft.drvload' `
        -Parameters @{
            DirectoryPath = $snapshot.DirectoryPath
            SelectedPath = $snapshot.SelectedPath
            SelectionType = $snapshot.SelectionType
            InfFiles = @($snapshot.InfFiles)
            HardwareIds = @($snapshot.HardwareIds)
            HardwareMatchState = $hardwareMatchState
            Recursive = $false
            RequiredConfirmation = "LOAD DRIVERS $leaf"
        } `
        -PlannedMutations $mutations.ToArray() `
        -Warnings $warnings.ToArray()
}

function Invoke-RecoveryNativeDriverLoad {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][string]$LoaderPath,
        [Parameter(Mandatory)][string]$InfPath
    )

    $output = @(& $LoaderPath $InfPath 2>&1)
    return [pscustomobject][ordered]@{
        ExitCode = $LASTEXITCODE
        Output = @($output | ForEach-Object { [string]$_ })
    }
}

function Invoke-RecoveryDriverPnpRediscovery {
    [CmdletBinding()]
    param()
    $pnputil = Get-Command pnputil.exe -ErrorAction SilentlyContinue
    if ($null -eq $pnputil) {
        return [pscustomobject]@{ Attempted=$false; Succeeded=$false
            Detail='pnputil.exe is unavailable.' }
    }
    $output = @(& $pnputil.Source '/scan-devices' 2>&1)
    return [pscustomobject]@{ Attempted=$true; Succeeded=$LASTEXITCODE -eq 0
        Detail=(@($output | ForEach-Object { [string]$_ }) -join ' ').Trim() }
}

function Invoke-RecoveryDriverDeviceRestart {
    <# Session-only: restarts one device so a freshly registered dependency is picked up. #>
    [CmdletBinding()]
    param ([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$InstanceId)
    $pnputil = Get-Command pnputil.exe -ErrorAction SilentlyContinue
    if ($null -eq $pnputil) { return [pscustomobject]@{ Attempted=$false; Succeeded=$false } }
    [void](@(& $pnputil.Source '/restart-device' $InstanceId 2>&1))
    return [pscustomobject]@{ Attempted=$true; Succeeded=$LASTEXITCODE -eq 0 }
}

function Get-RecoveryDriverTargetState {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$InstanceId,
        [object[]]$Device = @((Get-RecoveryDetectedDevice))
    )
    $matchesForDevice = @($Device | Where-Object {
            [string]::Equals([string](Get-RecoveryDriverProperty $_ 'InstanceId'),
                $InstanceId, [StringComparison]::OrdinalIgnoreCase)
        })
    if ($matchesForDevice.Count -eq 0) {
        return [pscustomobject][ordered]@{ InstanceId=$InstanceId
            State='NotPresent'; Functional=$false; ProblemCode=$null
            Status=$null; Device=$null }
    }
    $deviceRecord = $matchesForDevice[0]
    $problem = Get-RecoveryDriverProperty $deviceRecord 'ProblemCode'
    $status = [string](Get-RecoveryDriverProperty $deviceRecord 'Status')
    $functional = $null -ne $problem -and [int]$problem -eq 0 -and
        $status -notmatch '(?i)^error$'
    $state = if ([int]$problem -eq 28) { 'MissingDriver' }
        elseif ($functional) { 'DeviceStarted' }
        else { 'PresentWithProblem' }
    return [pscustomobject][ordered]@{ InstanceId=$InstanceId; State=$state
        Functional=$functional; ProblemCode=$problem; Status=$status
        Device=$deviceRecord }
}

function Invoke-RecoveryAutomaticDriverRecovery {
    <#
    .SYNOPSIS Loads ranked, compatible offline drivers and verifies PnP state after each attempt.
    .DESCRIPTION This runtime-only workflow revalidates every INF hash, never
    loads an unranked package, and never changes disks.
    #>
    [CmdletBinding(DefaultParameterSetName='OfflineWindows')]
    param (
        [Parameter(Mandatory, ParameterSetName='OfflineWindows')][AllowEmptyCollection()][object[]]$WindowsInstallation,
        # Explicit external roots (for example a technician-selected USB drive),
        # searched recursively instead of an offline Windows Driver Store.
        [Parameter(Mandatory, ParameterSetName='ExternalMedia')][ValidateNotNullOrEmpty()][string[]]$SearchRoot,
        [object[]]$DeviceTarget = @(),
        [ValidateSet('amd64','arm64','x86')][string]$Architecture = 'amd64',
        [ValidateRange(1, 50)][int]$MaximumCandidatesPerDevice = 10,
        [switch]$IncludeOther
    )

    $started = Get-RecoveryUtcNow
    $loader = Get-RecoveryDriverLoader
    if ($null -eq $loader) { throw 'drvload.exe is unavailable in this runtime.' }
    $targets = @(if ($PSBoundParameters.ContainsKey('DeviceTarget')) {
            @($DeviceTarget)
        } else {
            @(Get-RecoveryDriverRecoveryTarget -IncludeOther:$IncludeOther)
        })
    if ($targets.Count -eq 0) {
        return [pscustomobject][ordered]@{
            SchemaId='winpe-recovery.automatic-driver-recovery';SchemaVersion='1.0'
            StartedAtUtc=$started;CompletedAtUtc=Get-RecoveryUtcNow
            Status='NothingToDo';TargetCount=0;RecoveredCount=0
            AlreadyFunctionalCount=0;FailedCount=0
            Search=[pscustomobject]@{Matches=@();MatchCount=0;Warnings=@()}
            Devices=@()
        }
    }
    $search = if ($PSCmdlet.ParameterSetName -eq 'ExternalMedia') {
        Find-RecoveryExternalDriver -SearchRoot $SearchRoot `
            -DeviceTarget $targets -Architecture $Architecture
    }
    else {
        Find-RecoveryOfflineDriver -WindowsInstallation $WindowsInstallation `
            -DeviceTarget $targets -Architecture $Architecture
    }
    $deviceResults = New-Object System.Collections.Generic.List[object]
    foreach ($target in $targets) {
        $instanceId = [string](Get-RecoveryDriverProperty $target 'InstanceId')
        $before = Get-RecoveryDriverTargetState -InstanceId $instanceId
        if ($before.Functional) {
            $deviceResults.Add([pscustomobject][ordered]@{
                    Target=$target; State='AlreadyFunctional'; Before=$before
                    Candidates=@(); Attempts=@(); SuccessfulDriver=$null; After=$before
                })
            continue
        }
        $candidates = @($search.Matches | Where-Object {
                [string]::Equals([string]$_.TargetInstanceId, $instanceId,
                    [StringComparison]::OrdinalIgnoreCase)
            } | Group-Object Path | ForEach-Object { $_.Group[0] } |
            Select-Object -First $MaximumCandidatesPerDevice)
        $attempts = New-Object System.Collections.Generic.List[object]
        $successfulDriver = $null
        $after = $before
        for ($index=0; $index -lt $candidates.Count; $index++) {
            $candidate = $candidates[$index]
            $attemptStarted = Get-RecoveryUtcNow
            $native = $null; $loadError = $null
            try {
                $freshHash = (Get-FileHash -LiteralPath $candidate.Path `
                    -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
                if (-not $freshHash.Equals([string]$candidate.Sha256,
                        [StringComparison]::OrdinalIgnoreCase)) {
                    throw 'INF content changed after candidate ranking.'
                }
                $native = Invoke-RecoveryNativeDriverLoad `
                    -LoaderPath $loader.Source -InfPath $candidate.Path
            }
            catch { $loadError = $_.Exception.Message }
            $rescan = Invoke-RecoveryDriverPnpRediscovery
            $after = Get-RecoveryDriverTargetState -InstanceId $instanceId
            if (-not $after.Functional -and $null -ne $native -and [int]$native.ExitCode -eq 0) {
                [void](Invoke-RecoveryDriverDeviceRestart -InstanceId $instanceId)
                $after = Get-RecoveryDriverTargetState -InstanceId $instanceId
            }
            $verified = [bool]$after.Functional
            $attempts.Add([pscustomobject][ordered]@{
                    AttemptNumber=$index + 1; Candidate=$candidate
                    StartedAtUtc=$attemptStarted; CompletedAtUtc=Get-RecoveryUtcNow
                    DrvloadSucceeded=$null -ne $native -and [int]$native.ExitCode -eq 0
                    DrvloadExitCode=$(if ($null -ne $native) {[int]$native.ExitCode} else {$null})
                    DrvloadOutput=$(if ($null -ne $native) {@($native.Output)} else {@()})
                    Error=$loadError; PnpRediscovery=$rescan
                    DeviceStateAfter=$after; VerificationSucceeded=$verified
                })
            if ($verified) { $successfulDriver=$candidate; break }
        }
        $deviceResults.Add([pscustomobject][ordered]@{
                Target=$target
                State=$(if ($null -ne $successfulDriver) {'Recovered'}
                    elseif ($candidates.Count -eq 0) {'NoCompatibleDriver'}
                    else {'CandidatesExhausted'})
                Before=$before; Candidates=$candidates; Attempts=$attempts.ToArray()
                SuccessfulDriver=$successfulDriver; After=$after
            })
    }
    $recovered = @($deviceResults | Where-Object State -eq 'Recovered').Count
    $already = @($deviceResults | Where-Object State -eq 'AlreadyFunctional').Count
    $failed = @($deviceResults | Where-Object {
            $_.State -in @('NoCompatibleDriver','CandidatesExhausted') }).Count
    return [pscustomobject][ordered]@{
        SchemaId='winpe-recovery.automatic-driver-recovery'; SchemaVersion='1.0'
        StartedAtUtc=$started; CompletedAtUtc=Get-RecoveryUtcNow
        Status=$(if ($targets.Count -eq 0) {'NothingToDo'}
            elseif ($failed -eq 0) {'Succeeded'}
            elseif ($recovered -gt 0) {'SucceededWithWarnings'} else {'Failed'})
        TargetCount=$targets.Count; RecoveredCount=$recovered
        AlreadyFunctionalCount=$already; FailedCount=$failed
        Search=$search; Devices=$deviceResults.ToArray()
    }
}

function Invoke-RecoveryDriverLoad {
    <#
    .SYNOPSIS
    Loads a content-revalidated INF set, optionally after exact confirmation.
    .DESCRIPTION
    Runtime driver loading is a low-risk, session-only action confined to the
    current WinPE RAM disk and reset on reboot. Retain legacy confirmation
    validation when a caller supplies one, but do not require a
    destructive-style technician challenge. The fresh path/hash comparison
    below remains authoritative before every load regardless.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$Plan,
        [AllowNull()][object]$Challenge = $null,
        [Guid]$ConfirmedPlanId = [Guid]::Empty,
        [AllowEmptyString()][string]$ConfirmationText = ''
    )

    if ($null -ne $Challenge) {
        [void](Test-RecoveryOperationConfirmation `
            -OperationPlan $Plan `
            -Challenge $Challenge `
            -ConfirmedPlanId $ConfirmedPlanId `
            -ConfirmationText $ConfirmationText)
    }
    if ([string]$Plan.OperationType -ne 'RuntimeDriverLoad' -or
            [string]$Plan.ProviderId -ne 'microsoft.drvload') {
        throw 'The supplied plan is not a supported runtime driver-load plan.'
    }
    $loader = Get-RecoveryDriverLoader
    if ($null -eq $loader) { throw 'drvload.exe became unavailable before execution.' }
    $fresh = Get-RecoveryDriverInfSnapshot `
        -Path $Plan.Parameters.SelectedPath `
        -HardwareId @($Plan.Parameters.HardwareIds)
    $planned = @($Plan.Parameters.InfFiles)
    if ($fresh.InfFiles.Count -ne $planned.Count) {
        throw 'The INF set changed after confirmation; simulate again.'
    }
    for ($index = 0; $index -lt $planned.Count; $index++) {
        if (-not ([string]$fresh.InfFiles[$index].Path).Equals(
                [string]$planned[$index].Path, [StringComparison]::OrdinalIgnoreCase) -or
                -not ([string]$fresh.InfFiles[$index].Sha256).Equals(
                [string]$planned[$index].Sha256, [StringComparison]::OrdinalIgnoreCase)) {
            throw 'An INF path or content hash changed after confirmation; simulate again.'
        }
    }

    $results = New-Object System.Collections.Generic.List[object]
    foreach ($inf in @($fresh.InfFiles)) {
        try {
            $native = Invoke-RecoveryNativeDriverLoad `
                -LoaderPath $loader.Source -InfPath $inf.Path
            $results.Add([pscustomobject][ordered]@{
                    Path = $inf.Path
                    Sha256 = $inf.Sha256
                    Succeeded = [int]$native.ExitCode -eq 0
                    ExitCode = [int]$native.ExitCode
                    Output = @($native.Output)
                    Error = $null
                })
        }
        catch {
            $results.Add([pscustomobject][ordered]@{
                    Path = $inf.Path
                    Sha256 = $inf.Sha256
                    Succeeded = $false
                    ExitCode = $null
                    Output = @()
                    Error = $_.Exception.Message
                })
        }
    }
    $failed = @($results | Where-Object { -not $_.Succeeded })
    return [pscustomobject][ordered]@{
        LoadedAtUtc = Get-RecoveryUtcNow
        DirectoryPath = $fresh.DirectoryPath
        HardwareIds = @($fresh.HardwareIds)
        Recursive = $false
        Status = $(if ($failed.Count -eq 0) { 'Succeeded' }
            elseif ($failed.Count -eq $results.Count) { 'Failed' }
            else { 'SucceededWithWarnings' })
        AttemptedCount = $results.Count
        SucceededCount = $results.Count - $failed.Count
        FailedCount = $failed.Count
        Results = $results.ToArray()
    }
}


function Initialize-RecoveryDriverLoading {
    <#
    .SYNOPSIS
    Performs the initial read-only installed-driver inventory.
    #>
    [CmdletBinding()]
    param()

    return Get-RecoveryDriverInventory
}


Export-ModuleMember -Function @(
    'Find-RecoveryExternalDriver'
    'Find-RecoveryOfflineDriver'
    'Find-RecoveryOfflineNetworkDriver'
    'Get-RecoveryDetectedDevice'
    'Get-RecoveryDriver'
    'Get-RecoveryDriverInventory'
    'Get-RecoveryDriverRecoveryTarget'
    'Initialize-RecoveryDriverLoading'
    'Invoke-RecoveryAutomaticDriverRecovery'
    'Invoke-RecoveryDriverLoad'
    'New-RecoveryDriverLoadPlan'
)
