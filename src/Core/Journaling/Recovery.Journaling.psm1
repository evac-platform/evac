#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'


function Get-RecoveryJournalSha256 {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][string]$Value)

    $algorithm = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes($Value)
        return ([BitConverter]::ToString(
                $algorithm.ComputeHash($bytes)
            )).Replace('-', '').ToLowerInvariant()
    }
    finally {
        $algorithm.Dispose()
    }
}


function Resolve-RecoveryJournalPath {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][string]$Path)

    $expanded = [Environment]::ExpandEnvironmentVariables($Path)
    if (-not [System.IO.Path]::IsPathRooted($expanded)) {
        $expanded = Join-Path (Get-Location).ProviderPath $expanded
    }
    return [System.IO.Path]::GetFullPath($expanded)
}


function Assert-RecoveryOperationJournal {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$Journal)

    if ($Journal.SchemaId -ne 'winpe-recovery.operation-journal' -or
            $Journal.SchemaVersion -ne '1.0') {
        throw 'Journal is not a supported operation journal.'
    }
    $journalId = [Guid]::Empty
    $operationId = [Guid]::Empty
    if (-not [Guid]::TryParse([string]$Journal.JournalId, [ref]$journalId) -or
            $journalId -eq [Guid]::Empty -or
            -not [Guid]::TryParse(
                [string]$Journal.OperationId,
                [ref]$operationId) -or
            $operationId -eq [Guid]::Empty) {
        throw 'Journal and operation identities must be non-empty UUIDs.'
    }
    if ([string]$Journal.PlanFingerprint -notmatch '^[a-f0-9]{64}$') {
        throw 'Journal plan fingerprint is invalid.'
    }
    if ($Journal.ResumePolicy -notin @('RestartOnly', 'ReinspectRequired')) {
        throw 'Journal resume policy is unsupported.'
    }
    if ($Journal.State -notin @(
            'Prepared'
            'Running'
            'CancellationRequested'
            'Completed'
            'Failed'
            'Cancelled'
        )) {
        throw 'Journal state is unsupported.'
    }
    $checkpoints = @($Journal.Checkpoints)
    if ([int]$Journal.NextCheckpointSequence -ne ($checkpoints.Count + 1)) {
        throw 'Journal checkpoint sequence is inconsistent.'
    }
    for ($index = 0; $index -lt $checkpoints.Count; $index++) {
        if ([int]$checkpoints[$index].Sequence -ne ($index + 1)) {
            throw 'Journal checkpoints are not consecutive.'
        }
    }
}


function New-RecoveryOperationJournal {
    <#
    .SYNOPSIS
    Creates an in-memory checkpoint journal bound to one mutating plan.

    .DESCRIPTION
    Stores plan identity and a SHA-256 fingerprint, but not plan parameters or
    arbitrary messages. This avoids copying credentials or recovery secrets
    into journal records. Creating the object performs no filesystem write.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$OperationPlan,
        [Parameter(Mandatory)]
        [ValidateSet('RestartOnly', 'ReinspectRequired')]
        [string]$ResumePolicy,
        [Guid]$JournalId = [Guid]::NewGuid()
    )

    if ($OperationPlan.SchemaId -ne 'winpe-recovery.operation-plan' -or
            $OperationPlan.SchemaVersion -ne '1.0' -or
            -not $OperationPlan.IsMutating -or
            [string]::IsNullOrWhiteSpace([string]$OperationPlan.ProviderId)) {
        throw 'Journals require a supported provider-bound mutating plan.'
    }
    if ($JournalId -eq [Guid]::Empty -or
            [Guid]$OperationPlan.OperationId -eq [Guid]::Empty) {
        throw 'Journal and operation identities must be non-empty UUIDs.'
    }
    $plannedMutationCount = @($OperationPlan.PlannedMutations).Count
    if ($plannedMutationCount -eq 0) {
        throw 'A journaled mutating plan must declare at least one mutation.'
    }
    $serializedPlan = $OperationPlan | ConvertTo-Json -Depth 24 -Compress

    return [pscustomobject][ordered]@{
        SchemaId = 'winpe-recovery.operation-journal'
        SchemaVersion = '1.0'
        JournalId = $JournalId
        OperationId = $OperationPlan.OperationId
        OperationType = [string]$OperationPlan.OperationType
        ProviderId = [string]$OperationPlan.ProviderId
        PlanFingerprint = Get-RecoveryJournalSha256 -Value $serializedPlan
        PlannedMutationCount = $plannedMutationCount
        ResumePolicy = $ResumePolicy
        CreatedAtUtc = [DateTime]::UtcNow
        State = 'Prepared'
        ActiveMutationSequence = $null
        LastCompletedMutationSequence = 0
        NextCheckpointSequence = 1
        Checkpoints = @()
    }
}


function Add-RecoveryOperationCheckpoint {
    <#
    .SYNOPSIS
    Returns a new journal value with one validated checkpoint appended.

    .DESCRIPTION
    Does not mutate the supplied journal and does not write to disk. Checkpoint
    fields are deliberately closed: no free-form data or secrets are accepted.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$Journal,
        [Parameter(Mandatory)]
        [ValidateSet(
            'OperationStarted',
            'MutationStarted',
            'MutationCompleted',
            'CancellationRequested',
            'OperationCompleted',
            'OperationFailed',
            'OperationCancelled'
        )]
        [string]$EventType,
        [ValidateRange(1, [int]::MaxValue)]
        [Nullable[int]]$MutationSequence,
        [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$')]
        [string]$ErrorCode
    )

    Assert-RecoveryOperationJournal -Journal $Journal
    if ($Journal.State -in @('Completed', 'Failed', 'Cancelled')) {
        throw 'No checkpoint can follow a terminal journal state.'
    }

    $nextState = [string]$Journal.State
    $activeMutation = $Journal.ActiveMutationSequence
    $lastCompleted = [int]$Journal.LastCompletedMutationSequence
    $checkpointMutation = $null
    switch ($EventType) {
        'OperationStarted' {
            if ($Journal.State -ne 'Prepared' -or @($Journal.Checkpoints).Count -ne 0) {
                throw 'OperationStarted must be the first checkpoint.'
            }
            if ($null -ne $MutationSequence) {
                throw 'OperationStarted cannot name a mutation sequence.'
            }
            $nextState = 'Running'
        }
        'MutationStarted' {
            if ($Journal.State -ne 'Running' -or $null -ne $activeMutation) {
                throw 'MutationStarted requires a running journal with no active mutation.'
            }
            if ($null -eq $MutationSequence -or
                    [int]$MutationSequence -ne ($lastCompleted + 1) -or
                    [int]$MutationSequence -gt [int]$Journal.PlannedMutationCount) {
                throw 'MutationStarted must name the next planned mutation sequence.'
            }
            $activeMutation = [int]$MutationSequence
            $checkpointMutation = [int]$MutationSequence
        }
        'MutationCompleted' {
            if ($Journal.State -ne 'Running' -or
                    $null -eq $activeMutation -or
                    $null -eq $MutationSequence -or
                    [int]$activeMutation -ne [int]$MutationSequence) {
                throw 'MutationCompleted must match the active mutation.'
            }
            $lastCompleted = [int]$MutationSequence
            $checkpointMutation = [int]$MutationSequence
            $activeMutation = $null
        }
        'CancellationRequested' {
            if ($Journal.State -ne 'Running' -or $null -ne $MutationSequence) {
                throw 'CancellationRequested requires a running journal and no sequence argument.'
            }
            $nextState = 'CancellationRequested'
            if ($null -ne $activeMutation) {
                $checkpointMutation = [int]$activeMutation
            }
        }
        'OperationCompleted' {
            if ($Journal.State -ne 'Running' -or
                    $null -ne $activeMutation -or
                    $lastCompleted -ne [int]$Journal.PlannedMutationCount -or
                    $null -ne $MutationSequence) {
                throw 'OperationCompleted requires every planned mutation to be complete.'
            }
            $nextState = 'Completed'
        }
        'OperationFailed' {
            if ($Journal.State -notin @('Running', 'CancellationRequested')) {
                throw 'OperationFailed requires an active operation.'
            }
            if ([string]::IsNullOrWhiteSpace($ErrorCode)) {
                throw 'OperationFailed requires a bounded ErrorCode.'
            }
            if ($null -ne $MutationSequence) {
                if ($null -eq $activeMutation -or
                        [int]$MutationSequence -ne [int]$activeMutation) {
                    throw 'Failure mutation sequence must match the active mutation.'
                }
                $checkpointMutation = [int]$MutationSequence
            }
            elseif ($null -ne $activeMutation) {
                $checkpointMutation = [int]$activeMutation
            }
            $nextState = 'Failed'
            $activeMutation = $null
        }
        'OperationCancelled' {
            if ($Journal.State -ne 'CancellationRequested' -or
                    $null -ne $MutationSequence) {
                throw 'OperationCancelled must follow CancellationRequested.'
            }
            if ($null -ne $activeMutation) {
                $checkpointMutation = [int]$activeMutation
            }
            $nextState = 'Cancelled'
            $activeMutation = $null
        }
    }
    if ($EventType -ne 'OperationFailed' -and
            -not [string]::IsNullOrWhiteSpace($ErrorCode)) {
        throw 'ErrorCode is valid only for OperationFailed.'
    }

    $checkpoint = [pscustomobject][ordered]@{
        Sequence = [int]$Journal.NextCheckpointSequence
        EventType = $EventType
        MutationSequence = $checkpointMutation
        ErrorCode = if ([string]::IsNullOrWhiteSpace($ErrorCode)) {
            $null
        }
        else {
            $ErrorCode
        }
        TimestampUtc = [DateTime]::UtcNow
    }
    return [pscustomobject][ordered]@{
        SchemaId = $Journal.SchemaId
        SchemaVersion = $Journal.SchemaVersion
        JournalId = $Journal.JournalId
        OperationId = $Journal.OperationId
        OperationType = $Journal.OperationType
        ProviderId = $Journal.ProviderId
        PlanFingerprint = $Journal.PlanFingerprint
        PlannedMutationCount = [int]$Journal.PlannedMutationCount
        ResumePolicy = $Journal.ResumePolicy
        CreatedAtUtc = $Journal.CreatedAtUtc
        State = $nextState
        ActiveMutationSequence = $activeMutation
        LastCompletedMutationSequence = $lastCompleted
        NextCheckpointSequence = [int]$Journal.NextCheckpointSequence + 1
        Checkpoints = @($Journal.Checkpoints) + @($checkpoint)
    }
}


function Save-RecoveryOperationJournalSnapshot {
    <#
    .SYNOPSIS
    Atomically saves one immutable journal snapshot under an explicit root.

    .DESCRIPTION
    Creates <JournalRoot>/<OperationId>/<checkpoint-count>.json with create-new
    semantics. Existing snapshots are never overwritten or deleted. A temporary
    file left by a failed move is retained for technician inspection.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$Journal,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$JournalRoot
    )

    Assert-RecoveryOperationJournal -Journal $Journal
    $resolvedRoot = Resolve-RecoveryJournalPath -Path $JournalRoot
    if (-not (Test-Path -LiteralPath $resolvedRoot -PathType Container)) {
        throw "Explicit journal root was not found: $resolvedRoot"
    }
    $rootItem = Get-Item -LiteralPath $resolvedRoot -Force -ErrorAction Stop
    if (($rootItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'Journal root must not be a reparse point.'
    }

    $operationDirectory = Join-Path $resolvedRoot ([string]$Journal.OperationId)
    if (-not (Test-Path -LiteralPath $operationDirectory -PathType Container)) {
        [void][System.IO.Directory]::CreateDirectory($operationDirectory)
    }
    $operationItem = Get-Item `
        -LiteralPath $operationDirectory `
        -Force `
        -ErrorAction Stop
    if (($operationItem.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'Operation journal directory must not be a reparse point.'
    }

    $fileName = '{0:D8}.json' -f @($Journal.Checkpoints).Count
    $destination = Join-Path $operationDirectory $fileName
    if (Test-Path -LiteralPath $destination) {
        throw "Immutable journal snapshot already exists: $destination"
    }
    $checkpointCount = @($Journal.Checkpoints).Count
    if ($checkpointCount -gt 0) {
        $predecessorName = '{0:D8}.json' -f ($checkpointCount - 1)
        $predecessorPath = Join-Path $operationDirectory $predecessorName
        if (-not (Test-Path -LiteralPath $predecessorPath -PathType Leaf)) {
            throw "Previous immutable journal snapshot is missing: $predecessorPath"
        }
        $predecessor = Read-RecoveryOperationJournalSnapshot `
            -LiteralPath $predecessorPath
        if (-not ([string]$predecessor.JournalId).Equals(
                [string]$Journal.JournalId,
                [StringComparison]::OrdinalIgnoreCase) -or
                -not ([string]$predecessor.PlanFingerprint).Equals(
                    [string]$Journal.PlanFingerprint,
                    [StringComparison]::OrdinalIgnoreCase)) {
            throw 'Previous journal snapshot belongs to a different journal or plan.'
        }
        $expectedPrefix = if ($checkpointCount -eq 1) {
            @()
        }
        else {
            @($Journal.Checkpoints)[0..($checkpointCount - 2)]
        }
        $previousJson = @($predecessor.Checkpoints) |
            ConvertTo-Json -Depth 8 -Compress
        $expectedJson = @($expectedPrefix) |
            ConvertTo-Json -Depth 8 -Compress
        if ($previousJson -ne $expectedJson) {
            throw 'Previous journal snapshot does not match the checkpoint history.'
        }
    }
    $temporary = Join-Path `
        $operationDirectory `
        ('.pending-' + [Guid]::NewGuid().ToString() + '.json')
    $json = $Journal | ConvertTo-Json -Depth 16
    $bytes = [Text.Encoding]::UTF8.GetBytes($json + [Environment]::NewLine)
    $stream = $null
    try {
        $stream = [System.IO.File]::Open(
            $temporary,
            [System.IO.FileMode]::CreateNew,
            [System.IO.FileAccess]::Write,
            [System.IO.FileShare]::None
        )
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush($true)
        $stream.Dispose()
        $stream = $null
        [System.IO.File]::Move($temporary, $destination)
    }
    finally {
        if ($stream) { $stream.Dispose() }
    }

    return $destination
}


function Read-RecoveryOperationJournalSnapshot {
    <#
    .SYNOPSIS
    Reads and validates one explicitly selected journal snapshot.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$LiteralPath
    )

    $resolvedPath = Resolve-RecoveryJournalPath -Path $LiteralPath
    if (-not (Test-Path -LiteralPath $resolvedPath -PathType Leaf)) {
        throw "Journal snapshot was not found: $resolvedPath"
    }
    $item = Get-Item -LiteralPath $resolvedPath -Force -ErrorAction Stop
    if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'Journal snapshot must not be a reparse point.'
    }
    try {
        $journal = Get-Content -LiteralPath $resolvedPath -Raw |
            ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        throw "Journal snapshot is unreadable: $resolvedPath. $($_.Exception.Message)"
    }
    Assert-RecoveryOperationJournal -Journal $journal
    return $journal
}


Export-ModuleMember -Function @(
    'Add-RecoveryOperationCheckpoint'
    'New-RecoveryOperationJournal'
    'Read-RecoveryOperationJournalSnapshot'
    'Save-RecoveryOperationJournalSnapshot'
)
