#Requires -Version 5.1
[CmdletBinding()]
param(
    [Parameter()]
    [string] $AdkRoot,

    [Parameter()]
    [switch] $ValidateOnly,

    [Parameter()]
    [switch] $IncludeIso
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($env:OS -ne 'Windows_NT') {
    throw 'WinPE image assembly requires Windows, a local ADK, and the WinPE add-on.'
}

if ([string]::IsNullOrWhiteSpace($AdkRoot)) {
    $AdkRoot = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\Assessment and Deployment Kit'
}

if (-not (Test-Path -LiteralPath $AdkRoot -PathType Container)) {
    throw "Windows ADK root was not found: $AdkRoot"
}

$winPeRoot = Join-Path $AdkRoot 'Windows Preinstallation Environment'
if (-not (Test-Path -LiteralPath $winPeRoot -PathType Container)) {
    throw "Windows PE add-on was not found beneath: $AdkRoot"
}

Write-Host 'Build prerequisites located. No image has been generated.'

if (-not $ValidateOnly) {
    throw 'Image assembly is not implemented. Use -ValidateOnly for prerequisite validation.'
}

if ($IncludeIso) {
    throw 'Optional ISO generation is not implemented.'
}
