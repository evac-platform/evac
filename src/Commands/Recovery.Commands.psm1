#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$coreModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Core/Operations/Recovery.Core.psd1'
Import-Module $coreModule -ErrorAction Stop
$validationModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Validation/Recovery.Validation.psd1'
Import-Module $validationModule -ErrorAction Stop
$confirmationModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Core/Confirmation/Recovery.Confirmation.psd1'
Import-Module $confirmationModule -ErrorAction Stop
foreach ($planningModule in @(
        'Capture/Recovery.CapturePlanning.psd1'
        'Deployment/Recovery.DeploymentPlanning.psd1'
        'BootRepair/Recovery.BootRepairPlanning.psd1'
        'Layout/Recovery.LayoutPlanning.psd1'
    )) {
    Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) $planningModule) `
        -ErrorAction Stop
}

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
        [pscustomobject][ordered]@{ Name = 'platform.status'; Phase = 'Inventory'; Category = 'Platform'; Description = 'Show the retained platform session and module state.'; IsMutating = $false; Parameters = @(); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'storage.inventory'; Phase = 'Inventory'; Category = 'Storage'; Description = 'Show the cached read-only disk and partition inventory.'; IsMutating = $false; Parameters = @(); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'network.inventory'; Phase = 'Inventory'; Category = 'Network'; Description = 'Show the cached read-only network inventory.'; IsMutating = $false; Parameters = @(); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'diagnostics.inventory'; Phase = 'Inventory'; Category = 'Diagnostics'; Description = 'Show cached diagnostics when the module was enabled.'; IsMutating = $false; Parameters = @(); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'imaging.providers'; Phase = 'Inventory'; Category = 'Imaging'; Description = 'Show imaging provider identities and capabilities.'; IsMutating = $false; Parameters = @(); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'platform.preflight'; Phase = 'Validation'; Category = 'Platform'; Description = 'Validate cached runtime prerequisites without discovery or mutation.'; IsMutating = $false; Parameters = @(); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'operation.confirmation'; Phase = 'Validation'; Category = 'Safety'; Description = 'Create a content-bound confirmation challenge for an exact simulated plan.'; IsMutating = $false; Parameters = @('Plan'); RequiredParameters = @('Plan') }
        [pscustomobject][ordered]@{
            Name = 'capture.simulate'; Phase = 'Simulation'; Category = 'Capture'; IsMutating = $false
            Description = 'Validate inputs and return an immutable offline capture plan without executing it.'
            Parameters = @('CaptureType','SourceRoot','SourcePartitionStableId','SourceDiskStableId','SourceSizeBytes','RepositoryId','RepositoryPath','ProviderId','FriendlyName','Compression','RepositoryMaximumFileBytes','LayoutSnapshot','ConfirmGeneralized','ConflictingGeneralizationEvidence','OverrideConflictingGeneralizationEvidence','ImageSetId')
            RequiredParameters = @('CaptureType','SourceRoot','SourcePartitionStableId','SourceSizeBytes','RepositoryId','RepositoryPath','ProviderId','FriendlyName')
        }
        [pscustomobject][ordered]@{
            Name = 'deployment.simulate'; Phase = 'Simulation'; Category = 'Deployment'; IsMutating = $false
            Description = 'Validate inputs and return an immutable existing-layout deployment plan without executing it.'
            Parameters = @('RepositoryId','RepositoryPath','RepositoryDiskStableId','RepositoryPartitionStableId','ImageSetId','ImageIndex','TargetDiskStableId','TargetWindowsPartitionStableId','TargetWindowsRoot','TargetSystemPartitionStableId','TargetSystemRoot','TargetDiskSizeBytes','TargetWindowsPartitionSizeBytes','TargetLayoutSnapshot','ProviderId','AcknowledgeExistingWindowsReplacement')
            RequiredParameters = @('RepositoryId','RepositoryPath','RepositoryDiskStableId','RepositoryPartitionStableId','ImageSetId','ImageIndex','TargetDiskStableId','TargetWindowsPartitionStableId','TargetWindowsRoot','TargetSystemPartitionStableId','TargetSystemRoot','TargetDiskSizeBytes','TargetWindowsPartitionSizeBytes','TargetLayoutSnapshot','ProviderId')
        }
        [pscustomobject][ordered]@{
            Name = 'boot-repair.simulate'; Phase = 'Simulation'; Category = 'BootRepair'; IsMutating = $false
            Description = 'Validate a bounded diagnosis and return an immutable boot-repair plan without executing it.'
            Parameters = @('Diagnosis','ProviderId','AcknowledgeBootConfigurationReplacement')
            RequiredParameters = @('Diagnosis','ProviderId')
        }
        [pscustomobject][ordered]@{
            Name = 'layout.simulate'; Phase = 'Simulation'; Category = 'Layout'; IsMutating = $false
            Description = 'Validate an explicit target snapshot and return an immutable bare-metal layout plan without executing it.'
            Parameters = @('TargetDiskStableId','TargetDiskSnapshot','ImageSetId','DesiredLayout','ProviderId')
            RequiredParameters = @('TargetDiskStableId','TargetDiskSnapshot','ImageSetId','DesiredLayout','ProviderId')
        }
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
    $unexpected = @($Parameters.Keys | Where-Object {
            $_ -notin @($descriptor[0].Parameters)
        })
    if ($unexpected.Count -ne 0) {
        throw "Recovery command '$Name' received undeclared parameters: $($unexpected -join ', ')."
    }
    $missing = @($descriptor[0].RequiredParameters | Where-Object {
            -not $Parameters.ContainsKey($_) -or $null -eq $Parameters[$_]
        })
    if ($missing.Count -ne 0) {
        throw "Recovery command '$Name' requires parameters: $($missing -join ', ')."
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
    if ($Name -eq 'operation.confirmation') {
        try {
            $challenge = New-RecoveryOperationConfirmationChallenge `
                -OperationPlan $Parameters.Plan
            return New-RecoveryOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Succeeded `
                -Data (Copy-RecoveryCommandData $challenge)
        }
        catch {
            $errorRecord = New-RecoveryOperationError `
                -Code 'Confirmation.PlanRejected' `
                -Category Validation `
                -Stage $Name `
                -Message 'The plan could not be prepared for confirmation.' `
                -TechnicalDetails $_.Exception.Message `
                -SuggestedAction 'Simulate the workflow again and submit the exact returned plan.'
            return New-RecoveryOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Failed `
                -Errors @($errorRecord)
        }
    }
    if ($descriptor[0].Phase -eq 'Simulation') {
        try {
            $planningParameters = @{} + $Parameters
            $planningParameters.OperationId = $operationId
            $plan = switch ($Name) {
                'capture.simulate' {
                    New-RecoveryOfflineCapturePlan @planningParameters
                }
                'deployment.simulate' {
                    New-RecoveryOfflineDeploymentPlan @planningParameters
                }
                'boot-repair.simulate' {
                    New-RecoveryBootRepairPlan @planningParameters
                }
                'layout.simulate' {
                    New-RecoveryBareMetalLayoutPlan @planningParameters
                }
            }
            return New-RecoveryOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Succeeded `
                -Data (Copy-RecoveryCommandData $plan)
        }
        catch {
            $errorRecord = New-RecoveryOperationError `
                -Code 'Simulation.InputRejected' `
                -Category Validation `
                -Stage $Name `
                -Message 'The simulation request was rejected.' `
                -TechnicalDetails $_.Exception.Message `
                -SuggestedAction 'Correct the explicit inputs and run the simulation again.'
            return New-RecoveryOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Failed `
                -Errors @($errorRecord)
        }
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
