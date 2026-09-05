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
$checks = New-Object System.Collections.Generic.List[object]
$runtimeBuildIdentity = $null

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
            })
    }
    catch {
        $checks.Add([pscustomobject][ordered]@{
                Name = $Name
                Passed = $false
                Detail = $_.Exception.Message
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
    if ($script:runtimeBuildIdentity.SchemaId -ne
            'winpe-recovery.runtime-build') {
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

$modulePaths = @(
    'src\Core\Operations\Recovery.Core.psd1'
    'src\Core\Configuration\Recovery.Configuration.psd1'
    'src\Core\Logging\Recovery.Logging.psd1'
    'src\Commands\Recovery.Commands.psd1'
    'src\Tui\Recovery.Tui.psd1'
    'src\Capture\Recovery.CaptureExecution.psd1'
    'src\Deployment\Recovery.DeploymentExecution.psd1'
    'src\Deployment\Recovery.DeploymentVerification.psd1'
    'src\BootRepair\Recovery.BootRepairExecution.psd1'
    'src\BootRepair\Recovery.BootRepairVerification.psd1'
    'src\Layout\Recovery.LayoutExecution.psd1'
    'src\Layout\Providers\MicrosoftStorage\Recovery.Layout.MicrosoftStorage.psd1'
    'src\Layout\Recovery.LayoutVerification.psd1'
    'src\Validation\Recovery.Validation.psd1'
    'src\Environment\Recovery.Environment.psd1'
    'src\Storage\Recovery.Storage.psd1'
    'src\Imaging\Engine\Recovery.Imaging.psd1'
    'src\ImageManagement\Recovery.ImageManagement.psd1'
    'src\Bootstrap\Recovery.Bootstrap.psd1'
)
foreach ($relativeModulePath in $modulePaths) {
    Add-QualificationCheck -Name "PlatformModule:$relativeModulePath" -Test {
        $modulePath = Join-Path $PlatformRoot $relativeModulePath
        Import-Module -Name $modulePath -ErrorAction Stop
        $modulePath
    }.GetNewClosure()
}

Add-QualificationCheck -Name 'TuiFoundation' -Test {
    $tuiModule = Join-Path $PlatformRoot 'src\Tui\Recovery.Tui.psd1'
    Import-Module -Name $tuiModule -ErrorAction Stop
    $context = [pscustomobject]@{
        ContextVersion = '1.0'
        SessionId = [Guid]::NewGuid()
    }
    $state = Recovery.Tui\New-RecoveryTuiState -PlatformContext $context
    $screen = @(Recovery.Tui\Format-RecoveryTuiScreen -State $state -Width 78)
    if ($state.Pages.Count -ne 10 -or $screen.Count -eq 0 -or
            $screen[0] -notmatch '^\+-+\+$') {
        throw 'The TUI could not initialize its navigation and plain-text renderer.'
    }
    'TUI navigation state and fixed-width ASCII renderer initialized.'
}

$failed = @($checks | Where-Object { -not $_.Passed })
$result = [pscustomobject][ordered]@{
    SchemaId = 'winpe-recovery.runtime-qualification'
    SchemaVersion = '1.1'
    QualifiedAtUtc = [DateTime]::UtcNow.ToString('o')
    ComputerName = $env:COMPUTERNAME
    PowerShellVersion = [string]$PSVersionTable.PSVersion
    IsWinPE = Test-Path -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT'
    BuildIdentity = $(if ($null -eq $runtimeBuildIdentity) { $null } else {
            [pscustomobject][ordered]@{
                SchemaVersion = $runtimeBuildIdentity.SchemaVersion
                PlatformVersion = $runtimeBuildIdentity.PlatformVersion
                GitCommit = $runtimeBuildIdentity.GitCommit
                SourceTreeDirty = $runtimeBuildIdentity.SourceTreeDirty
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
