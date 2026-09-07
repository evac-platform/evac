#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$timeModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Core/Time/Recovery.Time.psd1'
Import-Module $timeModule -ErrorAction Stop


function Test-RecoveryWindowsPlatform {
    [CmdletBinding()]
    param()

    if ($PSVersionTable.PSVersion.Major -le 5) {
        return $true
    }

    return [Environment]::OSVersion.Platform -eq [PlatformID]::Win32NT
}


function Test-RecoveryRegistryPath {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$LiteralPath
    )

    return Test-Path -LiteralPath $LiteralPath
}


function Get-RecoveryEnvironmentProperty {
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


function Get-RecoveryWindowsVersionInfo {
    [CmdletBinding()]
    param()

    $fallbackVersion = [Environment]::OSVersion.Version
    $result = [ordered]@{
        ProductName    = $null
        DisplayVersion = $null
        CanonicalVersion = $null
        CanonicalBuild = $null
        VersionSource = 'Unavailable'
        LegacyCompatibilityVersion = $fallbackVersion.ToString()
    }

    try {
        $versionPath = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
        $versionData = Get-ItemProperty -LiteralPath $versionPath -ErrorAction Stop
        $productName = Get-RecoveryEnvironmentProperty `
            -InputObject $versionData `
            -Name 'ProductName'
        $displayVersion = Get-RecoveryEnvironmentProperty `
            -InputObject $versionData `
            -Name 'DisplayVersion'
        $releaseId = Get-RecoveryEnvironmentProperty `
            -InputObject $versionData `
            -Name 'ReleaseId'
        $build = Get-RecoveryEnvironmentProperty `
            -InputObject $versionData `
            -Name 'CurrentBuildNumber'
        $ubr = Get-RecoveryEnvironmentProperty `
            -InputObject $versionData `
            -Name 'UBR'
        $currentVersion = Get-RecoveryEnvironmentProperty `
            -InputObject $versionData `
            -Name 'CurrentVersion'
        $majorVersion = Get-RecoveryEnvironmentProperty `
            -InputObject $versionData `
            -Name 'CurrentMajorVersionNumber'
        $minorVersion = Get-RecoveryEnvironmentProperty `
            -InputObject $versionData `
            -Name 'CurrentMinorVersionNumber'

        if ($productName) {
            $result.ProductName = [string]$productName
        }

        if ($displayVersion) {
            $result.DisplayVersion = [string]$displayVersion
        }
        elseif ($releaseId) {
            $result.DisplayVersion = [string]$releaseId
        }

        if (-not $build) {
            $build = Get-RecoveryEnvironmentProperty `
                -InputObject $versionData `
                -Name 'CurrentBuild'
        }

        if ($build) {
            $result.CanonicalBuild = [string]$build
            if ($null -ne $ubr) {
                $result.CanonicalBuild = '{0}.{1}' -f $build, $ubr
            }
            if ($null -ne $majorVersion -and $null -ne $minorVersion) {
                $result.CanonicalVersion = '{0}.{1}.{2}' -f `
                    $majorVersion, $minorVersion, $result.CanonicalBuild
                $result.VersionSource = 'RegistryBuildLab'
            }
            elseif ([int]$build -ge 10000) {
                $result.CanonicalVersion = '10.0.{0}' -f $result.CanonicalBuild
                $result.VersionSource = 'RegistryBuildWithWindows10Baseline'
            }
        }
        if ($currentVersion) { $result.LegacyCompatibilityVersion = [string]$currentVersion }
    }
    catch {
        # The registry metadata is optional in reduced WinPE images.
    }

    return [pscustomobject]$result
}


function Get-RecoveryArchitectureName {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateSet('OperatingSystem', 'Process')]
        [string]$Scope
    )

    $architecture = $env:PROCESSOR_ARCHITECTURE

    if ($Scope -eq 'OperatingSystem' -and $env:PROCESSOR_ARCHITEW6432) {
        $architecture = $env:PROCESSOR_ARCHITEW6432
    }

    switch -Regex ($architecture) {
        '^(AMD64|x64)$' { return 'x64' }
        '^(ARM64)$' { return 'ARM64' }
        '^(x86|i[3-6]86)$' { return 'x86' }
    }

    if ($Scope -eq 'OperatingSystem') {
        if ([Environment]::Is64BitOperatingSystem) {
            return 'x64'
        }
    }
    elseif ([Environment]::Is64BitProcess) {
        return 'x64'
    }

    if ([string]::IsNullOrWhiteSpace($architecture)) {
        return 'Unknown'
    }

    return [string]$architecture
}


function Test-RecoveryWinPE {
    <#
    .SYNOPSIS
    Determines whether the current Windows runtime is Windows PE.

    .DESCRIPTION
    Reads the MiniNT registry marker used by Windows PE. No drive letter,
    volume label, or media layout is assumed.
    #>
    [CmdletBinding()]
    param()

    if (-not (Test-RecoveryWindowsPlatform)) {
        return $false
    }

    return Test-RecoveryRegistryPath `
        -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT'
}


function Get-RecoveryEnvironment {
    <#
    .SYNOPSIS
    Returns normalized details about the current recovery runtime.

    .DESCRIPTION
    Detects the host platform, Windows PE marker, PowerShell version,
    architecture, discovered runtime paths, and native WinPE capabilities.
    The operation is read-only and can run on non-Windows validation hosts.
    #>
    [CmdletBinding()]
    param()

    $isWindows = Test-RecoveryWindowsPlatform
    $isWinPE = Test-RecoveryWinPE
    $windowsVersion = $null

    if ($isWindows) {
        $windowsVersion = Get-RecoveryWindowsVersionInfo
    }

    $powerShellEdition = 'Desktop'
    if ($PSVersionTable.ContainsKey('PSEdition')) {
        $powerShellEdition = [string]$PSVersionTable.PSEdition
    }

    $systemRoot = $env:SystemRoot
    $systemDrive = $null
    if (-not [string]::IsNullOrWhiteSpace($systemRoot)) {
        $systemDrive = [System.IO.Path]::GetPathRoot($systemRoot)
    }

    $wpeUtilPath = $null
    $dismPath = $null
    $wimgApiPath = $null

    if ($isWindows -and -not [string]::IsNullOrWhiteSpace($systemRoot)) {
        $system32Path = Join-Path $systemRoot 'System32'
        $candidate = Join-Path $system32Path 'wpeutil.exe'
        if (Test-RecoveryRegistryPath -LiteralPath $candidate) {
            $wpeUtilPath = $candidate
        }

        $candidate = Join-Path $system32Path 'dism.exe'
        if (Test-RecoveryRegistryPath -LiteralPath $candidate) {
            $dismPath = $candidate
        }

        $candidate = Join-Path $system32Path 'wimgapi.dll'
        if (Test-RecoveryRegistryPath -LiteralPath $candidate) {
            $wimgApiPath = $candidate
        }
    }

    $platformName = 'NonWindows'
    if ($isWinPE) {
        $platformName = 'WindowsPE'
    }
    elseif ($isWindows) {
        $platformName = 'Windows'
    }

    return [pscustomobject]@{
        DetectedAtUtc       = Get-RecoveryUtcNow
        Platform            = $platformName
        IsWindows           = $isWindows
        IsWinPE             = $isWinPE
        PowerShellVersion   = $PSVersionTable.PSVersion.ToString()
        PowerShellEdition   = $powerShellEdition
        WindowsProductName  = if ($windowsVersion) { $windowsVersion.ProductName } else { $null }
        WindowsVersion      = if ($windowsVersion) { $windowsVersion.CanonicalVersion } else { $null }
        WindowsBuild        = if ($windowsVersion) { $windowsVersion.CanonicalBuild } else { $null }
        WindowsVersionSource = if ($windowsVersion) { $windowsVersion.VersionSource } else { $null }
        WindowsCompatibilityVersion = if ($windowsVersion) {
            $windowsVersion.LegacyCompatibilityVersion
        } else { $null }
        WindowsDisplayVersion = if ($windowsVersion) { $windowsVersion.DisplayVersion } else { $null }
        OperatingSystemArchitecture = Get-RecoveryArchitectureName -Scope OperatingSystem
        ProcessArchitecture = Get-RecoveryArchitectureName -Scope Process
        SystemRoot          = $systemRoot
        SystemDrive         = $systemDrive
        TemporaryPath       = [System.IO.Path]::GetTempPath()
        Capabilities        = [pscustomobject]@{
            WpeUtilPath = $wpeUtilPath
            DismPath    = $dismPath
            WimgApiPath = $wimgApiPath
        }
    }
}


function Initialize-RecoveryEnvironment {
    <#
    .SYNOPSIS
    Performs the initial read-only environment discovery.
    #>
    [CmdletBinding()]
    param()

    return Get-RecoveryEnvironment
}


Export-ModuleMember -Function @(
    'Get-RecoveryEnvironment'
    'Initialize-RecoveryEnvironment'
    'Test-RecoveryWinPE'
)
