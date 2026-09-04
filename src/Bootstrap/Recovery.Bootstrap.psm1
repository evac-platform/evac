#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Import-RecoveryPlatformModule {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$PlatformRoot,

        [Parameter(Mandatory)]
        [string]$Name,

        [string]$RelativePath = $Name,

        [switch]$Optional
    )

    $modulePath = Join-Path `
        (Join-Path `
            (Join-Path $PlatformRoot 'src') `
            $RelativePath) `
        "Recovery.$Name.psd1"

    if (-not (Test-Path -LiteralPath $modulePath)) {
        if ($Optional) {
            return $false
        }

        throw "Required recovery module '$Name' was not found at '$modulePath'."
    }

    Import-Module `
        $modulePath `
        -Force `
        -ErrorAction Stop

    return $true
}


function Get-RecoveryConfiguration {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$LauncherRoot,

        [Parameter(Mandatory)]
        [string]$PlatformRoot
    )

    $configPath = Join-Path $LauncherRoot 'config.psd1'

    $configurationModule = Join-Path $PlatformRoot `
        'src/Core/Configuration/Recovery.Configuration.psd1'
    Import-Module $configurationModule -Force -ErrorAction Stop
    return Import-RecoveryPlatformConfiguration -Path $configPath
}


function Test-RecoveryPlatformModuleEnabled {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Configuration,

        [Parameter(Mandatory)]
        [string]$Name
    )

    if (-not $Configuration.Contains('Modules')) {
        return $true
    }

    $modules = $Configuration['Modules']
    if (-not ($modules -is [System.Collections.IDictionary]) -or
            -not $modules.Contains($Name)) {
        return $true
    }

    $moduleConfiguration = $modules[$Name]
    if (-not ($moduleConfiguration -is [System.Collections.IDictionary]) -or
            -not $moduleConfiguration.Contains('Enabled')) {
        return $true
    }

    return [bool]$moduleConfiguration['Enabled']
}


function Get-RecoveryRuntimeBuildIdentity {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][string]$PlatformRoot)

    $identityPath = Join-Path $PlatformRoot 'build-provenance.json'
    if (-not (Test-Path -LiteralPath $identityPath -PathType Leaf)) {
        return $null
    }
    try {
        $identity = Get-Content -LiteralPath $identityPath -Raw -ErrorAction Stop |
            ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        throw "Embedded runtime build identity is unreadable: $identityPath. $($_.Exception.Message)"
    }
    if ($identity.SchemaId -ne 'winpe-recovery.runtime-build' -or
            [string]::IsNullOrWhiteSpace([string]$identity.PlatformVersion)) {
        throw "Embedded runtime build identity is invalid: $identityPath"
    }
    return $identity
}


function Start-RecoveryPlatform {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$PlatformRoot,

        [Parameter(Mandatory)]
        [string]$LauncherRoot
    )

    $PlatformRoot = [System.IO.Path]::GetFullPath($PlatformRoot)
    $LauncherRoot = [System.IO.Path]::GetFullPath($LauncherRoot)

    Write-Host ''
    Write-Host '========================================'
    Write-Host ' WinPE Recovery Platform'
    Write-Host '========================================'
    Write-Host ''

    $configuration = Get-RecoveryConfiguration `
        -LauncherRoot $LauncherRoot `
        -PlatformRoot $PlatformRoot

    #
    # Module initialization order is intentional.
    #
    # Logging comes first so later modules can report
    # initialization failures through a common mechanism.
    #

    Import-RecoveryPlatformModule `
        -PlatformRoot $PlatformRoot `
        -Name 'Logging' `
        -RelativePath 'Core/Logging'

    if (Get-Command Initialize-RecoveryLogging -ErrorAction SilentlyContinue) {
        [void] (Initialize-RecoveryLogging `
                -PlatformRoot $PlatformRoot `
                -Configuration $configuration)
    }

    if (Get-Command Write-RecoveryLog -ErrorAction SilentlyContinue) {
        Write-RecoveryLog `
            -Level Information `
            -Message 'Starting WinPE Recovery Platform.'

        Write-RecoveryLog `
            -Level Debug `
            -Message "Platform root: $PlatformRoot"

        Write-RecoveryLog `
            -Level Debug `
            -Message "Launcher root: $LauncherRoot"
    }

    #
    # Core modules
    #

    $coreModules = @(
        [pscustomobject]@{
            Name = 'Environment'
            RelativePath = 'Environment'
            Initializer = 'Initialize-RecoveryEnvironment'
        }
        [pscustomobject]@{
            Name = 'Storage'
            RelativePath = 'Storage'
            Initializer = 'Initialize-RecoveryStorage'
        }
        [pscustomobject]@{
            Name = 'Networking'
            RelativePath = 'Networking'
            Initializer = 'Initialize-RecoveryNetworking'
        }
        [pscustomobject]@{
            Name = 'DriverLoading'
            RelativePath = 'Drivers'
            Initializer = 'Initialize-RecoveryDriverLoading'
        }
        [pscustomobject]@{
            Name = 'Diagnostics'
            RelativePath = 'Diagnostics'
            Initializer = 'Initialize-RecoveryDiagnostics'
        }
    )
    $moduleState = [ordered]@{}

    foreach ($module in $coreModules) {
        if (-not (Test-RecoveryPlatformModuleEnabled `
                    -Configuration $configuration `
                    -Name $module.Name)) {
            if (Get-Command Write-RecoveryLog -ErrorAction SilentlyContinue) {
                Write-RecoveryLog `
                    -Level Information `
                    -Message "Module disabled by configuration: $($module.Name)"
            }

            $moduleState[$module.Name] = $null
            continue
        }

        if (Get-Command Write-RecoveryLog -ErrorAction SilentlyContinue) {
            Write-RecoveryLog `
                -Level Debug `
                -Message "Loading module: $($module.Name)"
        }

        Import-RecoveryPlatformModule `
            -PlatformRoot $PlatformRoot `
            -Name $module.Name `
            -RelativePath $module.RelativePath

        $initializer = Get-Command `
            -Name "Recovery.$($module.Name)\$($module.Initializer)" `
            -CommandType Function `
            -ErrorAction SilentlyContinue
        if ($null -eq $initializer) {
            throw "Module '$($module.Name)' does not export '$($module.Initializer)'."
        }

        $moduleState[$module.Name] = & $initializer

        if (Get-Command Write-RecoveryLog -ErrorAction SilentlyContinue) {
            Write-RecoveryLog `
                -Level Information `
                -Message "Module initialized: $($module.Name)"
        }
    }

    if (Get-Command Write-RecoveryLog -ErrorAction SilentlyContinue) {
        Write-RecoveryLog `
            -Level Information `
            -Message 'Recovery platform bootstrap completed successfully.'
    }

    Write-Host 'Recovery platform initialized.'

    Import-RecoveryPlatformModule `
        -PlatformRoot $PlatformRoot `
        -Name 'Imaging' `
        -RelativePath 'Imaging/Engine'
    $providers = @(Recovery.Imaging\Get-RecoveryImagingProviders)
    $runtimeIdentity = Get-RecoveryRuntimeBuildIdentity `
        -PlatformRoot $PlatformRoot

    return [pscustomobject][ordered]@{
        ContextVersion = '1.0'
        SessionId = [Guid]::NewGuid()
        PlatformRoot = $PlatformRoot
        Configuration = $configuration
        Environment = $moduleState.Environment
        Storage = $moduleState.Storage
        Networking = $moduleState.Networking
        Providers = $providers
        RuntimeIdentity = $runtimeIdentity
        Diagnostics = $moduleState.Diagnostics
        Repositories = @()
        PlatformDataCandidates = @()
        Modules = [pscustomobject]$moduleState
    }
}


Export-ModuleMember -Function @(
    'Start-RecoveryPlatform'
)
