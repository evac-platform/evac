#Requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Check', 'Apply')][string]$Action,
    [string]$Version
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$builderRoot = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $PSScriptRoot 'Scout.ScriptSetUpdate.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'Scout.BuilderModel.psm1') -Force
$local = $null
try {
    if ($Action -eq 'Apply') {
        $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
        if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Applying scripts requires administrator consent.' }
        Install-ScoutScriptSet -Version $Version -BuilderRoot $builderRoot | Out-Null
        exit 0
    }
    $builder = Get-ScoutBuilderVersion $builderRoot
    $local = Resolve-ScoutScriptSet $builderRoot $builder
    $release = Get-ScoutScriptUpdate $local.Version
    if ($null -eq $release) {
        [pscustomobject]@{ Status = 'Current'; Version = $local.Version; Message = "Using scripts $($local.Version)." } | ConvertTo-Json -Compress
        exit 0
    }
    $temporary = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) ('EVAC/ScriptChecks/' + [guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($temporary)
    try {
        $archive = Join-Path $temporary $release.FileName
        Save-ScoutScriptArchive $release $archive
        $manifest = Get-ScoutScriptArchiveManifest $archive $release
        $compatible = Test-ScoutScriptBuilderCompatibility $manifest $builder
        [pscustomobject]@{
            Status = $(if ($compatible) { 'Available' } else { 'Incompatible' })
            Version = $release.Version
            Message = $(if ($compatible) { "Scripts $($release.Version) available" } else { "Scripts $($release.Version) require Builder $($manifest.MinimumBuilderVersion). Using scripts $($local.Version)." })
        } | ConvertTo-Json -Compress
    }
    finally { Remove-Item -LiteralPath $temporary -Recurse -Force }
}
catch {
    if ($Action -eq 'Apply') { [Console]::Error.WriteLine($_.Exception.Message); exit 1 }
    $version = if ($local) { $local.Version } else { $null }
    [pscustomobject]@{ Status = 'Unavailable'; Version = $version; Message = ("Script check unavailable. Using scripts $version. " + $_.Exception.Message) } | ConvertTo-Json -Compress
}
