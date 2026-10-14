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
            return
        }

        throw "Required recovery module '$Name' was not found at '$modulePath'."
    }

    Import-Module `
        $modulePath `
        -Force `
        -ErrorAction Stop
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


function Start-RecoveryBackgroundInitializer {
    <#
    .SYNOPSIS
    Starts one read-only module initializer in its own runspace so a slow
    inventory (for example the installed-driver query) overlaps the remaining
    module initialization instead of adding to it.

    .DESCRIPTION
    Returns $null when the module is missing or the runspace cannot be started;
    the caller then runs the initializer inline exactly as before. Only
    initializers that read host state without depending on, or changing, any
    other module's state may use this.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][string]$PlatformRoot,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$RelativePath,
        [Parameter(Mandatory)][string]$Initializer
    )

    $modulePath = Join-Path (Join-Path (Join-Path $PlatformRoot 'src') `
            $RelativePath) "Recovery.$Name.psd1"
    if (-not (Test-Path -LiteralPath $modulePath)) { return $null }
    try {
        $worker = [PowerShell]::Create()
        [void]$worker.AddScript({
                param($Path, $Command)
                $ErrorActionPreference = 'Stop'
                Import-Module $Path -ErrorAction Stop
                & $Command
            }).AddArgument($modulePath).AddArgument(
            "Recovery.$Name\$Initializer")
        return [pscustomobject]@{
            Worker = $worker
            Handle = $worker.BeginInvoke()
        }
    }
    catch { return $null }
}

function Receive-RecoveryBackgroundInitializer {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$Task)

    try {
        $output = @($Task.Worker.EndInvoke($Task.Handle))
        if ($Task.Worker.HadErrors -and $Task.Worker.Streams.Error.Count -gt 0) {
            throw $Task.Worker.Streams.Error[0]
        }
        if ($output.Count -eq 1) { return $output[0] }
        return $output
    }
    catch {
        # Surface the initializer's own exception, as the inline call would.
        if ($null -ne $_.Exception.InnerException) {
            throw $_.Exception.InnerException
        }
        throw
    }
    finally { $Task.Worker.Dispose() }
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
    # Time comes before logging so every log/evidence timestamp uses the same
    # validated clock state. Time uncertainty warns but never blocks recovery.
    #

    Import-RecoveryPlatformModule `
        -PlatformRoot $PlatformRoot `
        -Name 'Time' `
        -RelativePath 'Core/Time'
    $timeState = Initialize-RecoveryTime `
        -Configuration $configuration -Force
    foreach ($warning in @($timeState.Warnings)) {
        Write-Warning $warning
    }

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
            OptionalCapability = $true
        }
        [pscustomobject]@{
            Name = 'DriverLoading'
            RelativePath = 'Drivers'
            Initializer = 'Initialize-RecoveryDriverLoading'
            OptionalCapability = $true
        }
        [pscustomobject]@{
            Name = 'Diagnostics'
            RelativePath = 'Diagnostics'
            Initializer = 'Initialize-RecoveryDiagnostics'
            OptionalCapability = $true
        }
    )
    $moduleState = [ordered]@{}
    $moduleStatuses = [ordered]@{}

    # The installed-driver inventory is the slowest initializer (about 10 s in
    # WinPE) and is independent of the others: start it now, join it in its
    # normal position below.
    $driverInventoryTask = $null
    if (Test-RecoveryPlatformModuleEnabled `
            -Configuration $configuration -Name 'DriverLoading') {
        $driverInventoryTask = Start-RecoveryBackgroundInitializer `
            -PlatformRoot $PlatformRoot -Name 'DriverLoading' `
            -RelativePath 'Drivers' `
            -Initializer 'Initialize-RecoveryDriverLoading'
    }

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
            $moduleStatuses[$module.Name] = [pscustomobject][ordered]@{
                State = 'DisabledByProfile'
                Reason = 'ConfigurationDisabled'
                Enabled = $false
                Initialized = $false
                Error = $null
            }
            continue
        }

        if (Get-Command Write-RecoveryLog -ErrorAction SilentlyContinue) {
            Write-RecoveryLog `
                -Level Debug `
                -Message "Loading module: $($module.Name)"
        }

        try {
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

            if ($module.Name -eq 'Networking') {
                $moduleState[$module.Name] = & $initializer -Configuration $configuration
            }
            elseif ($module.Name -eq 'DriverLoading' -and
                    $null -ne $driverInventoryTask) {
                $task = $driverInventoryTask
                $driverInventoryTask = $null
                $moduleState[$module.Name] = Receive-RecoveryBackgroundInitializer `
                    -Task $task
            }
            else { $moduleState[$module.Name] = & $initializer }
            $moduleStatuses[$module.Name] = [pscustomobject][ordered]@{
                State = 'Available'
                Reason = 'Initialized'
                Enabled = $true
                Initialized = $true
                Error = $null
            }
        }
        catch {
            $optionalProperty = $module.PSObject.Properties['OptionalCapability']
            $isOptionalCapability = $null -ne $optionalProperty -and
                [bool]$optionalProperty.Value
            if (-not $isOptionalCapability) { throw }
            $moduleState[$module.Name] = $null
            $moduleStatuses[$module.Name] = [pscustomobject][ordered]@{
                State = 'InitializationFailed'
                Reason = 'ModuleInitializationFailed'
                Enabled = $true
                Initialized = $false
                Error = [pscustomobject][ordered]@{
                    Type = $_.Exception.GetType().FullName
                    Message = $_.Exception.Message
                    FullyQualifiedErrorId = $_.FullyQualifiedErrorId
                    ScriptStackTrace = $_.ScriptStackTrace
                }
            }
            if (Get-Command Write-RecoveryLog -ErrorAction SilentlyContinue) {
                Write-RecoveryLog -Level Warning -Message (
                    "Optional capability initialization failed: {0}. {1}" -f
                    $module.Name, $_.Exception.Message)
            }
            continue
        }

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
        Time = Get-RecoveryTimeStatus
        Environment = $moduleState.Environment
        Storage = $moduleState.Storage
        Networking = $moduleState.Networking
        DriverLoading = $moduleState.DriverLoading
        Providers = $providers
        RuntimeIdentity = $runtimeIdentity
        Diagnostics = $moduleState.Diagnostics
        Repositories = @()
        PlatformDataCandidates = @()
        Modules = [pscustomobject]$moduleState
        ModuleStates = [pscustomobject]$moduleStatuses
    }
}


function Invoke-RecoveryShutdown {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][string]$WpeUtilPath)

    $output = @(& $WpeUtilPath 'shutdown' 2>&1)
    return [pscustomobject][ordered]@{
        ExitCode = $LASTEXITCODE
        Output = @($output | ForEach-Object { [string]$_ })
    }
}

function Stop-RecoveryPlatform {
    <# .SYNOPSIS Shuts down an explicitly identified active WinPE runtime. #>
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$Context)

    if ($null -eq $Context.Environment -or -not [bool]$Context.Environment.IsWinPE) {
        throw 'Recovery shutdown is available only in an active WinPE context.'
    }
    $path = [string]$Context.Environment.Capabilities.WpeUtilPath
    if ([string]::IsNullOrWhiteSpace($path) -or
            -not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw 'The active WinPE context does not contain a usable wpeutil.exe path.'
    }
    $result = Invoke-RecoveryShutdown -WpeUtilPath $path
    if ($result.ExitCode -ne 0) {
        throw "WinPE shutdown failed with exit code $($result.ExitCode): $($result.Output -join ' ')"
    }
    return $result
}

Export-ModuleMember -Function @(
    'Start-RecoveryPlatform'
    'Stop-RecoveryPlatform'
)
