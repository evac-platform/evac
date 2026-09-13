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
        HardwareIds = $ids
    }
}

function Find-RecoveryOfflineNetworkDriver {
    <#
    .SYNOPSIS Finds and ranks compatible NIC INFs in explicit offline Windows installations.

    .DESCRIPTION
    Searches only FileRepository directories belonging to discovered, accessible
    offline Windows installations. It reads INF metadata and returns candidates;
    it never loads a driver and never treats a directory as an instruction to
    load every INF.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object[]]$WindowsInstallation,
        [Parameter(Mandatory)][object[]]$HardwareCandidate
    )

    $hardwareIds = @($HardwareCandidate | ForEach-Object {
            @((Get-RecoveryDriverProperty $_ 'HardwareIds'))
        } | ForEach-Object { ConvertTo-RecoveryDriverId $_ } |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
        Select-Object -Unique)
    $compatibleIds = @($HardwareCandidate | ForEach-Object {
            @((Get-RecoveryDriverProperty $_ 'CompatibleIds'))
        } | ForEach-Object { ConvertTo-RecoveryDriverId $_ } |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
        Select-Object -Unique)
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
                if ([string]$metadata.Class -notmatch '^(?i)net$') { continue }
                $bestScore = 0
                $kind = $null
                $matchedDeviceId = $null
                $matchedInfId = $null
                foreach ($infId in @($metadata.HardwareIds)) {
                    foreach ($id in $hardwareIds) {
                        if ($infId -eq $id -and $bestScore -lt 300) {
                            $bestScore=300; $kind='ExactHardwareId'
                            $matchedDeviceId=$id; $matchedInfId=$infId
                        }
                        elseif (($id.StartsWith($infId + '&') -or
                                $infId.StartsWith($id + '&')) -and $bestScore -lt 100) {
                            $bestScore=100; $kind='CompatibleHardwarePrefix'
                            $matchedDeviceId=$id; $matchedInfId=$infId
                        }
                    }
                    foreach ($id in $compatibleIds) {
                        if ($infId -eq $id -and $bestScore -lt 200) {
                            $bestScore=200; $kind='ExactCompatibleId'
                            $matchedDeviceId=$id; $matchedInfId=$infId
                        }
                    }
                }
                if ($bestScore -eq 0) { continue }
                $candidateResults.Add([pscustomobject][ordered]@{
                        Path = $metadata.Path
                        WindowsPath = $windowsPath
                        Score = $bestScore
                        MatchKind = $kind
                        MatchedDeviceId = $matchedDeviceId
                        MatchedInfId = $matchedInfId
                        Provider = $metadata.Provider
                        DriverVersion = $metadata.DriverVersion
                        Sha256 = (Get-FileHash -LiteralPath $metadata.Path `
                                -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
                    })
            }
            catch {
                $warnings.Add("INF could not be inspected and was skipped: $($file.FullName) ($($_.Exception.Message))")
            }
        }
    }
    $ranked = @($candidateResults.ToArray() | Sort-Object `
            @{Expression='Score';Descending=$true}, `
            @{Expression='WindowsPath';Descending=$false}, `
            @{Expression='Path';Descending=$false})
    return [pscustomobject][ordered]@{
        SearchedAtUtc = Get-RecoveryUtcNow
        HardwareIds = $hardwareIds
        CompatibleIds = $compatibleIds
        WindowsInstallations = $installations.ToArray()
        Matches = $ranked
        Recommended = $(if ($ranked.Count -gt 0) { $ranked[0] } else { $null })
        MatchCount = $ranked.Count
        FallbackRecommended = $ranked.Count -eq 0
        Warnings = $warnings.ToArray()
    }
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

function Invoke-RecoveryDriverLoad {
    <#
    .SYNOPSIS
    Loads the exact confirmed INF set after content revalidation.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$Plan,
        [Parameter(Mandatory)][object]$Challenge,
        [Parameter(Mandatory)][Guid]$ConfirmedPlanId,
        [Parameter(Mandatory)][AllowEmptyString()][string]$ConfirmationText
    )

    [void](Test-RecoveryOperationConfirmation `
        -OperationPlan $Plan `
        -Challenge $Challenge `
        -ConfirmedPlanId $ConfirmedPlanId `
        -ConfirmationText $ConfirmationText)
    if ([string]$Plan.OperationType -ne 'RuntimeDriverLoad' -or
            [string]$Plan.ProviderId -ne 'microsoft.drvload') {
        throw 'The confirmed plan is not a supported runtime driver-load plan.'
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
    'Find-RecoveryOfflineNetworkDriver'
    'Get-RecoveryDetectedDevice'
    'Get-RecoveryDriver'
    'Get-RecoveryDriverInventory'
    'Initialize-RecoveryDriverLoading'
    'Invoke-RecoveryDriverLoad'
    'New-RecoveryDriverLoadPlan'
)
