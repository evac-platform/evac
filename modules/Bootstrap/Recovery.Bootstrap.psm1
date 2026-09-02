Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Import-RecoveryPlatformModule {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$PlatformRoot,

        [Parameter(Mandatory)]
        [string]$Name,

        [switch]$Optional
    )

    $modulePath = Join-Path `
        (Join-Path `
            (Join-Path $PlatformRoot 'modules') `
            $Name) `
        "Recovery.$Name.psm1"

    if (-not (Test-Path -LiteralPath $modulePath)) {
        if ($Optional) {
            return $false
        }

        throw "Required recovery module '$Name' was not found at '$modulePath'."
    }

    Import-Module `
        $modulePath `
        -Force `
        -Global `
        -ErrorAction Stop

    return $true
}


function Get-RecoveryConfiguration {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$LauncherRoot
    )

    $configPath = Join-Path $LauncherRoot 'config.psd1'

    if (-not (Test-Path -LiteralPath $configPath)) {
        throw "Recovery configuration file was not found: $configPath"
    }

    try {
        return Import-PowerShellDataFile `
            -Path $configPath `
            -ErrorAction Stop
    }
    catch {
        throw "Unable to load recovery configuration '$configPath': $($_.Exception.Message)"
    }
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
        -LauncherRoot $LauncherRoot

    #
    # Module initialization order is intentional.
    #
    # Logging comes first so later modules can report
    # initialization failures through a common mechanism.
    #

    Import-RecoveryPlatformModule `
        -PlatformRoot $PlatformRoot `
        -Name 'Logging'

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
            Initializer = 'Initialize-RecoveryEnvironment'
        }
        [pscustomobject]@{
            Name = 'Storage'
            Initializer = 'Initialize-RecoveryStorage'
        }
        [pscustomobject]@{
            Name = 'Networking'
            Initializer = 'Initialize-RecoveryNetworking'
        }
        [pscustomobject]@{
            Name = 'DriverLoading'
            Initializer = 'Initialize-RecoveryDriverLoading'
        }
        [pscustomobject]@{
            Name = 'Diagnostics'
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
            -Name $module.Name

        $initializer = Get-Command `
            -Name $module.Initializer `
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

    return [pscustomobject]@{
        PlatformRoot = $PlatformRoot
        Configuration = $configuration
        Modules = [pscustomobject]$moduleState
    }
}


Export-ModuleMember -Function @(
    'Start-RecoveryPlatform'
)
