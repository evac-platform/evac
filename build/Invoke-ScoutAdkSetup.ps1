#Requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Prepare', 'Install')][string]$Action,
    [Parameter(Mandatory)][string]$SessionRoot,
    [string]$AdkRoot,
    [switch]$LicensesAccepted,
    [switch]$ReplaceExisting
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Import-Module (Join-Path $PSScriptRoot 'Scout.BuilderModel.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'Scout.AdkSetup.psm1') -Force
try {
    $data = if ($Action -eq 'Prepare') {
        $status = if ($AdkRoot) { Get-ScoutAdkPrerequisiteStatus -AdkRoot $AdkRoot } else { Get-ScoutAdkPrerequisiteStatus }
        Save-ScoutAdkSetupPackages -Status $status -SessionRoot $SessionRoot -ReplaceExisting:$ReplaceExisting
    }
    else {
        Invoke-ScoutAdkSetupInstall -SessionRoot $SessionRoot -AdkRoot $AdkRoot -LicensesAccepted:$LicensesAccepted -ReplaceExisting:$ReplaceExisting
    }
    $result = [pscustomobject]@{ Success = $true; Data = $data; Error = $null }
}
catch { $result = [pscustomobject]@{ Success = $false; Data = $null; Error = $_.Exception.Message } }
$json = $result | ConvertTo-Json -Depth 8 -Compress
if ($Action -eq 'Install') {
    $temporary = Join-Path $SessionRoot 'result.tmp'
    [IO.File]::WriteAllText($temporary, $json, (New-Object Text.UTF8Encoding($false)))
    Move-Item -LiteralPath $temporary -Destination (Join-Path $SessionRoot 'result.json') -Force
}
else { $json }
if (-not $result.Success) { exit 1 }
