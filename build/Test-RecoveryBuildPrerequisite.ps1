#Requires -Version 5.1

[CmdletBinding()]
param (
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$SourceWim,

    [Parameter(Mandatory)]
    [ValidateRange(1, [int]::MaxValue)]
    [int]$ImageIndex,

    [string[]]$OptionalComponentPath = @(),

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

$result = Test-RecoveryBuildPrerequisite `
    -SourceWim $SourceWim `
    -ImageIndex $ImageIndex `
    -OptionalComponentPath $OptionalComponentPath

if ($AsJson) {
    $result | ConvertTo-Json -Depth 8
}
else {
    $result
}
