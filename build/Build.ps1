#Requires -Version 5.1

[CmdletBinding()]
param (
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$SourceWim,

    [Parameter(Mandatory)]
    [ValidateRange(1, [int]::MaxValue)]
    [int]$ImageIndex,

    [string]$AdkRoot,

    [string]$OptionalComponentRoot,

    [string]$BuildProfilePath,

    [string[]]$OptionalComponentPath = @(),

    [switch]$ValidateOnly,

    [switch]$IncludeIso
)

$ErrorActionPreference = 'Stop'

if ($IncludeIso) {
    throw 'Optional ISO generation is not implemented. The WIM remains the primary artifact.'
}
if (-not $ValidateOnly) {
    throw 'Build.ps1 is a validation-only compatibility entry. Use Invoke-RecoveryBuild.ps1 for a confirmed build.'
}

$parameters = @{
    SourceWim = $SourceWim
    ImageIndex = $ImageIndex
    OptionalComponentPath = $OptionalComponentPath
}
if ($PSBoundParameters.ContainsKey('OptionalComponentRoot')) {
    $parameters.OptionalComponentRoot = $OptionalComponentRoot
}
if ($PSBoundParameters.ContainsKey('AdkRoot')) {
    $parameters.AdkRoot = $AdkRoot
}
if ($PSBoundParameters.ContainsKey('BuildProfilePath')) {
    $parameters.BuildProfilePath = $BuildProfilePath
}

& (Join-Path $PSScriptRoot 'Test-RecoveryBuildPrerequisite.ps1') @parameters
