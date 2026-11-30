#Requires -Version 5.1
#Requires -RunAsAdministrator
[CmdletBinding()]
param([Parameter(Mandatory)][string]$PayloadRoot,[Parameter(Mandatory)][string]$SessionRoot)
$ErrorActionPreference='Stop'
Import-Module (Join-Path $PayloadRoot 'Scout.AdkSetup.psm1') -Force
Import-Module (Join-Path $PayloadRoot 'Setup.Engine.psm1') -Force
try {
    $selection=Get-Content (Join-Path $SessionRoot 'selection.json') -Raw|ConvertFrom-Json
    $msi=@(Get-ChildItem -LiteralPath $PayloadRoot -Filter 'EVAC-Builder-*-x64.msi')
    if($msi.Count -ne 1){throw 'The EVAC MSI payload is missing.'}
    $result=Invoke-EvacSetupSelection -Selection $selection -MsiPath $msi[0].FullName -SessionRoot $SessionRoot
    Write-ScoutSetupProgress $SessionRoot 'Installation complete' $(if($result.RestartRequired){'Restart Windows before building recovery media.'}else{'Your selected components are ready.'}) 'Complete'
}
catch {
    $result=[pscustomobject]@{Success=$false;InstalledRoot=$null;RestartRequired=$false;Error=$_.Exception.Message}
    Write-ScoutSetupProgress $SessionRoot 'Installation needs attention' $_.Exception.Message 'Error'
}
[IO.File]::WriteAllText((Join-Path $SessionRoot 'setup-result.json'),($result|ConvertTo-Json -Compress),(New-Object Text.UTF8Encoding($false)))
if(-not $result.Success){exit 1}
