function Get-PrimeTuiPageDefinitions {
    [CmdletBinding()]
    param()

    return @(
        [pscustomobject]@{ Id = 'home'; Title = 'Home / Platform Status'; Command = 'platform.status'; Wired = $true; CacheSeconds = 15 }
        [pscustomobject]@{ Id = 'storage'; Title = 'Storage Inventory'; Command = 'storage.inventory'; Wired = $true; CacheSeconds = 20 }
        [pscustomobject]@{ Id = 'network'; Title = 'Network Inventory'; Command = 'network.inventory'; Wired = $true; CacheSeconds = 15 }
        [pscustomobject]@{ Id = 'drivers'; Title = 'Automatic Driver Recovery / Inventory'; Command = 'drivers.inventory'; Wired = $true; CacheSeconds = 0 }
        [pscustomobject]@{ Id = 'diagnostics'; Title = 'Diagnostics Inventory'; Command = 'diagnostics.inventory'; Wired = $true; CacheSeconds = 30 }
        [pscustomobject]@{ Id = 'providers'; Title = 'Imaging Providers'; Command = 'imaging.providers'; Wired = $true; CacheSeconds = 300 }
        [pscustomobject]@{ Id = 'images'; Title = 'Images'; Command = 'images.catalog'; Wired = $true; CacheSeconds = 0 }
        [pscustomobject]@{ Id = 'capture'; Title = 'Capture'; Command = 'capture.simulate'; Wired = $true; CacheSeconds = 0 }
        [pscustomobject]@{ Id = 'deploy'; Title = 'Deploy Generalized Image'; Command = 'deployment.simulate'; Wired = $true; CacheSeconds = 0 }
        [pscustomobject]@{ Id = 'boot-repair'; Title = 'Boot Repair Plan'; Command = 'boot-repair.diagnose'; Wired = $true; CacheSeconds = 0 }
        [pscustomobject]@{ Id = 'layout'; Title = 'Bare-Metal Layout Plan'; Command = 'layout.simulate'; Wired = $true; CacheSeconds = 0 }
        [pscustomobject]@{ Id = 'tools'; Title = 'Open Diagnostic PowerShell'; Command = 'platform.diagnostic-shell'; Wired = $true; CacheSeconds = 0 }
        [pscustomobject]@{ Id = 'command-prompt'; Title = 'Open Command Prompt'; Command = 'platform.command-shell'; Wired = $true; CacheSeconds = 0 }
        [pscustomobject]@{ Id = 'time'; Title = 'Time & Date'; Command = 'platform.status'; Wired = $true; CacheSeconds = 0 }
        [pscustomobject]@{ Id = 'analytics'; Title = 'Dump Analytics'; Command = 'analytics.destinations'; Wired = $true; CacheSeconds = 0 }
        [pscustomobject]@{ Id = 'restore'; Title = 'Restore Windows Volume'; Command = 'restore.simulate'; Wired = $true; CacheSeconds = 0 }
        [pscustomobject]@{ Id = 'browse-files'; Title = 'Browse Files'; Command = 'tools.browse-files'; Wired = $true; CacheSeconds = 0 }
        [pscustomobject]@{ Id = 'wifi'; Title = 'Connect to Wi-Fi'; Command = 'network.wifi.discover'; Wired = $true; CacheSeconds = 0 }
        [pscustomobject]@{ Id = 'browser'; Title = 'Open Web Browser (Chromium)'; Command = 'tools.browser'; Wired = $true; CacheSeconds = 0 }
        [pscustomobject]@{ Id = 'restore-mrimg'; Title = 'Restore Macrium Reflect Image (.mrimg)'; Command = 'restore.macrium.images'; Wired = $true; CacheSeconds = 0 }
        [pscustomobject]@{ Id = 'wipe-disk'; Title = 'Wipe Disk (clear partitions)'; Command = 'storage.wipe.targets'; Wired = $true; CacheSeconds = 0 }
        [pscustomobject]@{ Id = 'restore-vhdx'; Title = 'Restore VHDX to Disk'; Command = 'restore.vhdx.images'; Wired = $true; CacheSeconds = 0 }
        [pscustomobject]@{ Id = 'capture-vhdx'; Title = 'Capture Whole Disks to VHDX (Server to VM)'; Command = 'capture.vhdx.inventory'; Wired = $true; CacheSeconds = 0 }
    )
}

function Get-PrimeTuiMenuDefinitions {
    <#
    .SYNOPSIS
    The menu tree. Pages stay a flat registry (Get-PrimeTuiPageDefinitions);
    menus only decide which pages are listed where. An item whose id names a
    menu opens that submenu. Add future deployment workflows to
    menu-deployment.
    #>
    [CmdletBinding()]
    param()

    return @(
        [pscustomobject]@{ Id = 'root'; Title = 'Main Menu'
            Items = @('menu-capture', 'menu-deployment', 'tools', 'command-prompt',
                'menu-tools', 'menu-system') }
        [pscustomobject]@{ Id = 'menu-capture'; Title = 'Capture'
            Items = @('capture', 'capture-vhdx') }
        [pscustomobject]@{ Id = 'menu-deployment'; Title = 'Deployment'
            Items = @('restore', 'restore-mrimg', 'restore-vhdx', 'deploy', 'layout') }
        [pscustomobject]@{ Id = 'menu-system'; Title = 'System Information'
            Items = @('home', 'storage', 'network', 'diagnostics', 'providers', 'images', 'analytics') }
        [pscustomobject]@{ Id = 'menu-tools'; Title = 'Maintenance & Tools'
            Items = @('boot-repair', 'drivers', 'time', 'browser', 'wipe-disk', 'browse-files', 'wifi') }
    )
}

function Get-PrimeTuiMenuItems {
    <#
    .SYNOPSIS
    Returns the items listed in the state's current menu, in display order.
    #>
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    $menus = @(Get-PrimeTuiMenuDefinitions)
    $menuId = [string](Get-PrimeTuiPropertyValue $State 'MenuId' 'root')
    $menu = @($menus | Where-Object Id -eq $menuId)
    if ($menu.Count -ne 1) { throw "Unknown TUI menu: $menuId" }
    $items = foreach ($itemId in @($menu[0].Items)) {
        $submenu = @($menus | Where-Object Id -eq $itemId)
        if ($submenu.Count -eq 1) {
            [pscustomobject]@{ Id = $itemId; Title = ($submenu[0].Title + ' >')
                Kind = 'Menu'; CacheSeconds = 0 }
            continue
        }
        $page = @($State.Pages | Where-Object Id -eq $itemId)
        if ($page.Count -ne 1) { throw "Menu $menuId lists unknown page: $itemId" }
        [pscustomobject]@{ Id = $itemId; Title = [string]$page[0].Title
            Kind = 'Page'; CacheSeconds = [int]$page[0].CacheSeconds }
    }
    return @($items)
}

function Get-PrimeTuiSelectedItem {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$State)

    return @(Get-PrimeTuiMenuItems -State $State)[$State.SelectedIndex]
}

function Set-PrimeTuiMenuSelection {
    <#
    .SYNOPSIS
    Moves the selection to a page or submenu id, switching to the menu that
    lists it. Does not open anything.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [Parameter(Mandatory)][string]$ItemId
    )

    $owner = @(Get-PrimeTuiMenuDefinitions | Where-Object { $_.Items -contains $ItemId })
    if ($owner.Count -lt 1) { throw "No TUI menu lists: $ItemId" }
    Set-PrimeTuiStateValue $State 'MenuId' ([string]$owner[0].Id)
    $State.SelectedIndex = [array]::IndexOf(@($owner[0].Items), $ItemId)
    return $State
}

function Open-PrimeTuiMenu {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$State,
        [Parameter(Mandatory)][string]$MenuId
    )

    $menu = @(Get-PrimeTuiMenuDefinitions | Where-Object Id -eq $MenuId)
    if ($menu.Count -ne 1) { throw "Unknown TUI menu: $MenuId" }
    Set-PrimeTuiStateValue $State 'MenuId' $MenuId
    $State.SelectedIndex = 0
    $State.CurrentPageId = $MenuId
    Set-PrimeTuiStateValue $State 'LastLoad' $null
    $items = @(Get-PrimeTuiMenuItems -State $State)
    $State.CurrentViewModel = [pscustomobject][ordered]@{
        PageId = $MenuId
        Title = [string]$menu[0].Title
        Status = 'Menu'
        Lines = @($items | ForEach-Object { $_.Title }) + @('', 'Esc returns to the main menu.')
    }
    return $State
}

function New-PrimeTuiState {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$PlatformContext)

    $cachedConnectivity = $null
    $networkProperty = $PlatformContext.PSObject.Properties['NetworkConnectivity']
    if ($null -ne $networkProperty) { $cachedConnectivity = $networkProperty.Value }
    if ($null -eq $cachedConnectivity) {
        $inventoryProperty = $PlatformContext.PSObject.Properties['Networking']
        $inventory = if ($null -eq $inventoryProperty) {
            [pscustomobject]@{ Adapters=@(); IPConfigurations=@() }
        }
        else { $inventoryProperty.Value }
        if ($null -eq $inventory -or
                $null -eq $inventory.PSObject.Properties['Adapters']) {
            $inventory = [pscustomobject]@{ Adapters=@(); IPConfigurations=@() }
        }
        $cachedConnectivity = Prime.Networking\Resolve-PrimeNetworkConnectivityState `
            -Inventory $inventory
    }
    return [pscustomobject][ordered]@{
        PlatformContext = $PlatformContext
        Pages = @(Get-PrimeTuiPageDefinitions)
        MenuId = 'root'
        SelectedIndex = 0
        CurrentPageId = 'home'
        CurrentViewModel = $null
        NumberBuffer = ''
        LastManualAnalyticsPath = ''
        LastImageRepositoryPath = ''
        LastMessage = $null
        LastOperationResult = $null
        NetworkConnectivity = $cachedConnectivity
        DriveScan = $null
        DriveInventory = $null
        DriveScanStatus = 'Inactive'
        ConnectivityRefresh = $null
        ConnectivityRefreshIntervalSeconds = 30
        NextConnectivityRefreshAtUtc = [DateTime]::UtcNow.AddSeconds(10)
        LastClockText = $null
        PageCache = @{}
        LastLoad = $null
        LastFrame = $null
        ConnectivityRunspace = $null
        RenderedLineCount = 0
        RenderInitialized = $false
        ExitAction = $null
        IsRunning = $true
    }
}

function ConvertTo-PrimeTuiContentLines {
    [CmdletBinding()]
    param ([AllowNull()][object]$InputObject)

    if ($null -eq $InputObject) {
        return @('(none)')
    }
    if ($InputObject -is [string] -or $InputObject -is [ValueType]) {
        return @([string]$InputObject)
    }
    if ($InputObject -is [System.Collections.IDictionary]) {
        return @($InputObject.Keys | ForEach-Object {
                '{0}: {1}' -f $_, [string]$InputObject[$_]
            })
    }
    if ($InputObject -is [System.Collections.IEnumerable]) {
        $items = @($InputObject)
        if ($items.Count -eq 0) { return @('(none)') }
        return @($items | ForEach-Object {
                $properties = @($_.PSObject.Properties | Where-Object {
                        $_.MemberType -in @('NoteProperty', 'Property')
                    } | Select-Object -First 5)
                if ($properties.Count -eq 0) { return ('- {0}' -f [string]$_) }
                '- ' + (($properties | ForEach-Object {
                            '{0}={1}' -f $_.Name, [string]$_.Value
                        }) -join '; ')
            })
    }
    $properties = @($InputObject.PSObject.Properties | Where-Object {
            $_.MemberType -in @('NoteProperty', 'Property')
        })
    if ($properties.Count -eq 0) { return @([string]$InputObject) }
    return @($properties | ForEach-Object {
            $value = $_.Value
            if ($null -eq $value) { $text = '(none)' }
            elseif ($value -is [string] -or $value -is [ValueType]) {
                $text = [string]$value
            }
            else { $text = (@($value).Count).ToString() + ' item(s)' }
            '{0}: {1}' -f $_.Name, $text
        })
}

function Format-PrimeTuiByteSize {
    param ([AllowNull()][object]$Bytes)
    if ($null -eq $Bytes) { return '?' }
    return ('{0:N1} GiB' -f ([double]$Bytes / 1GB))
}

function Get-PrimeTuiPropertyValue {
    param (
        [AllowNull()][object]$InputObject,
        [Parameter(Mandatory)][string]$Name,
        [AllowNull()][object]$Default = $null
    )
    if ($null -eq $InputObject) { return $Default }
    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) { return $Default }
    return $property.Value
}

function Format-PrimeTuiStorageLines {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$Inventory)

    $lines = New-Object System.Collections.Generic.List[string]
    $disks = @($Inventory.Disks)
    $partitions = @($Inventory.Partitions)
    $lines.Add("Fresh snapshot: $($Inventory.DetectedAtUtc)  Disks: $($disks.Count)  Partitions: $($partitions.Count)")
    foreach ($disk in $disks) {
        $flags = @($disk.SafetyFlags | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
        $protected = @(Get-PrimeTuiPropertyValue $disk `
            'ProtectedReasons' @() | Where-Object {
                -not [string]::IsNullOrWhiteSpace([string]$_)
            })
        $lines.Add(('D{0} {1} {2} {3} {4}' -f
                $disk.DiskNumber, $disk.BusType,
                (Format-PrimeTuiByteSize $disk.SizeBytes),
                $disk.PartitionStyle, $disk.FriendlyName))
        $lines.Add(('    Health={0}/{1}  ID[{2}]={3}' -f
                $disk.HealthStatus, (@($disk.OperationalStatus) -join ','),
                $disk.IdentityKind, $disk.StableId))
        $lines.Add(('    Serial={0}  Addressable={1}  Safety={2}' -f
                $disk.SerialNumber,
                (Get-PrimeTuiPropertyValue $disk `
                    'AddressableForMutation' 'Unknown'),
                $(if ($flags.Count) { $flags -join ',' } else { 'Clear' })))
        $lines.Add(('    Protected={0}' -f $(if ($protected.Count) {
                        $protected -join ','
                    }
                    else { 'None' })))
        foreach ($partition in @($partitions | Where-Object DiskNumber -eq $disk.DiskNumber)) {
            $partitionFlags = @($partition.SafetyFlags | Where-Object {
                    -not [string]::IsNullOrWhiteSpace([string]$_)
                })
            $partitionProtected = @(Get-PrimeTuiPropertyValue $partition `
                'ProtectedReasons' @() | Where-Object {
                    -not [string]::IsNullOrWhiteSpace([string]$_)
                })
            $access = @($partition.AccessPaths | Where-Object {
                    -not [string]::IsNullOrWhiteSpace([string]$_)
                }) -join ','
            $lines.Add(('    P{0} {1} {2} {3} Free={4} Health={5}/{6}' -f
                    $partition.PartitionNumber, $access, $partition.FileSystem,
                    (Format-PrimeTuiByteSize $partition.SizeBytes),
                    (Format-PrimeTuiByteSize $partition.SizeRemainingBytes),
                    $partition.VolumeHealthStatus,
                    (@($partition.VolumeOperationalStatus) -join ',')))
            $lines.Add(('        ID[{0}]={1}  Role={2}  VolumeState={3}' -f
                    (Get-PrimeTuiPropertyValue $partition `
                        'IdentityKind' 'Unknown'), $partition.StableId,
                    (Get-PrimeTuiPropertyValue $partition `
                        'PartitionRole' 'Unknown'),
                    (Get-PrimeTuiPropertyValue $partition `
                        'VolumeSemanticState' 'Unknown')))
            $lines.Add(('        Addressable={0}  Safety={1}  Protected={2}' -f
                    (Get-PrimeTuiPropertyValue $partition `
                        'AddressableForMutation' 'Unknown'),
                    $(if ($partitionFlags.Count) {
                            $partitionFlags -join ','
                        }
                        else { 'Clear' }),
                    $(if ($partitionProtected.Count) {
                            $partitionProtected -join ','
                        }
                        else { 'None' })))
        }
    }
    return $lines.ToArray()
}

function Format-PrimeTuiStatusLines {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$Status)

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("Session: $($Status.SessionId)")
    if ($null -ne $Status.Time) {
        $legacyLocal = Get-PrimeTuiPropertyValue $Status.Time `
            'LocalTime' 'Unavailable'
        $legacyUtc = Get-PrimeTuiPropertyValue $Status.Time `
            'UtcTime' 'Unavailable'
        $runtimeLocal = Get-PrimeTuiPropertyValue $Status.Time `
            'RuntimeLocalTime' $legacyLocal
        $runtimeUtc = Get-PrimeTuiPropertyValue $Status.Time `
            'RuntimeUtcTime' $legacyUtc
        $source = Get-PrimeTuiPropertyValue $Status.Time `
            'TimeSource' 'Unknown'
        $confidence = Get-PrimeTuiPropertyValue $Status.Time `
            'TimeSourceConfidence' 'Unknown'
        $timeZoneId = Get-PrimeTuiPropertyValue $Status.Time `
            'TimeZoneId' 'Unknown'
        $trusted = Get-PrimeTuiPropertyValue $Status.Time `
            'TimestampsTrusted' $false
        $lines.Add(('Time: Local={0}  UTC={1}' -f $runtimeLocal, $runtimeUtc))
        $lines.Add(('Time source: {0}  Confidence={1}  TimestampsTrusted={2}' -f
                $source, $confidence, $trusted))
        $lines.Add(('Network sync: Attempted={0}  Succeeded={1}  Mechanism={2}' -f
                (Get-PrimeTuiPropertyValue $Status.Time `
                    'SynchronizationAttempted' $false),
                (Get-PrimeTuiPropertyValue $Status.Time `
                    'SynchronizationSucceeded' $false),
                (Get-PrimeTuiPropertyValue $Status.Time `
                    'SynchronizationMechanism' 'Unavailable')))
        $referenceUtc = Get-PrimeTuiPropertyValue $Status.Time `
            'NetworkReferenceUtcTime' $null
        if ($null -ne $referenceUtc) {
            $lines.Add(('Network reference: UTC={0}  Delta={1}  Provider={2}' -f
                    $referenceUtc,
                    (Get-PrimeTuiPropertyValue $Status.Time `
                        'NetworkTimeDelta' 'Unknown'),
                    (Get-PrimeTuiPropertyValue $Status.Time `
                        'NetworkTimeProvider' 'Unknown')))
        }
        $lines.Add(('Runtime zone: {0}  OffsetMinutes={1}  DST={2}' -f
                $timeZoneId,
                (Get-PrimeTuiPropertyValue $Status.Time `
                    'UtcOffsetMinutes' 'Unknown'),
                (Get-PrimeTuiPropertyValue $Status.Time `
                    'DstState' 'Unknown')))
        $zoneSource = [string](Get-PrimeTuiPropertyValue $Status.Time `
            'TimeZoneSource' '')
        if (-not [string]::IsNullOrWhiteSpace($zoneSource)) {
            $zoneSourceText = switch ($zoneSource) {
                'OfflineWindows' { 'offline Windows installation' }
                'NetworkLocation' {
                    'network location ({0})' -f (Get-PrimeTuiPropertyValue `
                        $Status.Time 'NetworkTimeZoneIanaId' 'unknown')
                }
                'ConfiguredDefault' { 'configured default (no Windows install or network zone)' }
                default { $zoneSource }
            }
            $lines.Add("Zone source: $zoneSourceText")
        }
        $lines.Add(('RTC interpretation: {0} ({1})' -f
                (Get-PrimeTuiPropertyValue $Status.Time `
                    'RtcInterpretation' 'Unknown'),
                (Get-PrimeTuiPropertyValue $Status.Time `
                    'RtcInterpretationState' 'Unavailable')))
        $lines.Add(('Offline Windows zone: {0}  State={1}  ExpectedOffsetMinutes={2}  DST={3}' -f
                (Get-PrimeTuiPropertyValue $Status.Time `
                    'OfflineWindowsTimeZoneId' 'Unavailable'),
                (Get-PrimeTuiPropertyValue $Status.Time `
                    'OfflineWindowsTimeZoneState' 'Unavailable'),
                (Get-PrimeTuiPropertyValue $Status.Time `
                    'OfflineWindowsExpectedUtcOffsetMinutes' 'Unknown'),
                (Get-PrimeTuiPropertyValue $Status.Time `
                    'OfflineWindowsDstState' 'Unknown')))
        if (Get-PrimeTuiPropertyValue $Status.Time `
                'OfflineWindowsTimeZoneMismatch' $false) {
            $lines.Add('WARNING: Offline Windows timezone differs from the initial runtime timezone; review timezone context and trust separately from clock correctness.')
        }
        $lines.Add(('Clock correction: Attempted={0}  Applied={1}  Source={2}  Delta={3}' -f
                (Get-PrimeTuiPropertyValue $Status.Time `
                    'ClockCorrectionAttempted' $false),
                (Get-PrimeTuiPropertyValue $Status.Time `
                    'ClockCorrectionApplied' $false),
                (Get-PrimeTuiPropertyValue $Status.Time `
                    'ClockCorrectionSource' 'None'),
                (Get-PrimeTuiPropertyValue $Status.Time `
                    'ClockCorrectionDelta' 'None')))
        foreach ($warning in @(Get-PrimeTuiPropertyValue `
                    $Status.Time 'Warnings' @())) {
            $lines.Add("WARNING: $warning")
        }
    }
    if ($null -ne $Status.Modules) {
        foreach ($module in @($Status.Modules.PSObject.Properties)) {
            $lines.Add(('Module {0}: {1} / {2}' -f $module.Name,
                    $module.Value.State, $module.Value.Reason))
            if ($null -ne $module.Value.Error) {
                $lines.Add("    ERROR: $($module.Value.Error.Message)")
            }
        }
    }
    return $lines.ToArray()
}

function Get-PrimeTuiViewModel {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$Page,
        [AllowNull()][object]$CommandResult
    )

    if (-not $Page.Wired) {
        return [pscustomobject][ordered]@{
            PageId = $Page.Id
            Title = $Page.Title
            Status = 'NotWired'
            Lines = @('This destination is not yet wired to a workflow.')
        }
    }
    $status = if ($null -eq $CommandResult) { 'Unavailable' } else {
        [string]$CommandResult.Status
    }
    $data = if ($null -eq $CommandResult) { $null } else {
        $CommandResult.Data
    }
    $errors = @()
    if ($null -ne $CommandResult -and
            $null -ne $CommandResult.PSObject.Properties['Errors']) {
        $errors = @($CommandResult.Errors)
    }
    $lines = if ($status -eq 'Failed' -and $errors.Count -gt 0) {
        @($errors | ForEach-Object {
                $detail = 'ERROR [{0}]: {1}' -f $_.Code, $_.Message
                $reason = $null
                if ([string]$_.Code -in @('Simulation.InputRejected', 'Browser.LaunchFailed')) {
                    $technical = Get-PrimeTuiPropertyValue $_ 'TechnicalDetails' ''
                    if (-not [string]::IsNullOrWhiteSpace([string]$technical)) {
                        $reason = 'Reason: ' + [string]$technical
                    }
                }
                $action = if ([string]::IsNullOrWhiteSpace(
                        [string]$_.SuggestedAction)) {
                    $null
                }
                else { 'Action: ' + [string]$_.SuggestedAction }
                @($detail, $reason, $action) | Where-Object { $null -ne $_ }
            })
    }
    elseif ($Page.Id -eq 'home' -and $null -ne $data) {
        @(Format-PrimeTuiStatusLines -Status $data)
    }
    elseif ($Page.Id -eq 'storage' -and $null -ne $data) {
        @(Format-PrimeTuiStorageLines -Inventory $data)
    }
    elseif ($Page.Id -eq 'images' -and $null -ne $data) {
        $imageLines = New-Object System.Collections.Generic.List[string]
        $entries = @($data.Entries)
        $imageLines.Add("Repository: $($data.RepositoryPath)")
        $imageLines.Add("Repository ID: $($data.RepositoryId)")
        $imageLines.Add("Image Sets: $($entries.Count)  Catalog is read-only and disposable.")
        if ($entries.Count -eq 0) {
            $imageLines.Add('(no published Image Sets)')
        }
        foreach ($entry in $entries) {
            $name = if ([string]::IsNullOrWhiteSpace([string]$entry.FriendlyName)) {
                '(unnamed)'
            }
            else { [string]$entry.FriendlyName }
            $imageLines.Add(('{0}  {1}  {2}' -f
                    $entry.State, $name, $entry.ImageSetId))
            $imageLines.Add(('    Type={0}  Format={1}  Verification={2}' -f
                    $entry.CaptureType, $entry.ImageFormat,
                    $entry.VerificationStatus))
            if (-not [string]::IsNullOrWhiteSpace([string]$entry.Reason)) {
                $imageLines.Add("    Reason=$($entry.Reason)")
            }
        }
        $imageLines.ToArray()
    }
    elseif ($Page.Id -eq 'capture' -and $null -ne $data) {
        $captureLines = New-Object System.Collections.Generic.List[string]
        $captureLines.Add('SIMULATION ONLY - no capture was executed and this plan is not retained by the TUI.')
        $captureLines.Add("Plan: $($data.OperationId)  Provider=$($data.ProviderId)")
        $captureLines.Add(('Source: {0}  Partition={1}' -f
                $data.Parameters.Source.RootPath,
                $data.Parameters.Source.PartitionStableId))
        $captureLines.Add(('Repository: {0}  ID={1}' -f
                $data.Parameters.Repository.RepositoryPath,
                $data.Parameters.Repository.RepositoryId))
        $captureLines.Add(('Output: {0}  Strategy={1}' -f
                $data.Parameters.Output.ImagePath,
                $data.Parameters.Output.FormatStrategy))
        $binding = Get-PrimeTuiPropertyValue $data.Parameters 'PhysicalBinding'
        if ($null -ne $binding -and $null -ne $binding.PSObject.Properties['RequiredFreeBytes']) {
            $captureLines.Add(('Space estimate: {0:N2} GiB required ({1}); actual WIM size may differ.' -f
                ($binding.RequiredFreeBytes / 1GB), $binding.SpaceEstimateBasis))
        }
        foreach ($mutation in @($data.PlannedMutations)) {
            $captureLines.Add(('{0}. {1}: {2} -> {3}' -f
                    $mutation.Sequence, $mutation.Action,
                    $(if ($null -eq $mutation.Source) { '[none]' }
                        else { [string]$mutation.Source }),
                    $mutation.Target))
        }
        foreach ($warning in @($data.Warnings)) {
            $captureLines.Add("WARNING: $warning")
        }
        $captureLines.ToArray()
    }
    elseif ($Page.Id -eq 'deploy' -and $null -ne $data) {
        $deploymentLines = New-Object System.Collections.Generic.List[string]
        $deploymentLines.Add('SIMULATION ONLY - no image was applied and this plan is not retained by the TUI.')
        $deploymentLines.Add("Plan: $($data.OperationId)  Provider=$($data.ProviderId)")
        $deploymentLines.Add(('Image Set: {0}  Index={1}' -f
                $data.Parameters.Source.ImageSetId,
                $data.Parameters.Source.ImageIndex))
        $deploymentLines.Add(('Source: {0}' -f
                $data.Parameters.Source.ImagePath))
        $deploymentLines.Add(('Target disk: {0}  Windows={1}  System={2}' -f
                $data.Parameters.Target.DiskStableId,
                $data.Parameters.Target.WindowsPartitionStableId,
                $data.Parameters.Target.SystemPartitionStableId))
        $deploymentLines.Add(('Roots: Windows={0}  System={1}' -f
                $data.Parameters.Target.WindowsRoot,
                $data.Parameters.Target.SystemRoot))
        foreach ($mutation in @($data.PlannedMutations)) {
            $deploymentLines.Add(('{0}. {1}: {2} -> {3}' -f
                    $mutation.Sequence, $mutation.Action,
                    $mutation.Source, $mutation.Target))
        }
        foreach ($warning in @($data.Warnings)) {
            $deploymentLines.Add("WARNING: $warning")
        }
        $deploymentLines.ToArray()
    }
    elseif ($Page.Id -eq 'boot-repair' -and $null -ne $data) {
        $bootLines = New-Object System.Collections.Generic.List[string]
        if ([string](Get-PrimeTuiPropertyValue `
                    $data 'SchemaId' '') -in
                @('evac.boot-diagnosis','winpe-recovery.boot-diagnosis')) {
            $bootLines.Add('READ-ONLY DIAGNOSIS - no repair plan was created or executed.')
            $bootLines.Add(('State: {0}  Recommended action: {1}' -f
                    $data.State, $data.RecommendedAction))
            $bootLines.Add("Reason: $($data.Reason)")
            $bootLines.Add(('Windows: {0}  Partition={1}' -f
                    $data.Evidence.WindowsRoot,
                    $data.Evidence.WindowsPartitionStableId))
            $bootLines.Add(('System: {0}  Partition={1}' -f
                    $data.Evidence.SystemRoot,
                    $data.Evidence.SystemPartitionStableId))
            $bootLines.Add(('Artifacts: SYSTEM={0} SOFTWARE={1} winload.efi={2} BCD={3} bootmgfw.efi={4}' -f
                    $data.Evidence.SystemHivePresent,
                    $data.Evidence.SoftwareHivePresent,
                    $data.Evidence.WindowsLoaderPresent,
                    $data.Evidence.BcdStorePresent,
                    $data.Evidence.UefiBootManagerPresent))
        }
        else {
            $bootLines.Add('SIMULATION ONLY - no boot repair was executed and this plan is not retained by the TUI.')
            $bootLines.Add("Plan: $($data.OperationId)  Provider=$($data.ProviderId)")
            $bootLines.Add(('Disk: {0}  Windows={1}  System={2}' -f
                    $data.Parameters.Target.DiskStableId,
                    $data.Parameters.Target.WindowsPartitionStableId,
                    $data.Parameters.Target.SystemPartitionStableId))
            $bootLines.Add(('Roots: Windows={0}  System={1}' -f
                    $data.Parameters.Target.WindowsRoot,
                    $data.Parameters.Target.SystemRoot))
            foreach ($mutation in @($data.PlannedMutations)) {
                $bootLines.Add(('{0}. {1}: {2} -> {3}' -f
                        $mutation.Sequence, $mutation.Action,
                        $mutation.Source, $mutation.Target))
            }
            foreach ($warning in @($data.Warnings)) {
                $bootLines.Add("WARNING: $warning")
            }
        }
        $bootLines.ToArray()
    }
    elseif ($Page.Id -eq 'layout' -and $null -ne $data) {
        $layoutLines = New-Object System.Collections.Generic.List[string]
        $layoutLines.Add('SIMULATION ONLY - NO DISK WAS ERASED and this plan is not retained by the TUI.')
        $layoutLines.Add('DESTRUCTIVE PLAN - execution would remove every partition and all data on the selected disk.')
        $layoutLines.Add("Plan: $($data.OperationId)  Provider=$($data.ProviderId)")
        $layoutLines.Add(('Target: {0}  Size={1}' -f
                $data.Parameters.Target.DiskStableId,
                (Format-PrimeTuiByteSize $data.Parameters.Target.SizeBytes)))
        $layoutLines.Add(('Image Set: {0}  Allocated={1}  Unallocated={2}' -f
                $data.Parameters.ImageSetId,
                (Format-PrimeTuiByteSize $data.Parameters.AllocatedBytes),
                (Format-PrimeTuiByteSize $data.Parameters.UnallocatedBytes)))
        foreach ($partition in @($data.Parameters.PlannedPartitions)) {
            $layoutLines.Add(('Partition {0}: {1}  {2}  {3}' -f
                    $partition.Order, $partition.Role,
                    (Format-PrimeTuiByteSize $partition.SizeBytes),
                    $(if ([string]::IsNullOrWhiteSpace(
                                [string]$partition.Filesystem)) {
                            '(no filesystem)'
                        }
                        else { [string]$partition.Filesystem })))
        }
        foreach ($mutation in @($data.PlannedMutations)) {
            $layoutLines.Add(('{0}. {1}: {2}' -f
                    $mutation.Sequence, $mutation.Action, $mutation.Target))
        }
        foreach ($warning in @($data.Warnings)) {
            $layoutLines.Add("WARNING: $warning")
        }
        $layoutLines.ToArray()
    }
    elseif ($Page.Id -eq 'analytics' -and $null -ne $data) {
        $candidateLines = New-Object System.Collections.Generic.List[string]
        $candidateLines.Add('Selecting this action saves immediately when one writable destination exists.')
        $index = 1
        foreach ($candidate in @($data.Candidates)) {
            $candidateLines.Add(('{0}. {1}  {2}  Free={3}' -f
                    $index, $candidate.SuggestedDirectory,
                    $candidate.FileSystem,
                    (Format-PrimeTuiByteSize $candidate.SizeRemainingBytes)))
            $candidateLines.Add(('    Disk={0}  Partition={1}' -f
                    $candidate.DiskStableId, $candidate.PartitionStableId))
            $index++
        }
        if ($index -eq 1) {
            $candidateLines.Add('No external paths were discovered; an explicit UNC path may be entered.')
        }
        $candidateLines.ToArray()
    }
    elseif ($Page.Id -eq 'drivers' -and $null -ne $data) {
        $driverLines = New-Object System.Collections.Generic.List[string]
        $driverLines.Add('Select this action to provide an INF file or directory and start recovery.')
        $driverLines.Add('Only top-level INF files are planned; subdirectories are never scanned.')
        $driverLines.Add("Module: $($data.ModuleState.State) / $($data.ModuleState.Reason)")
        if ($null -ne $data.Inventory) {
            $driverLines.Add(('Inventory: {0} / {1}; Load: {2} / {3}' -f
                    $data.Inventory.CapabilityState,
                    $data.Inventory.CapabilityReason,
                    $data.Inventory.DriverLoadCapabilityState,
                    $data.Inventory.DriverLoadCapabilityReason))
            $driverLines.Add("Installed signed-driver records: $(@($data.Inventory.Drivers).Count)")
        }
        $driverLines.ToArray()
    }
    else {
        @(ConvertTo-PrimeTuiContentLines -InputObject $data)
    }
    return [pscustomobject][ordered]@{
        PageId = $Page.Id
        Title = $Page.Title
        Status = $status
        Lines = $lines
    }
}
