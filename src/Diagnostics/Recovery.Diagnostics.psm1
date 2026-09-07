#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$timeModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Core/Time/Recovery.Time.psd1'
Import-Module $timeModule -ErrorAction Stop


function Get-RecoveryDiagnosticProperty {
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


function Get-RecoveryDiagnosticProvider {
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


function Invoke-RecoveryDiagnosticQuery {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$ClassName
    )

    $getCimInstance = Get-Command `
        -Name 'Get-CimInstance' `
        -ErrorAction SilentlyContinue
    if ($getCimInstance) {
        & $getCimInstance -ClassName $ClassName -ErrorAction Stop
        return
    }

    $getWmiObject = Get-Command `
        -Name 'Get-WmiObject' `
        -ErrorAction SilentlyContinue
    if ($getWmiObject) {
        & $getWmiObject -Class $ClassName -ErrorAction Stop
    }
}


function Get-RecoveryComputerSystem {
    <#
    .SYNOPSIS
    Returns read-only manufacturer and model information.
    #>
    [CmdletBinding()]
    param()

    $system = @(Invoke-RecoveryDiagnosticQuery -ClassName 'Win32_ComputerSystem') |
        Select-Object -First 1
    if ($null -eq $system) {
        return $null
    }

    return [pscustomobject]@{
        Manufacturer       = Get-RecoveryDiagnosticProperty -InputObject $system -Name 'Manufacturer'
        Model              = Get-RecoveryDiagnosticProperty -InputObject $system -Name 'Model'
        SystemType         = Get-RecoveryDiagnosticProperty -InputObject $system -Name 'SystemType'
        TotalMemoryBytes   = Get-RecoveryDiagnosticProperty `
            -InputObject $system `
            -Name 'TotalPhysicalMemory'
        NumberOfProcessors = Get-RecoveryDiagnosticProperty `
            -InputObject $system `
            -Name 'NumberOfProcessors'
        LogicalProcessors  = Get-RecoveryDiagnosticProperty `
            -InputObject $system `
            -Name 'NumberOfLogicalProcessors'
    }
}


function Get-RecoveryProcessor {
    <#
    .SYNOPSIS
    Returns a normalized read-only processor inventory.
    #>
    [CmdletBinding()]
    param()

    foreach ($processor in @(
            Invoke-RecoveryDiagnosticQuery -ClassName 'Win32_Processor'
        )) {
        [pscustomobject]@{
            Name                     = Get-RecoveryDiagnosticProperty -InputObject $processor -Name 'Name'
            Manufacturer             = Get-RecoveryDiagnosticProperty -InputObject $processor -Name 'Manufacturer'
            Architecture             = Get-RecoveryDiagnosticProperty -InputObject $processor -Name 'Architecture'
            AddressWidth             = Get-RecoveryDiagnosticProperty -InputObject $processor -Name 'AddressWidth'
            Cores                    = Get-RecoveryDiagnosticProperty -InputObject $processor -Name 'NumberOfCores'
            LogicalProcessors        = Get-RecoveryDiagnosticProperty -InputObject $processor -Name 'NumberOfLogicalProcessors'
            MaxClockSpeedMHz         = Get-RecoveryDiagnosticProperty -InputObject $processor -Name 'MaxClockSpeed'
            VirtualizationFirmwareEnabled = Get-RecoveryDiagnosticProperty `
                -InputObject $processor `
                -Name 'VirtualizationFirmwareEnabled'
        }
    }
}


function Get-RecoveryMemorySummary {
    <#
    .SYNOPSIS
    Returns read-only installed and available physical-memory totals.
    #>
    [CmdletBinding()]
    param()

    $modules = @(
        Invoke-RecoveryDiagnosticQuery -ClassName 'Win32_PhysicalMemory'
    )
    $operatingSystem = @(
        Invoke-RecoveryDiagnosticQuery -ClassName 'Win32_OperatingSystem'
    ) | Select-Object -First 1
    $computerSystem = @(
        Invoke-RecoveryDiagnosticQuery -ClassName 'Win32_ComputerSystem'
    ) | Select-Object -First 1

    [UInt64]$installedBytes = 0
    foreach ($module in $modules) {
        $capacity = Get-RecoveryDiagnosticProperty `
            -InputObject $module `
            -Name 'Capacity'
        if ($null -ne $capacity) {
            $installedBytes += [UInt64]$capacity
        }
    }

    if ($installedBytes -eq 0 -and $null -ne $computerSystem) {
        $totalMemory = Get-RecoveryDiagnosticProperty `
            -InputObject $computerSystem `
            -Name 'TotalPhysicalMemory'
        if ($null -ne $totalMemory) {
            $installedBytes = [UInt64]$totalMemory
        }
    }

    $availableBytes = $null
    if ($null -ne $operatingSystem) {
        $freeKilobytes = Get-RecoveryDiagnosticProperty `
            -InputObject $operatingSystem `
            -Name 'FreePhysicalMemory'
        if ($null -ne $freeKilobytes) {
            $availableBytes = [UInt64]$freeKilobytes * 1KB
        }
    }

    return [pscustomobject]@{
        InstalledBytes = if ($installedBytes -gt 0) { $installedBytes } else { $null }
        AvailableBytes = $availableBytes
        ModuleCount    = $modules.Count
    }
}


function Get-RecoveryFirmware {
    <#
    .SYNOPSIS
    Returns normalized read-only BIOS/firmware information.
    #>
    [CmdletBinding()]
    param()

    $bios = @(Invoke-RecoveryDiagnosticQuery -ClassName 'Win32_BIOS') |
        Select-Object -First 1
    if ($null -eq $bios) {
        return $null
    }

    return [pscustomobject]@{
        Manufacturer = Get-RecoveryDiagnosticProperty -InputObject $bios -Name 'Manufacturer'
        Name         = Get-RecoveryDiagnosticProperty -InputObject $bios -Name 'Name'
        Version      = Get-RecoveryDiagnosticProperty -InputObject $bios -Name 'SMBIOSBIOSVersion'
        ReleaseDate  = Get-RecoveryDiagnosticProperty -InputObject $bios -Name 'ReleaseDate'
        SMBIOSMajorVersion = Get-RecoveryDiagnosticProperty `
            -InputObject $bios `
            -Name 'SMBIOSMajorVersion'
        SMBIOSMinorVersion = Get-RecoveryDiagnosticProperty `
            -InputObject $bios `
            -Name 'SMBIOSMinorVersion'
    }
}


function Get-RecoveryDiagnosticsInventory {
    <#
    .SYNOPSIS
    Returns a point-in-time read-only system diagnostics inventory.
    #>
    [CmdletBinding()]
    param()

    $provider = Get-RecoveryDiagnosticProvider
    return [pscustomobject][ordered]@{
        DetectedAtUtc  = Get-RecoveryUtcNow
        CommandStatus  = 'Succeeded'
        CapabilityState = $(if ($null -eq $provider) {
                'Unavailable'
            }
            else { 'Available' })
        CapabilityReason = $(if ($null -eq $provider) {
                'InventoryProviderUnavailable'
            }
            else { 'InventoryProviderAvailable' })
        Provider       = $provider
        ComputerSystem = Get-RecoveryComputerSystem
        Processors     = @(Get-RecoveryProcessor)
        Memory         = Get-RecoveryMemorySummary
        Firmware       = Get-RecoveryFirmware
    }
}


function Initialize-RecoveryDiagnostics {
    <#
    .SYNOPSIS
    Performs the initial read-only system diagnostics inventory.
    #>
    [CmdletBinding()]
    param()

    return Get-RecoveryDiagnosticsInventory
}


function Start-RecoveryDiagnosticShell {
    <#
    .SYNOPSIS
    Opens an independent diagnostic PowerShell console.

    .DESCRIPTION
    Starts a plain, separate process and waits for it to exit before returning
    to the caller. The new process does not inherit PlatformContext or other
    mutable session state. The returned guidance shows the supported read-only
    rehydration command.
    #>
    [CmdletBinding()]
    param()

    $systemRoot = [string]$env:SystemRoot
    if ([string]::IsNullOrWhiteSpace($systemRoot)) {
        $systemRoot = [string][Environment]::GetEnvironmentVariable('WINDIR')
    }
    # Keep path resolution deterministic for platform-independent tests; this
    # fallback is never selected on a normal Windows/WinPE runtime.
    if ([string]::IsNullOrWhiteSpace($systemRoot)) {
        $systemRoot = [IO.Path]::GetTempPath().TrimEnd('\', '/')
    }
    $executable = Join-Path $systemRoot `
        'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (-not (Test-Path -LiteralPath $executable -PathType Leaf)) {
        throw "Diagnostic PowerShell was not found: $executable"
    }

    $process = Start-Process -FilePath $executable `
        -ArgumentList @('-NoLogo', '-NoProfile', '-NoExit') `
        -WindowStyle Normal -Wait -PassThru -ErrorAction Stop
    return [pscustomobject][ordered]@{
        Shell = 'Windows PowerShell'
        ProcessId = $process.Id
        ExitCode = $process.ExitCode
        ExecutablePath = $executable
        ContextInherited = $false
        ReturnedToTui = $true
        RehydrationCommand = ". (Join-Path `$env:SystemDrive 'RecoveryPlatform\launcher\Start-Recovery.ps1') -NoTui"
    }
}


function Start-RecoveryDiagnosticCommandPrompt {
    <#
    .SYNOPSIS
    Opens an independent diagnostic Command Prompt and returns after exit.
    #>
    [CmdletBinding()]
    param()

    $systemRoot = [string]$env:SystemRoot
    if ([string]::IsNullOrWhiteSpace($systemRoot)) {
        $systemRoot = [string][Environment]::GetEnvironmentVariable('WINDIR')
    }
    if ([string]::IsNullOrWhiteSpace($systemRoot)) {
        $systemRoot = [IO.Path]::GetTempPath().TrimEnd('\', '/')
    }
    $executable = Join-Path $systemRoot 'System32\cmd.exe'
    if (-not (Test-Path -LiteralPath $executable -PathType Leaf)) {
        throw "Diagnostic Command Prompt was not found: $executable"
    }

    $process = Start-Process -FilePath $executable `
        -ArgumentList @('/D', '/Q', '/K') `
        -WindowStyle Normal -Wait -PassThru -ErrorAction Stop
    return [pscustomobject][ordered]@{
        Shell = 'Command Prompt'
        ProcessId = $process.Id
        ExitCode = $process.ExitCode
        ExecutablePath = $executable
        ContextInherited = $false
        ReturnedToTui = $true
        ReturnCommand = 'exit'
    }
}


Export-ModuleMember -Function @(
    'Get-RecoveryComputerSystem'
    'Get-RecoveryDiagnosticsInventory'
    'Get-RecoveryFirmware'
    'Get-RecoveryMemorySummary'
    'Get-RecoveryProcessor'
    'Initialize-RecoveryDiagnostics'
    'Start-RecoveryDiagnosticCommandPrompt'
    'Start-RecoveryDiagnosticShell'
)
