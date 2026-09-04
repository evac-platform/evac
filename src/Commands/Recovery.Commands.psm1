#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$coreModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Core/Operations/Recovery.Core.psd1'
Import-Module $coreModule -ErrorAction Stop
$validationModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Validation/Recovery.Validation.psd1'
Import-Module $validationModule -ErrorAction Stop

function Get-RecoveryCommandContextProperty {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$Context,
        [Parameter(Mandatory)][string]$Name
    )

    $property = $Context.PSObject.Properties[$Name]
    if ($null -eq $property) {
        return $null
    }
    return $property.Value
}

function Copy-RecoveryCommandData {
    [CmdletBinding()]
    param ([AllowNull()][object]$InputObject)

    if ($null -eq $InputObject) {
        return $null
    }
    return $InputObject | ConvertTo-Json -Depth 20 | ConvertFrom-Json
}

function Assert-RecoveryCommandContext {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$Context)

    $version = [string](Get-RecoveryCommandContextProperty $Context 'ContextVersion')
    $sessionId = Get-RecoveryCommandContextProperty $Context 'SessionId'
    $parsedSessionId = [Guid]::Empty
    if ($version -ne '1.0' -or
            -not [Guid]::TryParse([string]$sessionId, [ref]$parsedSessionId) -or
            $parsedSessionId -eq [Guid]::Empty) {
        throw 'A supported PlatformContext with a non-empty session identity is required.'
    }
}

function Get-RecoveryCommandCatalog {
    [CmdletBinding()]
    param()

    return @(
        [pscustomobject][ordered]@{ Name = 'platform.status'; Phase = 'Inventory'; Category = 'Platform'; Description = 'Show the retained platform session and module state.'; IsMutating = $false; Parameters = @() }
        [pscustomobject][ordered]@{ Name = 'storage.inventory'; Phase = 'Inventory'; Category = 'Storage'; Description = 'Show the cached read-only disk and partition inventory.'; IsMutating = $false; Parameters = @() }
        [pscustomobject][ordered]@{ Name = 'network.inventory'; Phase = 'Inventory'; Category = 'Network'; Description = 'Show the cached read-only network inventory.'; IsMutating = $false; Parameters = @() }
        [pscustomobject][ordered]@{ Name = 'diagnostics.inventory'; Phase = 'Inventory'; Category = 'Diagnostics'; Description = 'Show cached diagnostics when the module was enabled.'; IsMutating = $false; Parameters = @() }
        [pscustomobject][ordered]@{ Name = 'imaging.providers'; Phase = 'Inventory'; Category = 'Imaging'; Description = 'Show imaging provider identities and capabilities.'; IsMutating = $false; Parameters = @() }
        [pscustomobject][ordered]@{ Name = 'platform.preflight'; Phase = 'Validation'; Category = 'Platform'; Description = 'Validate cached runtime prerequisites without discovery or mutation.'; IsMutating = $false; Parameters = @() }
    )
}

function Invoke-RecoveryCommand {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Name,
        [Parameter(Mandatory)][object]$Context,
        [hashtable]$Parameters = @{}
    )

    Assert-RecoveryCommandContext -Context $Context
    $descriptor = @(Get-RecoveryCommandCatalog | Where-Object Name -eq $Name)
    if ($descriptor.Count -ne 1) {
        throw "Unknown recovery command: $Name"
    }
    if ($Parameters.Count -ne 0) {
        throw "Recovery command '$Name' does not accept parameters."
    }

    $operationId = [Guid]::NewGuid()
    if ($Name -eq 'platform.preflight') {
        $report = Test-RecoveryRuntimePreflight -Context $Context
        $errors = @()
        if (-not $report.Passed) {
            $errors = @($report.Checks | Where-Object {
                    -not $_.Passed -and $_.Importance -eq 'Required'
                } | ForEach-Object {
                    New-RecoveryOperationError `
                        -Code "Preflight.$($_.Name)" `
                        -Category Validation `
                        -Stage 'Preflight' `
                        -Message $_.Detail `
                        -SuggestedAction $_.SuggestedAction
                })
        }
        return New-RecoveryOperationResult `
            -OperationId $operationId `
            -OperationType $Name `
            -Status $(if ($report.Passed) { 'Succeeded' } else { 'Failed' }) `
            -Data $report `
            -Errors $errors
    }

    $data = switch ($Name) {
        'platform.status' {
            $modules = Get-RecoveryCommandContextProperty $Context 'Modules'
            $moduleState = [ordered]@{}
            if ($null -ne $modules) {
                foreach ($property in $modules.PSObject.Properties) {
                    $moduleState[$property.Name] = $null -ne $property.Value
                }
            }
            [pscustomobject][ordered]@{
                ContextVersion = $Context.ContextVersion
                SessionId = [string]$Context.SessionId
                Environment = Copy-RecoveryCommandData `
                    (Get-RecoveryCommandContextProperty $Context 'Environment')
                Modules = [pscustomobject]$moduleState
            }
        }
        'storage.inventory' {
            Copy-RecoveryCommandData `
                (Get-RecoveryCommandContextProperty $Context 'Storage')
        }
        'network.inventory' {
            Copy-RecoveryCommandData `
                (Get-RecoveryCommandContextProperty $Context 'Networking')
        }
        'diagnostics.inventory' {
            $inventory = Get-RecoveryCommandContextProperty $Context 'Diagnostics'
            [pscustomobject][ordered]@{
                Enabled = $null -ne $inventory
                Inventory = Copy-RecoveryCommandData $inventory
            }
        }
        'imaging.providers' {
            @((Get-RecoveryCommandContextProperty $Context 'Providers') |
                ForEach-Object {
                    [pscustomobject][ordered]@{
                        ProviderId = $_.ProviderId
                        Name = $_.Name
                        Version = $_.Version
                        Capabilities = Copy-RecoveryCommandData $_.Capabilities
                        Constraints = Copy-RecoveryCommandData $_.Constraints
                    }
                })
        }
    }

    return New-RecoveryOperationResult `
        -OperationId $operationId `
        -OperationType $Name `
        -Status Succeeded `
        -Data $data
}

Export-ModuleMember -Function @(
    'Get-RecoveryCommandCatalog'
    'Invoke-RecoveryCommand'
)
