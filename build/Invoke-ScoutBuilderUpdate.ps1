#Requires -Version 5.1
<# Background worker for the Builder UI. Emits one JSON result; never installs. #>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Check', 'Download')][string]$Action,
    [Parameter(Mandatory)][version]$CurrentVersion,
    [ValidatePattern('^\d+\.\d+\.\d+$')][string]$Version
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Import-Module (Join-Path $PSScriptRoot 'Scout.BuilderUpdate.psm1') -Force
try {
    $data = if ($Action -eq 'Check') {
        Get-ScoutBuilderUpdate -CurrentVersion $CurrentVersion
    }
    else {
        if (-not $Version) { throw 'Choose a newer Builder version first.' }
        Save-ScoutBuilderUpdate -CurrentVersion $CurrentVersion -Version $Version -DownloadRoot (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'EVAC\BuilderUpdates')
    }
    [pscustomobject]@{ Success = $true; Data = $data; Error = $null } | ConvertTo-Json -Depth 8 -Compress
}
catch {
    [pscustomobject]@{ Success = $false; Data = $null; Error = $_.Exception.Message } | ConvertTo-Json -Depth 8 -Compress
    exit 1
}
