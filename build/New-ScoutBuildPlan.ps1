#Requires -Version 5.1

[CmdletBinding()]
param (
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$SourceWim,

    [Parameter(Mandatory)]
    [ValidateRange(1, [int]::MaxValue)]
    [int]$ImageIndex,

    [string]$PlatformRoot = (Split-Path -Parent $PSScriptRoot),

    [string]$WorkRoot,

    [string]$OutputWim,

    [switch]$IncludeIso,

    [string]$OutputIso,

    [string]$ChromiumRoot,

    [string]$ExplorerPlusPlusRoot,

    [string]$WlanRoot,

    [ValidateNotNullOrEmpty()]
    [string]$PayloadRelativePath = 'EVAC',

    [string]$OptionalComponentRoot,

    [string]$BuildProfilePath,

    [string[]]$OptionalComponentPath = @(),

    [switch]$AsJson
)

$ErrorActionPreference = 'Stop'

$repositoryRoot = Split-Path -Parent $PSScriptRoot
$modulePath = Join-Path $PSScriptRoot 'Scout.BuildPlanning.psd1'

if (-not (Test-Path -LiteralPath $modulePath -PathType Leaf)) {
    throw "Build planning module was not found: $modulePath"
}

Import-Module $modulePath -Force -ErrorAction Stop

$buildProfile = $null
if (-not [string]::IsNullOrWhiteSpace($OptionalComponentRoot)) {
    if ([string]::IsNullOrWhiteSpace($BuildProfilePath)) {
        $BuildProfilePath = Join-Path `
            $PSScriptRoot `
            'profiles/EVAC-Scout.amd64.psd1'
    }
    $buildProfile = Import-ScoutWinPEBuildProfile `
        -ProfilePath $BuildProfilePath `
        -OptionalComponentRoot $OptionalComponentRoot
}
elseif (-not [string]::IsNullOrWhiteSpace($BuildProfilePath)) {
    throw 'BuildProfilePath requires OptionalComponentRoot.'
}

$parameters = @{
    SourceWim   = $SourceWim
    ImageIndex  = $ImageIndex
    PlatformRoot = $PlatformRoot
    IncludeIso  = $IncludeIso
    PayloadRelativePath = $PayloadRelativePath
    OptionalComponentPath = $OptionalComponentPath
    BuildProfile = $buildProfile
    ChromiumRoot = $ChromiumRoot
    ExplorerPlusPlusRoot = $ExplorerPlusPlusRoot
    WlanRoot = $WlanRoot
}
if ($PSBoundParameters.ContainsKey('WorkRoot')) {
    $parameters.WorkRoot = $WorkRoot
}
if ($PSBoundParameters.ContainsKey('OutputWim')) {
    $parameters.OutputWim = $OutputWim
}
if ($PSBoundParameters.ContainsKey('OutputIso')) {
    $parameters.OutputIso = $OutputIso
}

$plan = New-ScoutImageBuildPlan @parameters
if ($AsJson) {
    $plan | ConvertTo-Json -Depth 8
}
else {
    $plan
}
