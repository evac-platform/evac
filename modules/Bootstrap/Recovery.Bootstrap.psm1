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
        $PlatformRoot `
        "modules\$Name\Recovery.$Name.psm1"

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
        'Environment'
        'Storage'
        'Networking'
    )

    foreach ($moduleName in $coreModules) {

        if (Get-Command Write-RecoveryLog -ErrorAction SilentlyContinue) {
            Write-RecoveryLog `
                -Level Debug `
                -Message "Loading module: $moduleName"
        }

        Import-RecoveryPlatformModule `
            -PlatformRoot $PlatformRoot `
            -Name $moduleName
    }

    #
    # Future initialization sequence
    #
    # Initialize-RecoveryEnvironment
    # Initialize-RecoveryStorage
    # Initialize-RecoveryNetworking
    # Start-RecoveryLauncher
    #

    if (Get-Command Write-RecoveryLog -ErrorAction SilentlyContinue) {
        Write-RecoveryLog `
            -Level Information `
            -Message 'Recovery platform bootstrap completed successfully.'
    }

    Write-Host 'Recovery platform initialized.'
}


Export-ModuleMember -Function @(
    'Start-RecoveryPlatform'
)
