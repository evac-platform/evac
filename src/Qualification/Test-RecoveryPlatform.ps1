#Requires -Version 5.1

[CmdletBinding()]
param (
    [string]$PlatformRoot = (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)),

    [string]$EvidencePath
)

$ErrorActionPreference = 'Stop'
$checks = New-Object System.Collections.Generic.List[object]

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

foreach ($commandName in @(
        'Get-Disk'
        'Get-Partition'
        'Get-Volume'
        'Get-WindowsImage'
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
        Import-Module -Name $moduleName -Force -ErrorAction Stop
        $module = Get-Module -Name $moduleName -ErrorAction Stop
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
    'src\Environment\Recovery.Environment.psd1'
    'src\Storage\Recovery.Storage.psd1'
    'src\Imaging\Engine\Recovery.Imaging.psd1'
    'src\ImageManagement\Recovery.ImageManagement.psd1'
    'src\Bootstrap\Recovery.Bootstrap.psd1'
)
foreach ($relativeModulePath in $modulePaths) {
    Add-QualificationCheck -Name "PlatformModule:$relativeModulePath" -Test {
        $modulePath = Join-Path $PlatformRoot $relativeModulePath
        Import-Module -Name $modulePath -Force -ErrorAction Stop
        $modulePath
    }.GetNewClosure()
}

$failed = @($checks | Where-Object { -not $_.Passed })
$result = [pscustomobject][ordered]@{
    SchemaId = 'winpe-recovery.runtime-qualification'
    SchemaVersion = '1.0'
    QualifiedAtUtc = [DateTime]::UtcNow.ToString('o')
    ComputerName = $env:COMPUTERNAME
    PowerShellVersion = [string]$PSVersionTable.PSVersion
    IsWinPE = Test-Path -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT'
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
if (-not $result.Passed) {
    throw 'WinPE runtime PowerShell qualification failed. Inspect the returned checks or evidence file.'
}
