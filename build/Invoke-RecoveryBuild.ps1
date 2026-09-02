#Requires -Version 5.1

[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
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

    [ValidateNotNullOrEmpty()]
    [string]$PayloadRelativePath = 'RecoveryPlatform',

    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$OptionalComponentRoot,

    [ValidateNotNullOrEmpty()]
    [string]$BuildProfilePath = (Join-Path `
        $PSScriptRoot `
        'profiles/WinPE-Recovery.amd64.psd1'),

    [string[]]$OptionalComponentPath = @(),

    [switch]$AllowOutputReplacement,

    [switch]$ConfirmBuild
)

$ErrorActionPreference = 'Stop'
$repositoryRoot = Split-Path -Parent $PSScriptRoot
$imageManagementPath = Join-Path `
    (Join-Path `
        (Join-Path $repositoryRoot 'modules') `
        'ImageManagement') `
    'Recovery.ImageManagement.psm1'
$imageBuildPath = Join-Path $PSScriptRoot 'Recovery.ImageBuild.psm1'

Import-Module $imageManagementPath -Force -ErrorAction Stop
Import-Module $imageBuildPath -Force -ErrorAction Stop

$buildProfile = Import-RecoveryWinPEBuildProfile `
    -ProfilePath $BuildProfilePath `
    -OptionalComponentRoot $OptionalComponentRoot

$planParameters = @{
    SourceWim = $SourceWim
    ImageIndex = $ImageIndex
    PlatformRoot = $PlatformRoot
    PayloadRelativePath = $PayloadRelativePath
    OptionalComponentPath = $OptionalComponentPath
    BuildProfile = $buildProfile
}
if ($PSBoundParameters.ContainsKey('WorkRoot')) {
    $planParameters.WorkRoot = $WorkRoot
}
if ($PSBoundParameters.ContainsKey('OutputWim')) {
    $planParameters.OutputWim = $OutputWim
}

$plan = New-RecoveryImageBuildPlan @planParameters

Write-Host ''
Write-Host 'Recovery WIM build plan' -ForegroundColor Cyan
Write-Host "Plan ID:       $($plan.PlanId)"
Write-Host "Source WIM:    $($plan.SourceWim.Path)"
Write-Host "Source SHA256: $($plan.SourceWim.Sha256)"
Write-Host "Image index:   $($plan.ImageIndex)"
Write-Host "Build profile: $($plan.BuildProfile.Id)"
Write-Host "Architecture:  $($plan.BuildProfile.Architecture)"
Write-Host "ADK version:   $($plan.BuildProfile.AdkVersion)"
Write-Host "Working root:  $($plan.WorkRoot)"
Write-Host "Output WIM:    $($plan.OutputWim)"
Write-Host ''
Write-Host 'Planned mutations:' -ForegroundColor Yellow
foreach ($mutation in $plan.PlannedMutations) {
    Write-Host (
        '  {0}. {1}: {2} -> {3}' -f `
            $mutation.Sequence,
            $mutation.Action,
            $(if ($mutation.Source) { $mutation.Source } else { '[none]' }),
            $mutation.Target
    )
}
foreach ($warning in $plan.Warnings) {
    Write-Warning $warning
}
Write-Host ''

if (-not $WhatIfPreference -and -not $ConfirmBuild) {
    throw "No changes were made. Review plan '$($plan.PlanId)', then rerun with -ConfirmBuild."
}

$invokeParameters = @{
    Plan = $plan
    AllowOutputReplacement = $AllowOutputReplacement
    Confirm = $false
}
if ($WhatIfPreference) {
    $invokeParameters.WhatIf = $true
}
else {
    $invokeParameters.ConfirmedPlanId = $plan.PlanId
}

Invoke-RecoveryImageBuild @invokeParameters
