#Requires -Version 5.1

Describe 'Recovery.Journaling' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path `
            $root `
            'src/Core/Journaling/Recovery.Journaling.psd1'
        $coreModulePath = Join-Path `
            $root `
            'src/Core/Operations/Recovery.Core.psd1'
    }

    BeforeEach {
        Remove-Module Recovery.Journaling -ErrorAction SilentlyContinue
        Remove-Module Recovery.Core -ErrorAction SilentlyContinue
        Import-Module $coreModulePath -Force
        Import-Module $modulePath -Force
        $operationId = [Guid]::NewGuid()
        $operationPlan = New-RecoveryOperationPlan `
            -OperationId $operationId `
            -OperationType TestMutation `
            -IsMutating $true `
            -ProviderId builtin.test `
            -Parameters @{ SecretFreeReference = 'fixture' } `
            -PlannedMutations @(
                [pscustomobject]@{
                    Sequence = 1
                    Action = 'FirstMutation'
                    Target = 'stable-target-id'
                }
                [pscustomobject]@{
                    Sequence = 2
                    Action = 'SecondMutation'
                    Target = 'stable-target-id'
                }
            )
    }

    AfterEach {
        Remove-Module Recovery.Journaling -ErrorAction SilentlyContinue
        Remove-Module Recovery.Core -ErrorAction SilentlyContinue
    }

    It 'creates a secret-minimized in-memory journal bound to a plan hash' {
        $journal = New-RecoveryOperationJournal `
            -OperationPlan $operationPlan `
            -ResumePolicy ReinspectRequired

        $journal.SchemaId | Should -Be 'winpe-recovery.operation-journal'
        $journal.OperationId | Should -Be $operationId
        $journal.State | Should -Be 'Prepared'
        $journal.PlanFingerprint | Should -Match '^[a-f0-9]{64}$'
        $journal.PlanFingerprint |
            Should -Be (Get-RecoveryOperationPlanFingerprint $operationPlan)
        $journal.PlannedMutationCount | Should -Be 2
        $journal.Checkpoints.Count | Should -Be 0
        $journal.PSObject.Properties.Name | Should -Not -Contain 'Parameters'
        ($journal | ConvertTo-Json -Depth 12) |
            Should -Not -Match 'SecretFreeReference'
    }

    It 'records a complete ordered mutation lifecycle without changing input values' {
        $prepared = New-RecoveryOperationJournal `
            -OperationPlan $operationPlan `
            -ResumePolicy ReinspectRequired
        $running = Add-RecoveryOperationCheckpoint `
            -Journal $prepared `
            -EventType OperationStarted
        $firstActive = Add-RecoveryOperationCheckpoint `
            -Journal $running `
            -EventType MutationStarted `
            -MutationSequence 1
        $firstDone = Add-RecoveryOperationCheckpoint `
            -Journal $firstActive `
            -EventType MutationCompleted `
            -MutationSequence 1
        $secondActive = Add-RecoveryOperationCheckpoint `
            -Journal $firstDone `
            -EventType MutationStarted `
            -MutationSequence 2
        $secondDone = Add-RecoveryOperationCheckpoint `
            -Journal $secondActive `
            -EventType MutationCompleted `
            -MutationSequence 2
        $completed = Add-RecoveryOperationCheckpoint `
            -Journal $secondDone `
            -EventType OperationCompleted

        $prepared.State | Should -Be 'Prepared'
        $prepared.Checkpoints.Count | Should -Be 0
        $completed.State | Should -Be 'Completed'
        $completed.LastCompletedMutationSequence | Should -Be 2
        $completed.ActiveMutationSequence | Should -BeNullOrEmpty
        $completed.Checkpoints.Sequence | Should -Be @(1, 2, 3, 4, 5, 6)
        {
            Add-RecoveryOperationCheckpoint `
                -Journal $completed `
                -EventType OperationFailed `
                -ErrorCode Test.LateFailure
        } | Should -Throw '*terminal journal state*'
    }

    It 'rejects skipped and mismatched mutation transitions' {
        $journal = New-RecoveryOperationJournal `
            -OperationPlan $operationPlan `
            -ResumePolicy ReinspectRequired
        {
            Add-RecoveryOperationCheckpoint `
                -Journal $journal `
                -EventType MutationStarted `
                -MutationSequence 1
        } | Should -Throw '*requires a running journal*'

        $journal = Add-RecoveryOperationCheckpoint `
            -Journal $journal `
            -EventType OperationStarted
        {
            Add-RecoveryOperationCheckpoint `
                -Journal $journal `
                -EventType MutationStarted `
                -MutationSequence 2
        } | Should -Throw '*next planned mutation*'

        $journal = Add-RecoveryOperationCheckpoint `
            -Journal $journal `
            -EventType MutationStarted `
            -MutationSequence 1
        {
            Add-RecoveryOperationCheckpoint `
                -Journal $journal `
                -EventType MutationCompleted `
                -MutationSequence 2
        } | Should -Throw '*match the active mutation*'
    }

    It 'records cancellation without implying resumability' {
        $journal = New-RecoveryOperationJournal `
            -OperationPlan $operationPlan `
            -ResumePolicy RestartOnly
        $journal = Add-RecoveryOperationCheckpoint `
            -Journal $journal `
            -EventType OperationStarted
        $journal = Add-RecoveryOperationCheckpoint `
            -Journal $journal `
            -EventType MutationStarted `
            -MutationSequence 1
        $journal = Add-RecoveryOperationCheckpoint `
            -Journal $journal `
            -EventType CancellationRequested
        $journal = Add-RecoveryOperationCheckpoint `
            -Journal $journal `
            -EventType OperationCancelled

        $journal.State | Should -Be 'Cancelled'
        $journal.ResumePolicy | Should -Be 'RestartOnly'
        $journal.Checkpoints[-1].MutationSequence | Should -Be 1
    }

    It 'requires a bounded error code for failure records' {
        $journal = New-RecoveryOperationJournal `
            -OperationPlan $operationPlan `
            -ResumePolicy ReinspectRequired
        $journal = Add-RecoveryOperationCheckpoint `
            -Journal $journal `
            -EventType OperationStarted

        {
            Add-RecoveryOperationCheckpoint `
                -Journal $journal `
                -EventType OperationFailed
        } | Should -Throw '*requires a bounded ErrorCode*'

        $failed = Add-RecoveryOperationCheckpoint `
            -Journal $journal `
            -EventType OperationFailed `
            -ErrorCode Imaging.ProviderFailure
        $failed.State | Should -Be 'Failed'
        $failed.Checkpoints[-1].ErrorCode |
            Should -Be 'Imaging.ProviderFailure'
    }

    It 'refuses read-only or mutation-free operation plans' {
        $readOnly = New-RecoveryOperationPlan `
            -OperationType Inspect `
            -IsMutating $false
        {
            New-RecoveryOperationJournal `
                -OperationPlan $readOnly `
                -ResumePolicy RestartOnly
        } | Should -Throw '*provider-bound mutating plan*'

        $empty = $operationPlan | ConvertTo-Json -Depth 12 | ConvertFrom-Json
        $empty.PlannedMutations = @()
        {
            New-RecoveryOperationJournal `
                -OperationPlan $empty `
                -ResumePolicy RestartOnly
        } | Should -Throw '*at least one mutation*'
    }

    It 'writes immutable atomic snapshots beneath one explicit root' {
        $journalRoot = Join-Path $TestDrive 'journals'
        [void][System.IO.Directory]::CreateDirectory($journalRoot)
        $journal = New-RecoveryOperationJournal `
            -OperationPlan $operationPlan `
            -ResumePolicy ReinspectRequired

        $preparedPath = Save-RecoveryOperationJournalSnapshot `
            -Journal $journal `
            -JournalRoot $journalRoot
        $journal = Add-RecoveryOperationCheckpoint `
            -Journal $journal `
            -EventType OperationStarted
        $runningPath = Save-RecoveryOperationJournalSnapshot `
            -Journal $journal `
            -JournalRoot $journalRoot

        Split-Path -Leaf $preparedPath | Should -Be '00000000.json'
        Split-Path -Leaf $runningPath | Should -Be '00000001.json'
        Test-Path -LiteralPath $preparedPath | Should -BeTrue
        Test-Path -LiteralPath $runningPath | Should -BeTrue
        (Read-RecoveryOperationJournalSnapshot -LiteralPath $runningPath).State |
            Should -Be 'Running'
        {
            Save-RecoveryOperationJournalSnapshot `
                -Journal $journal `
                -JournalRoot $journalRoot
        } | Should -Throw '*already exists*'
    }

    It 'refuses to persist a journal with a missing predecessor' {
        $journalRoot = Join-Path $TestDrive 'gap-journals'
        [void][System.IO.Directory]::CreateDirectory($journalRoot)
        $journal = New-RecoveryOperationJournal `
            -OperationPlan $operationPlan `
            -ResumePolicy ReinspectRequired
        $journal = Add-RecoveryOperationCheckpoint `
            -Journal $journal `
            -EventType OperationStarted

        {
            Save-RecoveryOperationJournalSnapshot `
                -Journal $journal `
                -JournalRoot $journalRoot
        } | Should -Throw '*Previous immutable journal snapshot is missing*'
    }

    It 'rejects inconsistent journal snapshots' {
        $journal = New-RecoveryOperationJournal `
            -OperationPlan $operationPlan `
            -ResumePolicy ReinspectRequired
        $journal.NextCheckpointSequence = 4

        {
            Add-RecoveryOperationCheckpoint `
                -Journal $journal `
                -EventType OperationStarted
        } | Should -Throw '*checkpoint sequence is inconsistent*'
    }

    It 'contains no deletion or recovery-operation execution command' {
        $tokens = $null
        $parseErrors = $null
        $ast = [Management.Automation.Language.Parser]::ParseFile(
            (Join-Path `
                (Split-Path -Parent $modulePath) `
                'Recovery.Journaling.psm1'),
            [ref]$tokens,
            [ref]$parseErrors
        )
        $commands = @($ast.FindAll(
                {
                    param($node)
                    $node -is [Management.Automation.Language.CommandAst]
                },
                $true
            ) | ForEach-Object { $_.GetCommandName() })

        $parseErrors.Count | Should -Be 0
        foreach ($forbidden in @(
                'Apply-WindowsImage'
                'Clear-Disk'
                'Dism.exe'
                'Format-Volume'
                'Remove-Item'
                'Start-Process'
            )) {
            $commands | Should -Not -Contain $forbidden
        }
    }
}
