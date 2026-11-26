#Requires -Version 5.1

[CmdletBinding()]
param (
    [string]$PlatformRoot,

    [string]$EvidencePath,

    [switch]$NoThrow
)

$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($PlatformRoot)) {
    $PlatformRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
}
$timeModule = Join-Path $PlatformRoot 'src\Core\Time\Prime.Time.psd1'
Import-Module $timeModule -ErrorAction Stop
$checks = New-Object System.Collections.Generic.List[object]
$runtimeBuildIdentity = $null

function ConvertTo-PrimeQualificationException {
    param ([AllowNull()][System.Exception]$Exception)

    if ($null -eq $Exception) { return $null }
    return [pscustomobject][ordered]@{
        Type = $Exception.GetType().FullName
        Message = $Exception.Message
        StackTrace = $Exception.StackTrace
        InnerException = ConvertTo-PrimeQualificationException `
            -Exception $Exception.InnerException
    }
}

function ConvertTo-PrimeQualificationError {
    param ([Parameter(Mandatory)][System.Management.Automation.ErrorRecord]$ErrorRecord)

    $invocation = $ErrorRecord.InvocationInfo
    return [pscustomobject][ordered]@{
        Exception = ConvertTo-PrimeQualificationException `
            -Exception $ErrorRecord.Exception
        FullyQualifiedErrorId = $ErrorRecord.FullyQualifiedErrorId
        CategoryInfo = [string]$ErrorRecord.CategoryInfo
        ScriptName = $(if ($null -eq $invocation) { $null } else {
                $invocation.ScriptName
            })
        LineNumber = $(if ($null -eq $invocation) { $null } else {
                $invocation.ScriptLineNumber
            })
        PositionMessage = $(if ($null -eq $invocation) { $null } else {
                $invocation.PositionMessage
            })
        ScriptStackTrace = $ErrorRecord.ScriptStackTrace
    }
}

function Add-QualificationCheck {
    param (
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][scriptblock]$Test
    )

    try {
        $detail = & $Test
        $checks.Add([pscustomobject][ordered]@{
                Name = $Name
                Passed = $true
                Detail = [string]$detail
                Diagnostics = $null
            })
    }
    catch {
        $checks.Add([pscustomobject][ordered]@{
                Name = $Name
                Passed = $false
                Detail = "Qualification check '$Name' failed: $($_.Exception.Message)"
                Diagnostics = ConvertTo-PrimeQualificationError -ErrorRecord $_
            })
    }
}

Add-QualificationCheck -Name 'WinPEEnvironment' -Test {
    if (-not (Test-Path -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT')) {
        throw 'The WinPE MiniNT marker is absent; this is not boot qualification.'
    }
    'WinPE environment marker detected.'
}
Add-QualificationCheck -Name 'PowerShellVersion' -Test {
    if ($PSVersionTable.PSVersion.Major -lt 5) {
        throw "Unsupported Windows PowerShell version: $($PSVersionTable.PSVersion)"
    }
    [string]$PSVersionTable.PSVersion
}
Add-QualificationCheck -Name 'ConsoleHost' -Test {
    if ($null -eq $Host -or $null -eq $Host.UI) {
        throw 'A usable PowerShell host UI is unavailable.'
    }
    if ($Host.Name -ne 'ConsoleHost') {
        throw "Unsupported PowerShell host for the console TUI: $($Host.Name)"
    }
    [string]$Host.Name
}
Add-QualificationCheck -Name 'ConsoleInput' -Test {
    if ($null -eq $Host.UI.RawUI) {
        throw 'The console raw UI required for keyboard input is unavailable.'
    }
    $readKey = $Host.UI.RawUI | Get-Member -Name ReadKey -MemberType Method
    if ($null -eq $readKey) {
        throw 'The console host does not expose keyboard ReadKey input.'
    }
    'Raw console keyboard input is available.'
}
Add-QualificationCheck -Name 'ConsoleRendering' -Test {
    foreach ($commandName in @('Clear-Host', 'Write-Host')) {
        [void](Get-Command -Name $commandName -ErrorAction Stop)
    }
    'Plain-text console rendering commands are available.'
}

Add-QualificationCheck -Name 'RuntimeBuildIdentity' -Test {
    $identityPath = Join-Path $PlatformRoot 'build-provenance.json'
    if (-not (Test-Path -LiteralPath $identityPath -PathType Leaf)) {
        throw "Embedded runtime build identity was not found: $identityPath"
    }
    $script:runtimeBuildIdentity = Get-Content `
        -LiteralPath $identityPath `
        -Raw `
        -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    if ($script:runtimeBuildIdentity.SchemaId -notin
            @('evac.runtime-build','winpe-recovery.runtime-build')) {
        throw 'Embedded runtime build identity schema is invalid.'
    }
    "Profile $($script:runtimeBuildIdentity.BuildProfile.Id), Git $($script:runtimeBuildIdentity.GitCommit)"
}

foreach ($commandName in @(
        'Get-Disk'
        'Get-Partition'
        'Get-Volume'
        'Clear-Disk'
        'Initialize-Disk'
        'New-Partition'
        'Remove-Partition'
        'Format-Volume'
        'Get-WindowsImage'
        'New-WindowsImage'
        'Get-WmiObject'
        'Get-CimInstance'
    )) {
    Add-QualificationCheck -Name "Command:$commandName" -Test {
        $command = Get-Command -Name $commandName -ErrorAction Stop
        '{0} ({1})' -f $command.Name, $command.ModuleName
    }.GetNewClosure()
}

foreach ($moduleName in @('Storage', 'Dism')) {
    Add-QualificationCheck -Name "Module:$moduleName" -Test {
        $module = Import-Module -Name $moduleName -PassThru -ErrorAction Stop
        '{0} {1}' -f $module.Name, $module.Version
    }.GetNewClosure()
}

Add-QualificationCheck -Name 'WMIQuery' -Test {
    $operatingSystem = Get-WmiObject `
        -Class Win32_OperatingSystem `
        -ErrorAction Stop
    if ($null -eq $operatingSystem) {
        throw 'Win32_OperatingSystem returned no result.'
    }
    [string]$operatingSystem.Version
}
Add-QualificationCheck -Name 'CIMQuery' -Test {
    $operatingSystem = Get-CimInstance `
        -ClassName Win32_OperatingSystem `
        -ErrorAction Stop
    if ($null -eq $operatingSystem) {
        throw 'Win32_OperatingSystem returned no result.'
    }
    [string]$operatingSystem.Version
}

Add-QualificationCheck -Name 'NetworkCapability' -Test {
    $modulePath = Join-Path $PlatformRoot `
        'src\Networking\Prime.Networking.psd1'
    Import-Module -Name $modulePath -ErrorAction Stop
    $inventory = Prime.Networking\Get-PrimeNetworkInventory
    if ([string]$inventory.CapabilityState -ne 'Available') {
        return ('WARNING: optional networking capability is {0}: {1}.' -f
            $inventory.CapabilityState, $inventory.CapabilityReason)
    }
    'Networking capability is available.'
}
Add-QualificationCheck -Name 'DriverLoadCapability' -Test {
    $modulePath = Join-Path $PlatformRoot `
        'src\Drivers\Prime.DriverLoading.psd1'
    Import-Module -Name $modulePath -ErrorAction Stop
    $inventory = Prime.DriverLoading\Get-PrimeDriverInventory
    if ([string]$inventory.DriverLoadCapabilityState -ne 'Available') {
        return ('WARNING: optional runtime driver loading is {0}: {1}.' -f
            $inventory.DriverLoadCapabilityState,
            $inventory.DriverLoadCapabilityReason)
    }
    'Runtime driver loading is available.'
}

$modulePaths = @(
    'src\Core\Operations\Prime.Core.psd1'
    'src\Core\Configuration\Prime.Configuration.psd1'
    'src\Core\Logging\Prime.Logging.psd1'
    'src\Core\Time\Prime.Time.psd1'
    'src\Commands\Prime.Commands.psd1'
    'src\Tui\Prime.Tui.psd1'
    'src\Capture\Prime.CaptureExecution.psd1'
    'src\Deployment\Prime.DeploymentExecution.psd1'
    'src\Deployment\Prime.DeploymentVerification.psd1'
    'src\BootRepair\Prime.BootRepairExecution.psd1'
    'src\BootRepair\Prime.BootRepairVerification.psd1'
    'src\Layout\Prime.LayoutExecution.psd1'
    'src\Layout\Providers\MicrosoftStorage\Prime.Layout.MicrosoftStorage.psd1'
    'src\Layout\Prime.LayoutVerification.psd1'
    'src\Validation\Prime.Validation.psd1'
    'src\Environment\Prime.Environment.psd1'
    'src\Storage\Prime.Storage.psd1'
    'src\Networking\Prime.Networking.psd1'
    'src\Drivers\Prime.DriverLoading.psd1'
    'src\Diagnostics\Prime.Diagnostics.psd1'
    'src\Imaging\Engine\Prime.Imaging.psd1'
    'src\ImageManagement\Prime.ImageManagement.psd1'
    'src\Bootstrap\Prime.Bootstrap.psd1'
)
foreach ($relativeModulePath in $modulePaths) {
    Add-QualificationCheck -Name "PlatformModule:$relativeModulePath" -Test {
        $modulePath = Join-Path $PlatformRoot $relativeModulePath
        Import-Module -Name $modulePath -ErrorAction Stop
        $modulePath
    }.GetNewClosure()
}

Add-QualificationCheck -Name 'TuiFoundation' -Test {
    $tuiModule = Join-Path $PlatformRoot 'src\Tui\Prime.Tui.psd1'
    Import-Module -Name $tuiModule -ErrorAction Stop
    $context = [pscustomobject]@{
        ContextVersion = '1.0'
        SessionId = [Guid]::NewGuid()
    }
    $foundation = Prime.Tui\Test-PrimeTuiFoundation `
        -PlatformContext $context `
        -Width 78
    'TUI production state and renderer initialized ({0} pages, {1} lines).' -f
        $foundation.PageCount, $foundation.RenderedLineCount
}

$failed = @($checks | Where-Object { -not $_.Passed })
$result = [pscustomobject][ordered]@{
    SchemaId = 'evac.runtime-qualification'
    SchemaVersion = '1.1'
    QualifiedAtUtc = (Get-PrimeUtcNow).ToString('o')
    ComputerName = $env:COMPUTERNAME
    PowerShellVersion = [string]$PSVersionTable.PSVersion
    IsWinPE = Test-Path -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT'
    Time = Get-PrimeTimeStatus
    BuildIdentity = $(if ($null -eq $runtimeBuildIdentity) { $null } else {
            [pscustomobject][ordered]@{
                SchemaVersion = $runtimeBuildIdentity.SchemaVersion
                PlatformVersion = $runtimeBuildIdentity.PlatformVersion
                GitCommit = $runtimeBuildIdentity.GitCommit
                SourceTreeDirty = $runtimeBuildIdentity.SourceTreeDirty
                SourceTreeStatus = $runtimeBuildIdentity.SourceTreeStatus
                BuildTimestampUtc = $runtimeBuildIdentity.BuildTimestampUtc
                ProfileId = $runtimeBuildIdentity.BuildProfile.Id
                ProfileVersion = $runtimeBuildIdentity.BuildProfile.Version
                Architecture = $runtimeBuildIdentity.Architecture
                AdkVersion = $runtimeBuildIdentity.AdkVersion
                WinPEVersion = $runtimeBuildIdentity.WinPEVersion
                Language = $runtimeBuildIdentity.Language
            }
        })
    Passed = $failed.Count -eq 0
    Checks = $checks.ToArray()
}

if (-not [string]::IsNullOrWhiteSpace($EvidencePath)) {
    $resolvedEvidencePath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath(
        $EvidencePath
    )
    $parent = [System.IO.Path]::GetDirectoryName($resolvedEvidencePath)
    if (-not [System.IO.Directory]::Exists($parent)) {
        [void][System.IO.Directory]::CreateDirectory($parent)
    }
    [System.IO.File]::WriteAllText(
        $resolvedEvidencePath,
        ($result | ConvertTo-Json -Depth 6),
        (New-Object System.Text.UTF8Encoding($false))
    )
}

$result
if (-not $result.Passed -and -not $NoThrow) {
    throw 'WinPE runtime PowerShell qualification failed. Inspect the returned checks or evidence file.'
}
