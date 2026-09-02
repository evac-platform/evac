#Requires -Version 5.1

[CmdletBinding()]
param (
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$OutputWim,

    [string]$ProvenancePath,

    [string]$SourceWim,

    [switch]$AsJson
)

$ErrorActionPreference = 'Stop'
$repositoryRoot = Split-Path -Parent $PSScriptRoot
$imageManagementPath = Join-Path `
    (Join-Path (Join-Path $repositoryRoot 'modules') 'ImageManagement') `
    'Recovery.ImageManagement.psm1'
$validationPath = Join-Path $PSScriptRoot 'Recovery.BuildValidation.psm1'

Import-Module $imageManagementPath -Force -ErrorAction Stop
Import-Module $validationPath -Force -ErrorAction Stop

$parameters = @{ OutputWim = $OutputWim }
if ($PSBoundParameters.ContainsKey('ProvenancePath')) {
    $parameters.ProvenancePath = $ProvenancePath
}
if ($PSBoundParameters.ContainsKey('SourceWim')) {
    $parameters.SourceWim = $SourceWim
}

$result = Test-RecoveryBuildArtifact @parameters
if ($AsJson) {
    $result | ConvertTo-Json -Depth 8
}
else {
    $result
}
