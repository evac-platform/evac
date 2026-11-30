#Requires -Version 5.1
<# Shell-owned worker. Payload modules are imported only in this child process. #>
[CmdletBinding()]
param (
    [Parameter(Mandatory)][string]$BuilderRoot,
    [Parameter(Mandatory)][string]$ScriptSetRoot,
    [string]$AdkRoot
)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
Set-StrictMode -Version Latest
try {
    Import-Module (Join-Path $BuilderRoot 'build/Scout.BuilderModel.psm1') -Force
    Import-Module (Join-Path $ScriptSetRoot 'build/Scout.BuildValidation.psm1') -Force
    Import-Module (Join-Path $ScriptSetRoot 'build/Scout.BuildElevationBroker.psm1') -Force
    $prerequisite = if ($AdkRoot) { Get-ScoutAdkPrerequisiteStatus -AdkRoot $AdkRoot } else { Get-ScoutAdkPrerequisiteStatus }
    $adk = $null
    $adkError = $null
    try { $adk = Resolve-ScoutAdkEnvironment -AdkRoot $prerequisite.AdkRoot }
    catch { $adkError = $_.Exception.Message }
    $brokerReady = $false
    try { $brokerReady = [bool](Test-ScoutElevationBrokerAvailable) } catch { $brokerReady = $false }
    [pscustomobject]@{
        Prerequisite = $prerequisite
        Adk = $adk
        AdkError = $adkError
        BrokerReady = $brokerReady
        BaseName = Get-ScoutBuilderDefaultBaseName -PlatformRoot $ScriptSetRoot
    } | ConvertTo-Json -Depth 8 -Compress
}
catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
