#Requires -Version 5.1

[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param (
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$SourceWim,

    [Parameter(Mandatory)]
    [ValidateRange(1, [int]::MaxValue)]
    [int]$ImageIndex,

    [string]$PlatformRoot,

    [string]$WorkRoot,

    [string]$OutputWim,

    [switch]$IncludeIso,

    [string]$OutputIso,

    [string]$ChromiumRoot,

    [string]$WlanRoot,

    [string]$AdkRoot,

    [ValidateNotNullOrEmpty()]
    [string]$PayloadRelativePath = 'RecoveryPlatform',

    [string]$OptionalComponentRoot,

    [string]$BuildProfilePath,

    [string[]]$OptionalComponentPath = @(),

    [switch]$AllowOutputReplacement,

    [switch]$ConfirmBuild
)

$ErrorActionPreference = 'Stop'
$repositoryRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($PlatformRoot)) {
    $PlatformRoot = $repositoryRoot
}
if ([string]::IsNullOrWhiteSpace($BuildProfilePath)) {
    $BuildProfilePath = Join-Path $PSScriptRoot `
        'profiles/WinPE-Recovery.amd64.psd1'
}
$buildPlanningPath = Join-Path $PSScriptRoot 'Recovery.BuildPlanning.psd1'
$imageBuildPath = Join-Path $PSScriptRoot 'Recovery.ImageBuild.psm1'
$validationPath = Join-Path $PSScriptRoot 'Recovery.BuildValidation.psm1'

Import-Module $buildPlanningPath -Force -ErrorAction Stop
Import-Module $imageBuildPath -Force -ErrorAction Stop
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

if (-not $WhatIfPreference) {
    $preflight = Test-RecoveryBuildPrerequisite `
        -SourceWim $SourceWim `
        -ImageIndex $ImageIndex `
        -BuildProfile $buildProfile `
        -AdkEnvironment $adkEnvironment `
        -OptionalComponentPath $OptionalComponentPath
    if (-not $preflight.Ready) {
        $failures = @($preflight.Checks | Where-Object {
                $_.Required -and -not $_.Passed
            } | ForEach-Object {
                '[{0}] {1}' -f $_.Name, $_.Detail
            }) -join [Environment]::NewLine
        throw "Build prerequisites failed before staging:$([Environment]::NewLine)$failures"
    }
}

$planParameters = @{
    SourceWim = $SourceWim
    ImageIndex = $ImageIndex
    PlatformRoot = $PlatformRoot
    PayloadRelativePath = $PayloadRelativePath
    OptionalComponentPath = $OptionalComponentPath
    BuildProfile = $buildProfile
    IncludeIso = $IncludeIso
}
if ($PSBoundParameters.ContainsKey('WorkRoot')) {
    $planParameters.WorkRoot = $WorkRoot
}
if ($PSBoundParameters.ContainsKey('OutputWim')) {
    $planParameters.OutputWim = $OutputWim
}
if ($PSBoundParameters.ContainsKey('OutputIso')) {
    $planParameters.OutputIso = $OutputIso
}
if ($PSBoundParameters.ContainsKey('ChromiumRoot')) { $planParameters.ChromiumRoot = $ChromiumRoot }
if ($PSBoundParameters.ContainsKey('WlanRoot')) { $planParameters.WlanRoot = $WlanRoot }

$plan = New-RecoveryImageBuildPlan @planParameters
$payloadBytes = [UInt64]0
foreach ($payloadFile in @($plan.PayloadFiles)) {
    $payloadBytes += [UInt64]$payloadFile.SizeBytes
}
foreach ($component in @($plan.OptionalComponents)) {
    $payloadBytes += [UInt64]$component.SizeBytes
}
$freeSpace = Test-RecoveryBuildFreeSpace `
    -WorkRoot $plan.WorkRoot `
    -SourceWimBytes $plan.SourceWim.SizeBytes `
    -PayloadBytes $payloadBytes
if (-not $freeSpace.Passed) {
    throw "Insufficient build workspace space. Required $($freeSpace.RequiredBytes) bytes; available $($freeSpace.AvailableBytes) bytes."
}
$mountState = Test-RecoveryBuildMountState -MountPath $plan.MountPath
if (-not $mountState.Passed) {
    throw "The planned mount path is already registered as mounted. $($mountState.Guidance)"
}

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
if ($plan.OutputIso) {
    Write-Host "Output ISO:    $($plan.OutputIso)"
}
Write-Host "Free space:    $($freeSpace.AvailableBytes) bytes available"
if (-not $mountState.InspectionAvailable) {
    Write-Warning 'Mounted-image state cannot be inspected on this host; execution will require Windows DISM.'
}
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
    AdkEnvironment = $adkEnvironment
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
