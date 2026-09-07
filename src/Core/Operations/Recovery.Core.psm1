#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) `
        'Time/Recovery.Time.psd1') -ErrorAction Stop

function New-RecoveryOperationId {
    [CmdletBinding()]
    param()

    return [Guid]::NewGuid()
}

function Get-RecoveryOperationPlanFingerprint {
    <#
    .SYNOPSIS
    Returns the canonical SHA-256 custody fingerprint for an operation plan.
    #>
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$OperationPlan)

    $schemaId = $OperationPlan.PSObject.Properties['SchemaId']
    $schemaVersion = $OperationPlan.PSObject.Properties['SchemaVersion']
    if ($null -eq $schemaId -or $null -eq $schemaVersion -or
            $schemaId.Value -ne 'winpe-recovery.operation-plan' -or
            $schemaVersion.Value -ne '1.0') {
        throw 'Plan fingerprinting requires a supported operation plan.'
    }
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

function New-RecoveryOperationPlan {
    [CmdletBinding()]
    param (
        [Guid]$OperationId = [Guid]::NewGuid(),

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$OperationType,

        [Parameter(Mandatory)]
        [bool]$IsMutating,

        [string]$ProviderId,

        [hashtable]$Parameters = @{},

        [object[]]$PlannedMutations = @(),

        [string[]]$Warnings = @()
    )

    if ($IsMutating -and [string]::IsNullOrWhiteSpace($ProviderId)) {
        throw 'Mutating operation plans must bind a capability provider.'
    }
    if ($OperationId -eq [Guid]::Empty) {
        throw 'Operation plan identity must be a non-empty UUID.'
    }
    if (-not [string]::IsNullOrWhiteSpace($ProviderId) -and
            $ProviderId -notmatch '^[a-z0-9][a-z0-9.-]+$') {
        throw 'Operation plan provider identity is invalid.'
    }

    $mutations = @($PlannedMutations)
    if ($IsMutating -and $mutations.Count -eq 0) {
        throw 'Mutating operation plans must declare at least one mutation.'
    }
    if (-not $IsMutating -and $mutations.Count -ne 0) {
        throw 'Read-only operation plans cannot declare mutations.'
    }
    for ($index = 0; $index -lt $mutations.Count; $index++) {
        $sequenceProperty = $mutations[$index].PSObject.Properties['Sequence']
        $actionProperty = $mutations[$index].PSObject.Properties['Action']
        $sequence = 0
        if ($null -eq $sequenceProperty -or
                -not [int]::TryParse(
                    [string]$sequenceProperty.Value,
                    [ref]$sequence) -or
                $sequence -ne ($index + 1)) {
            throw 'Planned mutation sequences must be consecutive from one.'
        }
        if ($null -eq $actionProperty -or
                [string]$actionProperty.Value -notmatch
                    '^[A-Za-z][A-Za-z0-9._-]*$') {
            throw 'Every planned mutation must have a bounded action name.'
        }
    }

    return [pscustomobject][ordered]@{
        SchemaId = 'winpe-recovery.operation-plan'
        SchemaVersion = '1.0'
        OperationId = $OperationId
        OperationType = $OperationType
        CreatedAtUtc = Get-RecoveryUtcNow
        IsMutating = $IsMutating
        ProviderId = if ([string]::IsNullOrWhiteSpace($ProviderId)) {
            $null
        }
        else {
            $ProviderId
        }
        Parameters = [pscustomobject]$Parameters
        PlannedMutations = $mutations
        Warnings = @($Warnings)
    }
}

function New-RecoveryOperationError {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Code,

        [Parameter(Mandatory)]
        [ValidateSet('Validation', 'Safety', 'Storage', 'Imaging', 'Provider',
            'Network', 'Authentication', 'Integrity', 'Configuration',
            'Cancelled', 'Internal')]
        [string]$Category,

        [ValidateSet('Information', 'Warning', 'Error', 'Critical')]
        [string]$Severity = 'Error',

        [string]$Stage,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Message,

        [string]$TechnicalDetails,

        [string]$ProviderId,

        [string]$ProviderErrorCode,

        [bool]$IsRetryable = $false,

        [string]$SuggestedAction
    )

    if (-not [string]::IsNullOrWhiteSpace($ProviderId) -and
            $ProviderId -notmatch '^[a-z0-9][a-z0-9.-]+$') {
        throw 'Operation error provider identity is invalid.'
    }

    return [pscustomobject][ordered]@{
        SchemaId = 'winpe-recovery.operation-error'
        SchemaVersion = '1.0'
        Code = $Code
        Category = $Category
        Severity = $Severity
        Stage = $Stage
        Message = $Message
        TechnicalDetails = $TechnicalDetails
        ProviderId = if ([string]::IsNullOrWhiteSpace($ProviderId)) {
            $null
        }
        else {
            $ProviderId
        }
        ProviderErrorCode = $ProviderErrorCode
        IsRetryable = $IsRetryable
        SuggestedAction = $SuggestedAction
        TimestampUtc = Get-RecoveryUtcNow
    }
}

function New-RecoveryOperationResult {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [Guid]$OperationId,

        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$OperationType,

        [Parameter(Mandatory)]
        [ValidateSet('Succeeded', 'SucceededWithWarnings', 'Failed', 'Cancelled')]
        [string]$Status,

        [string]$ProviderId,

        [object]$Data,

        [object[]]$Errors = @(),

        [string[]]$Warnings = @()
    )

    if ($OperationId -eq [Guid]::Empty) {
        throw 'Operation result identity must be a non-empty UUID.'
    }
    if (-not [string]::IsNullOrWhiteSpace($ProviderId) -and
            $ProviderId -notmatch '^[a-z0-9][a-z0-9.-]+$') {
        throw 'Operation result provider identity is invalid.'
    }

    return [pscustomobject][ordered]@{
        SchemaId = 'winpe-recovery.operation-result'
        SchemaVersion = '1.0'
        OperationId = $OperationId
        OperationType = $OperationType
        Status = $Status
        ProviderId = if ([string]::IsNullOrWhiteSpace($ProviderId)) {
            $null
        }
        else {
            $ProviderId
        }
        Data = $Data
        Errors = @($Errors)
        Warnings = @($Warnings)
        CompletedAtUtc = Get-RecoveryUtcNow
    }
}

function New-RecoveryOperationProgress {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [Guid]$OperationId,

        [Parameter(Mandatory)]
        [string]$OperationType,

        [Parameter(Mandatory)]
        [string]$Stage,

        [Nullable[double]]$StageProgress,

        [Nullable[double]]$OverallProgress,

        [ValidateSet('Running', 'CancellationRequested', 'Cancelling',
            'Cancelled', 'Completed', 'Failed')]
        [string]$Status = 'Running',

        [string]$Message,

        [Nullable[UInt64]]$BytesProcessed,

        [Nullable[UInt64]]$BytesTotal,

        [string]$CurrentItem
    )

    if ($OperationId -eq [Guid]::Empty) {
        throw 'Operation progress identity must be a non-empty UUID.'
    }

    foreach ($value in @($StageProgress, $OverallProgress)) {
        if ($null -ne $value -and ($value -lt 0 -or $value -gt 100)) {
            throw 'Progress percentages must be between 0 and 100 or null.'
        }
    }

    return [pscustomobject][ordered]@{
        SchemaId = 'winpe-recovery.operation-progress'
        SchemaVersion = '1.0'
        OperationId = $OperationId
        OperationType = $OperationType
        Stage = $Stage
        StageProgress = $StageProgress
        OverallProgress = $OverallProgress
        Status = $Status
        Message = $Message
        BytesProcessed = $BytesProcessed
        BytesTotal = $BytesTotal
        CurrentItem = $CurrentItem
        TimestampUtc = Get-RecoveryUtcNow
    }
}

function New-RecoveryCapability {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$Name,

        [bool]$IsMutating = $false,

        [ValidateSet('Safe', 'StageDependent', 'NotSupported')]
        [string]$Cancellation = 'NotSupported',

        [string[]]$Formats = @(),

        [hashtable]$Constraints = @{}
    )

    return [pscustomobject][ordered]@{
        Name = $Name
        IsMutating = $IsMutating
        Cancellation = $Cancellation
        Formats = @($Formats)
        Constraints = [pscustomobject]$Constraints
    }
}

function New-RecoveryProviderDescriptor {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidatePattern('^[a-z0-9][a-z0-9.-]+$')]
        [string]$ProviderId,

        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter(Mandatory)]
        [string]$Version,

        [object[]]$Capabilities = @(),

        [hashtable]$Constraints = @{},

        [hashtable]$Handlers = @{}
    )

    return [pscustomobject][ordered]@{
        ContractVersion = '1.0'
        ProviderId = $ProviderId
        Name = $Name
        Version = $Version
        Capabilities = @($Capabilities)
        Constraints = [pscustomobject]$Constraints
        Handlers = $Handlers
    }
}

Export-ModuleMember -Function @(
    'Get-RecoveryOperationPlanFingerprint'
    'New-RecoveryCapability'
    'New-RecoveryOperationError'
    'New-RecoveryOperationId'
    'New-RecoveryOperationPlan'
    'New-RecoveryOperationProgress'
    'New-RecoveryOperationResult'
    'New-RecoveryProviderDescriptor'
)
