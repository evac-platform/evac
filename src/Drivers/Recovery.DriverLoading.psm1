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

    if (Get-Command -Name 'Get-CimInstance' -ErrorAction SilentlyContinue) {
        return 'CIM'
    }

    if (Get-Command -Name 'Get-WmiObject' -ErrorAction SilentlyContinue) {
        return 'WMI'
    }

    return $null
}


function Invoke-RecoveryDriverQuery {
    [CmdletBinding()]
    param()

    $getCimInstance = Get-Command `
        -Name 'Get-CimInstance' `
        -ErrorAction SilentlyContinue
    if ($getCimInstance) {
        & $getCimInstance `
            -ClassName 'Win32_PnPSignedDriver' `
            -ErrorAction Stop
        return
    }

    $getWmiObject = Get-Command `
        -Name 'Get-WmiObject' `
        -ErrorAction SilentlyContinue
    if ($getWmiObject) {
        & $getWmiObject `
            -Class 'Win32_PnPSignedDriver' `
            -ErrorAction Stop
    }
}


function Get-RecoveryDriver {
    <#
    .SYNOPSIS
    Returns a normalized read-only inventory of installed signed drivers.

    .DESCRIPTION
    Queries the active runtime with CIM or WMI. It does not stage, install,
    remove, or load any driver package.
    #>
    [CmdletBinding()]
    param()

    foreach ($driver in @(Invoke-RecoveryDriverQuery)) {
        [pscustomobject]@{
            DeviceName       = Get-RecoveryDriverProperty -InputObject $driver -Name 'DeviceName'
            DeviceClass      = Get-RecoveryDriverProperty -InputObject $driver -Name 'DeviceClass'
            DeviceId         = Get-RecoveryDriverProperty -InputObject $driver -Name 'DeviceID'
            Manufacturer     = Get-RecoveryDriverProperty -InputObject $driver -Name 'Manufacturer'
            DriverProvider   = Get-RecoveryDriverProperty -InputObject $driver -Name 'DriverProviderName'
            DriverVersion    = Get-RecoveryDriverProperty -InputObject $driver -Name 'DriverVersion'
            DriverDate       = Get-RecoveryDriverProperty -InputObject $driver -Name 'DriverDate'
            InfName          = Get-RecoveryDriverProperty -InputObject $driver -Name 'InfName'
            IsSigned         = Get-RecoveryDriverProperty -InputObject $driver -Name 'IsSigned'
            Signer           = Get-RecoveryDriverProperty -InputObject $driver -Name 'Signer'
            Started          = Get-RecoveryDriverProperty -InputObject $driver -Name 'Started'
            Status           = Get-RecoveryDriverProperty -InputObject $driver -Name 'Status'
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
                'SignedDriverInventoryClassUnavailable'
            }
            else { 'InventoryQueryFailed' }
            $inventoryError = [pscustomobject][ordered]@{
                Type = $_.Exception.GetType().FullName
                Message = $_.Exception.Message
                FullyQualifiedErrorId = $_.FullyQualifiedErrorId
                ScriptStackTrace = $_.ScriptStackTrace
            }
            $warnings.Add(('Signed-driver inventory is {0}: {1}' -f
                    $inventoryReason, $_.Exception.Message))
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
        InventoryError = $inventoryError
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
    param ([Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DirectoryPath)

    $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath(
        $DirectoryPath
    )
    if (-not [IO.Directory]::Exists($resolved)) {
        throw "Driver directory does not exist: $resolved"
    }
    $files = @(Get-ChildItem -LiteralPath $resolved -Filter '*.inf' `
            -ErrorAction Stop | Where-Object { -not $_.PSIsContainer } |
        Sort-Object FullName)
    if ($files.Count -eq 0) {
        throw "Driver directory contains no INF files at its top level: $resolved"
    }
    return [pscustomobject][ordered]@{
        DirectoryPath = $resolved
        InfFiles = @($files | ForEach-Object {
                [pscustomobject][ordered]@{
                    Path = $_.FullName
                    Sha256 = (Get-FileHash -LiteralPath $_.FullName `
                            -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
                }
            })
    }
}

function New-RecoveryDriverLoadPlan {
    <#
    .SYNOPSIS
    Creates a content-bound plan for loading only top-level INF files.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DirectoryPath,
        [Guid]$OperationId = [Guid]::NewGuid()
    )

    if ($null -eq (Get-RecoveryDriverLoader)) {
        throw 'drvload.exe is unavailable in this runtime.'
    }
    $snapshot = Get-RecoveryDriverInfSnapshot -DirectoryPath $DirectoryPath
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
    $leaf = Split-Path -Leaf $snapshot.DirectoryPath
    return New-RecoveryOperationPlan `
        -OperationId $OperationId `
        -OperationType 'RuntimeDriverLoad' `
        -IsMutating $true `
        -ProviderId 'microsoft.drvload' `
        -Parameters @{
            DirectoryPath = $snapshot.DirectoryPath
            InfFiles = @($snapshot.InfFiles)
            Recursive = $false
            RequiredConfirmation = "LOAD DRIVERS $leaf"
        } `
        -PlannedMutations $mutations.ToArray() `
        -Warnings @('Drivers affect only the active WinPE session. Subdirectories are not scanned.')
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
    $fresh = Get-RecoveryDriverInfSnapshot -DirectoryPath $Plan.Parameters.DirectoryPath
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
    'Get-RecoveryDriver'
    'Get-RecoveryDriverInventory'
    'Initialize-RecoveryDriverLoading'
    'Invoke-RecoveryDriverLoad'
    'New-RecoveryDriverLoadPlan'
)
