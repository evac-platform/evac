#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$srcRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Import-Module (Join-Path $srcRoot 'Core/Operations/Prime.Core.psd1') `
    -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Imaging/Providers/Dism/Prime.Imaging.Dism.psd1') `
    -ErrorAction Stop

function Get-PrimeImagingProviders {
    [CmdletBinding()]
    param()

    return @(New-PrimeDismImagingProvider)
}

function Test-PrimeProviderCapability {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$Provider,

        [Parameter(Mandatory)]
        [string]$Capability,

        [bool]$IsMutating = $false
    )

    $available = $Provider.Constraints.PSObject.Properties['Available']
    if ($null -ne $available -and -not [bool]$available.Value) {
        return $false
    }
    $matching = @($Provider.Capabilities | Where-Object {
            $_.Name -eq $Capability -and $_.IsMutating -eq $IsMutating
        })
    return $matching.Count -gt 0 -and $Provider.Handlers.ContainsKey($Capability)
}

function Select-PrimeImagingProvider {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Capability,

        [object[]]$Providers = @(Get-PrimeImagingProviders),

        [string]$PreferredProviderId,

        [bool]$IsMutating = $false
    )

    $compatible = @($Providers | Where-Object {
            Test-PrimeProviderCapability `
                -Provider $_ `
                -Capability $Capability `
                -IsMutating $IsMutating
        })
    if (-not [string]::IsNullOrWhiteSpace($PreferredProviderId)) {
        $selected = @($compatible | Where-Object {
                $_.ProviderId -eq $PreferredProviderId
            })
        if ($selected.Count -eq 0) {
            throw "Provider '$PreferredProviderId' cannot perform '$Capability'."
        }
        return $selected[0]
    }
    if ($compatible.Count -eq 0) {
        throw "No available imaging provider can perform '$Capability'."
    }
    return $compatible[0]
}

function Invoke-PrimeImagingOperation {
    [CmdletBinding()]
    param (
        [Guid]$OperationId = [Guid]::NewGuid(),

        [Parameter(Mandatory)]
        [string]$OperationType,

        [Parameter(Mandatory)]
        [hashtable]$Parameters,

        [object[]]$Providers = @(Get-PrimeImagingProviders),

        [string]$ProviderId,

        [bool]$IsMutating = $false
    )

    if ($IsMutating -and [string]::IsNullOrWhiteSpace($ProviderId)) {
        throw 'Mutating imaging operations require a provider fixed by the plan.'
    }

    $candidates = @($Providers)
    if (-not [string]::IsNullOrWhiteSpace($ProviderId)) {
        $candidates = @($candidates | Where-Object {
                $_.ProviderId -eq $ProviderId
            })
    }

    $errors = New-Object System.Collections.Generic.List[object]
    foreach ($provider in $candidates) {
        if (-not (Test-PrimeProviderCapability `
                    -Provider $provider `
                    -Capability $OperationType `
                    -IsMutating $IsMutating)) {
            continue
        }
        try {
            $data = & $provider.Handlers[$OperationType] @Parameters
            return New-PrimeOperationResult `
                -OperationId $OperationId `
                -OperationType $OperationType `
                -Status Succeeded `
                -ProviderId $provider.ProviderId `
                -Data $data
        }
        catch {
            $commandName = $null
            if ($null -ne $_.InvocationInfo -and
                    $null -ne $_.InvocationInfo.MyCommand) {
                $nameProperty = $_.InvocationInfo.MyCommand.PSObject.Properties['Name']
                if ($null -ne $nameProperty) {
                    $commandName = [string]$nameProperty.Value
                }
            }
            $errors.Add((New-PrimeOperationError `
                        -Code 'Imaging.ProviderFailure' `
                        -Category Provider `
                        -Stage $OperationType `
                        -Message "Imaging provider '$($provider.ProviderId)' failed." `
                        -TechnicalDetails ("{0}: {1}; Command: {2}; ErrorId: {3}; Stack: {4}" -f `
                            $_.Exception.GetType().FullName, $_.Exception.Message,
                            $commandName, $_.FullyQualifiedErrorId,
                            $_.ScriptStackTrace) `
                        -ProviderId $provider.ProviderId))
            if ($IsMutating -or -not [string]::IsNullOrWhiteSpace($ProviderId)) {
                break
            }
        }
    }

    if ($errors.Count -eq 0) {
        $errors.Add((New-PrimeOperationError `
                    -Code 'Imaging.NoCompatibleProvider' `
                    -Category Imaging `
                    -Stage $OperationType `
                    -Message "No available imaging provider can perform '$OperationType'."))
    }
    return New-PrimeOperationResult `
        -OperationId $OperationId `
        -OperationType $OperationType `
        -Status Failed `
        -Errors $errors.ToArray()
}

Export-ModuleMember -Function @(
    'Get-PrimeImagingProviders'
    'Invoke-PrimeImagingOperation'
    'Select-PrimeImagingProvider'
    'Test-PrimeProviderCapability'
)
