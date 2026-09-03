#Requires -Version 5.1

[CmdletBinding()]
param (
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$OutputWim,

    [string]$ProvenancePath,

    [string]$SourceWim,

    [string]$BuildProfilePath,

    [string]$ChecksumPath,

    [switch]$AsJson
)

$ErrorActionPreference = 'Stop'
$repositoryRoot = Split-Path -Parent $PSScriptRoot
$validationPath = Join-Path $PSScriptRoot 'Recovery.BuildValidation.psm1'

Import-Module $validationPath -Force -ErrorAction Stop

$parameters = @{ OutputWim = $OutputWim }
if ($PSBoundParameters.ContainsKey('ProvenancePath')) {
    $parameters.ProvenancePath = $ProvenancePath
}
if ($PSBoundParameters.ContainsKey('SourceWim')) {
    $parameters.SourceWim = $SourceWim
}
if ($PSBoundParameters.ContainsKey('BuildProfilePath')) {
    $parameters.BuildProfilePath = $BuildProfilePath
}
if ($PSBoundParameters.ContainsKey('ChecksumPath')) {
    $parameters.ChecksumPath = $ChecksumPath
}

$result = Test-RecoveryBuildArtifact @parameters
if ($AsJson) {
    $result | ConvertTo-Json -Depth 8
}
else {
    $result
}
