#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) `
        'Core/Time/Recovery.Time.psd1') -ErrorAction Stop

function Get-RecoveryValidationProperty {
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

function New-RecoveryValidationCheck {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][bool]$Passed,
        [Parameter(Mandatory)][ValidateSet('Required', 'Advisory')]
        [string]$Importance,
        [Parameter(Mandatory)][string]$Detail,
        [string]$SuggestedAction
    )

    return [pscustomobject][ordered]@{
        Name = $Name
        Passed = $Passed
        Importance = $Importance
        Detail = $Detail
        SuggestedAction = $SuggestedAction
    }
}

function Test-RecoveryRuntimePreflight {
    <#
    .SYNOPSIS
    Validates cached platform state for use by recovery command clients.

    .DESCRIPTION
    Evaluates only the supplied PlatformContext. It performs no host discovery,
    network access, planning, or mutation.
    #>
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$Context)

    $checks = New-Object System.Collections.Generic.List[object]
    $environment = Get-RecoveryValidationProperty $Context 'Environment'
    $storage = Get-RecoveryValidationProperty $Context 'Storage'
    $providers = @(Get-RecoveryValidationProperty $Context 'Providers')

    $isWinPE = $false
    if ($null -ne $environment) {
        $isWinPE = [bool](Get-RecoveryValidationProperty $environment 'IsWinPE')
    }
    $checks.Add((New-RecoveryValidationCheck `
                -Name 'WinPEEnvironment' `
                -Passed $isWinPE `
                -Importance Required `
                -Detail $(if ($isWinPE) {
                        'The cached environment identifies Windows PE.'
                    } else {
                        'The cached environment does not identify Windows PE.'
                    }) `
                -SuggestedAction 'Boot the qualified recovery WIM before executing recovery workflows.'))

    $powerShellText = if ($null -eq $environment) { $null } else {
        Get-RecoveryValidationProperty $environment 'PowerShellVersion'
    }
    [Version]$powerShellVersion = [Version]'0.0'
    $powerShellValid = [Version]::TryParse(
        [string]$powerShellText,
        [ref]$powerShellVersion) -and $powerShellVersion -ge [Version]'5.1'
    $checks.Add((New-RecoveryValidationCheck `
                -Name 'PowerShellBaseline' `
                -Passed $powerShellValid `
                -Importance Required `
                -Detail $(if ($powerShellValid) {
                        "PowerShell $powerShellVersion satisfies the 5.1 baseline."
                    } else {
                        "PowerShell '$powerShellText' does not satisfy the 5.1 baseline."
                    }) `
                -SuggestedAction 'Use a recovery image containing the pinned PowerShell baseline.'))

    $storageAvailable = $null -ne $storage
    $checks.Add((New-RecoveryValidationCheck `
                -Name 'StorageInventory' `
                -Passed $storageAvailable `
                -Importance Required `
                -Detail $(if ($storageAvailable) {
                        'Cached storage inventory is available.'
                    } else {
                        'Cached storage inventory is unavailable.'
                    }) `
                -SuggestedAction 'Enable and initialize the Storage service.'))

    $availableProviders = @($providers | Where-Object {
            $constraints = Get-RecoveryValidationProperty $_ 'Constraints'
            $available = if ($null -eq $constraints) { $null } else {
                Get-RecoveryValidationProperty $constraints 'Available'
            }
            $available -ne $false
        })
    $providerAvailable = $availableProviders.Count -gt 0
    $checks.Add((New-RecoveryValidationCheck `
                -Name 'ImagingProvider' `
                -Passed $providerAvailable `
                -Importance Required `
                -Detail $(if ($providerAvailable) {
                        "$($availableProviders.Count) cached imaging provider(s) are available."
                    } else {
                        'No cached imaging provider is available.'
                    }) `
                -SuggestedAction 'Use a recovery image with a supported imaging provider.'))

    $failedRequired = @($checks | Where-Object {
            -not $_.Passed -and $_.Importance -eq 'Required'
        })
    return [pscustomobject][ordered]@{
        SchemaId = 'winpe-recovery.preflight-report'
        SchemaVersion = '1.0'
        Profile = 'Runtime'
        EvaluatedAtUtc = Get-RecoveryUtcNow
        Passed = $failedRequired.Count -eq 0
        Checks = $checks.ToArray()
    }
}

Export-ModuleMember -Function 'Test-RecoveryRuntimePreflight'
