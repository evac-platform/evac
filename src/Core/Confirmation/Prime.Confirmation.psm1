#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) `
        'Time/Prime.Time.psd1') -ErrorAction Stop

$coreModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Operations/Prime.Core.psd1'
Import-Module $coreModule -ErrorAction Stop

function Get-PrimeConfirmationProperty {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$InputObject,
        [Parameter(Mandatory)][string]$Name
    )

    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) {
        return $null
    }
    return $property.Value
}


function Assert-PrimeConfirmationPlan {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$OperationPlan)

    if ($OperationPlan.SchemaId -notin @('evac.operation-plan','winpe-recovery.operation-plan') -or
            $OperationPlan.SchemaVersion -ne '1.0' -or
            -not $OperationPlan.IsMutating -or
            [string]::IsNullOrWhiteSpace([string]$OperationPlan.ProviderId)) {
        throw 'Confirmation requires a supported provider-bound mutating plan.'
    }
    $operationId = [Guid]::Empty
    if (-not [Guid]::TryParse(
            [string]$OperationPlan.OperationId,
            [ref]$operationId) -or $operationId -eq [Guid]::Empty) {
        throw 'Confirmation plan identity must be a non-empty UUID.'
    }
    $mutations = @($OperationPlan.PlannedMutations)
    if ($mutations.Count -eq 0) {
        throw 'Confirmation plan must declare at least one mutation.'
    }
    for ($index = 0; $index -lt $mutations.Count; $index++) {
        if ([int](Get-PrimeConfirmationProperty `
                    -InputObject $mutations[$index] `
                    -Name 'Sequence') -ne ($index + 1) -or
                [string]::IsNullOrWhiteSpace([string](
                    Get-PrimeConfirmationProperty `
                        -InputObject $mutations[$index] `
                        -Name 'Action'
                ))) {
            throw 'Confirmation plan mutations must be named and consecutive.'
        }
    }
}


function Get-PrimeConfirmationRequiredPhrase {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$OperationPlan)

    $phrase = [string](Get-PrimeConfirmationProperty `
        -InputObject $OperationPlan.Parameters `
        -Name 'RequiredConfirmation')
    if ([string]::IsNullOrWhiteSpace($phrase)) {
        return "CONFIRM $($OperationPlan.OperationId)"
    }
    return $phrase
}


function New-PrimeOperationConfirmationChallenge {
    <#
    .SYNOPSIS
    Creates a content-bound challenge for one displayed mutating plan.

    .DESCRIPTION
    Returns a structured mutation summary, exact required phrase, and SHA-256
    fingerprint of the entire plan. It performs no confirmation or mutation.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$OperationPlan,
        [Guid]$ChallengeId = [Guid]::NewGuid()
    )

    Assert-PrimeConfirmationPlan -OperationPlan $OperationPlan
    if ($ChallengeId -eq [Guid]::Empty) {
        throw 'Confirmation challenge identity must be a non-empty UUID.'
    }
    $destroysAllData = [bool](Get-PrimeConfirmationProperty `
        -InputObject $OperationPlan.Parameters `
        -Name 'DestroysAllExistingData')
    $riskTier = if ($destroysAllData) {
        'DiskDestructive'
    }
    else {
        'HighImpact'
    }
    $summary = foreach ($mutation in @($OperationPlan.PlannedMutations)) {
        [pscustomobject][ordered]@{
            Sequence = [int]$mutation.Sequence
            Action = [string]$mutation.Action
            Target = Get-PrimeConfirmationProperty `
                -InputObject $mutation `
                -Name 'Target'
            Effect = Get-PrimeConfirmationProperty `
                -InputObject $mutation `
                -Name 'Effect'
        }
    }

    return [pscustomobject][ordered]@{
        SchemaId = 'evac.confirmation-challenge'
        SchemaVersion = '1.0'
        ChallengeId = $ChallengeId
        OperationId = $OperationPlan.OperationId
        OperationType = [string]$OperationPlan.OperationType
        ProviderId = [string]$OperationPlan.ProviderId
        PlanFingerprint = Get-PrimeOperationPlanFingerprint `
            -OperationPlan $OperationPlan
        RiskTier = $riskTier
        RequiredPhrase = Get-PrimeConfirmationRequiredPhrase `
            -OperationPlan $OperationPlan
        Mutations = @($summary)
        Warnings = @($OperationPlan.Warnings)
        CreatedAtUtc = Get-PrimeUtcNow
    }
}


function Test-PrimeOperationConfirmation {
    <#
    .SYNOPSIS
    Verifies exact operator confirmation against an unchanged plan.

    .DESCRIPTION
    Throws on every mismatch and returns true only when challenge identity,
    plan identity, complete plan fingerprint, and case-sensitive phrase agree.
    This function never invokes the operation.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$OperationPlan,
        [Parameter(Mandatory)][object]$Challenge,
        [Parameter(Mandatory)][Guid]$ConfirmedPlanId,
        [Parameter(Mandatory)][AllowEmptyString()][string]$ConfirmationText
    )

    Assert-PrimeConfirmationPlan -OperationPlan $OperationPlan
    if ($Challenge.SchemaId -notin @('evac.confirmation-challenge','winpe-recovery.confirmation-challenge') -or
            $Challenge.SchemaVersion -ne '1.0') {
        throw 'Confirmation challenge contract is invalid or unsupported.'
    }
    $challengeId = [Guid]::Empty
    if (-not [Guid]::TryParse(
            [string]$Challenge.ChallengeId,
            [ref]$challengeId) -or $challengeId -eq [Guid]::Empty) {
        throw 'Confirmation challenge identity must be a non-empty UUID.'
    }
    if ($ConfirmedPlanId -eq [Guid]::Empty -or
            $ConfirmedPlanId -ne [Guid]$OperationPlan.OperationId -or
            [Guid]$Challenge.OperationId -ne [Guid]$OperationPlan.OperationId) {
        throw 'Confirmed plan identity does not match the displayed plan.'
    }

    $actualFingerprint = Get-PrimeOperationPlanFingerprint `
        -OperationPlan $OperationPlan
    if (-not $actualFingerprint.Equals(
            [string]$Challenge.PlanFingerprint,
            [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Operation plan changed after the confirmation challenge was created.'
    }
    $requiredPhrase = Get-PrimeConfirmationRequiredPhrase `
        -OperationPlan $OperationPlan
    if (-not ([string]$Challenge.RequiredPhrase).Equals(
            $requiredPhrase,
            [StringComparison]::Ordinal) -or
            -not $ConfirmationText.Equals(
                $requiredPhrase,
                [StringComparison]::Ordinal)) {
        throw 'Confirmation phrase does not exactly match the displayed challenge.'
    }
    return $true
}


Export-ModuleMember -Function @(
    'New-PrimeOperationConfirmationChallenge'
    'Test-PrimeOperationConfirmation'
)
