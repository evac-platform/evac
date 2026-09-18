#Requires -Version 5.1

[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param (
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$SourceWim,

    [Parameter(Mandatory)]
    [ValidateRange(1, [int]::MaxValue)]
    [int]$ImageIndex,

    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$IntegrationRoot,

    [string]$AdkRoot,

    [string]$OptionalComponentRoot,

    [string]$BuildProfilePath,

    [string[]]$OptionalComponentPath = @(),

    [switch]$AllowOutputReplacement,

    [switch]$PrerequisiteOnly,

    [switch]$ConfirmIntegrationRun
)

$ErrorActionPreference = 'Stop'
$markerName = '.winpe-recovery-integration'
$markerContent = 'WINPE_RECOVERY_DISPOSABLE_BUILD_ROOT'
$repositoryRoot = [System.IO.Path]::GetFullPath(
    (Join-Path $PSScriptRoot '../..')
)
if ([string]::IsNullOrWhiteSpace($BuildProfilePath)) {
    $BuildProfilePath = Join-Path `
        $repositoryRoot `
        'build/profiles/WinPE-Recovery.amd64.psd1'
}

function Resolve-IntegrationPath {
    param ([Parameter(Mandatory)][string]$Path)

    $expandedPath = [Environment]::ExpandEnvironmentVariables($Path)
    if (-not [System.IO.Path]::IsPathRooted($expandedPath)) {
        $expandedPath = Join-Path (Get-Location).ProviderPath $expandedPath
    }
    return [System.IO.Path]::GetFullPath($expandedPath)
}

function Test-IntegrationPathWithin {
    param (
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Directory
    )

    $resolvedPath = Resolve-IntegrationPath -Path $Path
    $resolvedDirectory = (Resolve-IntegrationPath -Path $Directory).TrimEnd(
        [System.IO.Path]::DirectorySeparatorChar,
        [System.IO.Path]::AltDirectorySeparatorChar
    )
    return $resolvedPath.StartsWith(
        $resolvedDirectory + [System.IO.Path]::DirectorySeparatorChar,
        [StringComparison]::OrdinalIgnoreCase
    )
}

$resolvedRoot = Resolve-IntegrationPath -Path $IntegrationRoot
$resolvedSource = Resolve-IntegrationPath -Path $SourceWim
if (-not [System.IO.Directory]::Exists($resolvedRoot)) {
    throw "Disposable integration root was not found: $resolvedRoot"
}
if ($resolvedRoot -eq [System.IO.Path]::GetPathRoot($resolvedRoot)) {
    throw "IntegrationRoot must not be a filesystem root: $resolvedRoot"
}
if ($resolvedRoot.Equals($repositoryRoot, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'IntegrationRoot must not be the repository root.'
}
if (Test-IntegrationPathWithin -Path $resolvedSource -Directory $resolvedRoot) {
    throw 'The user-supplied source WIM must remain outside the disposable integration root.'
}

$markerPath = Join-Path $resolvedRoot $markerName
if (-not [System.IO.File]::Exists($markerPath)) {
    throw "Integration root is not marked. Create '$markerPath' with the documented marker content."
}
$actualMarker = [System.IO.File]::ReadAllText($markerPath).Trim()
if ($actualMarker -ne $markerContent) {
    throw "Integration marker content is invalid: $markerPath"
}

$imageManagementPath = Join-Path `
    (Join-Path (Join-Path $repositoryRoot 'src') 'ImageManagement') `
    'Recovery.ImageManagement.psd1'
$buildPlanningPath = Join-Path $repositoryRoot 'build/Recovery.BuildPlanning.psd1'
$validationPath = Join-Path $repositoryRoot 'build/Recovery.BuildValidation.psm1'
$buildScript = Join-Path $repositoryRoot 'build/Invoke-RecoveryBuild.ps1'

Import-Module $imageManagementPath -Force -ErrorAction Stop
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
$buildProfile = Import-RecoveryWinPEBuildProfile `
    -ProfilePath $BuildProfilePath `
    -OptionalComponentRoot $OptionalComponentRoot

$preflight = Test-RecoveryBuildPrerequisite `
    -SourceWim $resolvedSource `
    -ImageIndex $ImageIndex `
    -BuildProfile $buildProfile `
    -AdkEnvironment $adkEnvironment `
    -OptionalComponentPath $OptionalComponentPath
Write-Verbose ($preflight | ConvertTo-Json -Depth 12)
if ($PrerequisiteOnly) {
    return $preflight
}
if (-not $preflight.Ready) {
    $failures = @(
        $preflight.Checks |
            Where-Object { $_.Required -and -not $_.Passed } |
            ForEach-Object { "[$($_.Name)] $($_.Detail)" }
    ) -join [Environment]::NewLine
    throw "Integration prerequisites failed:$([Environment]::NewLine)$failures"
}

$sourceHashBefore = $preflight.SourceMetadata.Sha256
$workRoot = Join-Path $resolvedRoot 'work'
$outputWim = Join-Path (Join-Path $resolvedRoot 'dist') 'WinPE-Recovery.wim'

Write-Host ''
Write-Host 'Marked Windows integration build' -ForegroundColor Cyan
Write-Host "Immutable user source: $resolvedSource"
Write-Host "Source SHA-256:       $sourceHashBefore"
Write-Host "Disposable work root: $workRoot"
Write-Host "Generated output:     $outputWim"
Write-Host ''

if (-not $WhatIfPreference -and -not $ConfirmIntegrationRun) {
    throw 'No changes were made. Rerun with -ConfirmIntegrationRun after reviewing the paths.'
}

$buildParameters = @{
    SourceWim = $resolvedSource
    ImageIndex = $ImageIndex
    PlatformRoot = $repositoryRoot
    WorkRoot = $workRoot
    OutputWim = $outputWim
    OptionalComponentRoot = $OptionalComponentRoot
    BuildProfilePath = $BuildProfilePath
    OptionalComponentPath = $OptionalComponentPath
    AllowOutputReplacement = $AllowOutputReplacement
    Confirm = $false
}
if ($PSBoundParameters.ContainsKey('AdkRoot')) {
    $buildParameters.AdkRoot = $AdkRoot
}
if ($WhatIfPreference) {
    $buildParameters.WhatIf = $true
}
else {
    $buildParameters.ConfirmBuild = $true
}

$buildResult = & $buildScript @buildParameters
if ($WhatIfPreference) {
    return $buildResult
}

$sourceMetadataAfter = Get-RecoveryWimMetadata -ImagePath $resolvedSource
if ($sourceMetadataAfter.Sha256 -ne $sourceHashBefore) {
    throw 'The user-supplied source WIM changed during integration execution.'
}

$verification = Test-RecoveryBuildArtifact `
    -OutputWim $outputWim `
    -SourceWim $resolvedSource `
    -BuildProfilePath $BuildProfilePath
if (-not $verification.IsValid) {
    throw 'Generated WIM failed post-build provenance verification.'
}

return [pscustomobject]@{
    Status = 'Completed'
    SourceWim = $resolvedSource
    SourceSha256 = $sourceHashBefore
    SourceUnchanged = $true
    IntegrationRoot = $resolvedRoot
    Build = $buildResult
    Verification = $verification
}
