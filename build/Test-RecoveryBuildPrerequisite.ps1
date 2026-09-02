#Requires -Version 5.1

[CmdletBinding()]
param (
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$SourceWim,

    [Parameter(Mandatory)]
    [ValidateRange(1, [int]::MaxValue)]
    [int]$ImageIndex,

    [string]$OptionalComponentRoot,

    [string]$BuildProfilePath,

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

$buildProfile = $null
if (-not [string]::IsNullOrWhiteSpace($OptionalComponentRoot)) {
    if ([string]::IsNullOrWhiteSpace($BuildProfilePath)) {
        $BuildProfilePath = Join-Path `
            $PSScriptRoot `
            'profiles/WinPE-Recovery.amd64.psd1'
    }
    $buildProfile = Import-RecoveryWinPEBuildProfile `
        -ProfilePath $BuildProfilePath `
        -OptionalComponentRoot $OptionalComponentRoot
}
elseif (-not [string]::IsNullOrWhiteSpace($BuildProfilePath)) {
    throw 'BuildProfilePath requires OptionalComponentRoot.'
}

$result = Test-RecoveryBuildPrerequisite `
    -SourceWim $SourceWim `
    -ImageIndex $ImageIndex `
    -BuildProfile $buildProfile `
    -OptionalComponentPath $OptionalComponentPath

if ($AsJson) {
    $result | ConvertTo-Json -Depth 8
}
else {
    $result
}
