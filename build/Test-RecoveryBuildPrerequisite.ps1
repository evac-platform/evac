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

    [switch]$AsJson,

    [switch]$PassThru
)

$ErrorActionPreference = 'Stop'
$repositoryRoot = Split-Path -Parent $PSScriptRoot
$buildPlanningPath = Join-Path $PSScriptRoot 'Recovery.BuildPlanning.psd1'
$validationPath = Join-Path $PSScriptRoot 'Recovery.BuildValidation.psm1'

Import-Module $buildPlanningPath -Force -ErrorAction Stop
Import-Module $validationPath -Force -ErrorAction Stop

$adkParameters = @{}
if ($PSBoundParameters.ContainsKey('AdkRoot')) {
    $adkParameters.AdkRoot = $AdkRoot
}
$adkEnvironment = Resolve-RecoveryAdkEnvironment @adkParameters

if ([string]::IsNullOrWhiteSpace($OptionalComponentRoot)) {
    $OptionalComponentRoot = $adkEnvironment.OptionalComponentRoot
}
if ([string]::IsNullOrWhiteSpace($BuildProfilePath)) {
    $BuildProfilePath = Join-Path `
        $PSScriptRoot `
        'profiles/WinPE-Recovery.amd64.psd1'
}
$buildProfile = Import-RecoveryWinPEBuildProfile `
    -ProfilePath $BuildProfilePath `
    -OptionalComponentRoot $OptionalComponentRoot `
    -AllowMissingPackages

$result = Test-RecoveryBuildPrerequisite `
    -SourceWim $SourceWim `
    -ImageIndex $ImageIndex `
    -BuildProfile $buildProfile `
    -AdkEnvironment $adkEnvironment `
    -OptionalComponentPath $OptionalComponentPath

if ($AsJson) {
    $result | ConvertTo-Json -Depth 10
}
elseif ($PassThru) {
    $result
}
else {
    Format-RecoveryBuildQualificationReport -InputObject $result
}
