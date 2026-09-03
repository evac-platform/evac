#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'


function Get-RecoveryConfirmationProperty {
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


function Get-RecoveryConfirmationPlanFingerprint {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$OperationPlan)

    $json = $OperationPlan | ConvertTo-Json -Depth 24 -Compress
    $algorithm = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes($json)
        return ([BitConverter]::ToString(
                $algorithm.ComputeHash($bytes)
            )).Replace('-', '').ToLowerInvariant()
    }
    finally {
        $algorithm.Dispose()
    }
}


function Assert-RecoveryConfirmationPlan {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$OperationPlan)

    if ($OperationPlan.SchemaId -ne 'winpe-recovery.operation-plan' -or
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
        if ([int](Get-RecoveryConfirmationProperty `
                    -InputObject $mutations[$index] `
                    -Name 'Sequence') -ne ($index + 1) -or
                [string]::IsNullOrWhiteSpace([string](
                    Get-RecoveryConfirmationProperty `
                        -InputObject $mutations[$index] `
                        -Name 'Action'
                ))) {
            throw 'Confirmation plan mutations must be named and consecutive.'
        }
    }
}


function Get-RecoveryConfirmationRequiredPhrase {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$OperationPlan)

    $phrase = [string](Get-RecoveryConfirmationProperty `
        -InputObject $OperationPlan.Parameters `
        -Name 'RequiredConfirmation')
    if ([string]::IsNullOrWhiteSpace($phrase)) {
        return "CONFIRM $($OperationPlan.OperationId)"
    }
    return $phrase
}


function New-RecoveryOperationConfirmationChallenge {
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

    Assert-RecoveryConfirmationPlan -OperationPlan $OperationPlan
    if ($ChallengeId -eq [Guid]::Empty) {
        throw 'Confirmation challenge identity must be a non-empty UUID.'
    }
    $destroysAllData = [bool](Get-RecoveryConfirmationProperty `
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
            Target = Get-RecoveryConfirmationProperty `
                -InputObject $mutation `
                -Name 'Target'
            Effect = Get-RecoveryConfirmationProperty `
                -InputObject $mutation `
                -Name 'Effect'
        }
    }

    return [pscustomobject][ordered]@{
        SchemaId = 'winpe-recovery.confirmation-challenge'
        SchemaVersion = '1.0'
        ChallengeId = $ChallengeId
        OperationId = $OperationPlan.OperationId
        OperationType = [string]$OperationPlan.OperationType
        ProviderId = [string]$OperationPlan.ProviderId
        PlanFingerprint = Get-RecoveryConfirmationPlanFingerprint `
            -OperationPlan $OperationPlan
        RiskTier = $riskTier
        RequiredPhrase = Get-RecoveryConfirmationRequiredPhrase `
            -OperationPlan $OperationPlan
        Mutations = @($summary)
        Warnings = @($OperationPlan.Warnings)
        CreatedAtUtc = [DateTime]::UtcNow
    }
}


function Test-RecoveryOperationConfirmation {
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

    Assert-RecoveryConfirmationPlan -OperationPlan $OperationPlan
    if ($Challenge.SchemaId -ne 'winpe-recovery.confirmation-challenge' -or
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

    $actualFingerprint = Get-RecoveryConfirmationPlanFingerprint `
        -OperationPlan $OperationPlan
    if (-not $actualFingerprint.Equals(
            [string]$Challenge.PlanFingerprint,
            [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Operation plan changed after the confirmation challenge was created.'
    }
    $requiredPhrase = Get-RecoveryConfirmationRequiredPhrase `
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
    'New-RecoveryOperationConfirmationChallenge'
    'Test-RecoveryOperationConfirmation'
)
