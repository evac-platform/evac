#Requires -Version 5.1

Describe 'Recovery.Confirmation' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path `
            $root `
            'src/Core/Confirmation/Recovery.Confirmation.psd1'
        $coreModulePath = Join-Path `
            $root `
            'src/Core/Operations/Recovery.Core.psd1'
    }

    BeforeEach {
        Remove-Module Recovery.Confirmation -ErrorAction SilentlyContinue
        Remove-Module Recovery.Core -ErrorAction SilentlyContinue
        Import-Module $coreModulePath -Force
        Import-Module $modulePath -Force
        $operationId = [Guid]::NewGuid()
        $plan = New-RecoveryOperationPlan `
            -OperationId $operationId `
            -OperationType RepairUefiBootFiles `
            -IsMutating $true `
            -ProviderId microsoft.bcdboot `
            -Parameters @{
                RequiredConfirmation = 'REPAIR BOOT target-disk-id'
                DestroysAllExistingData = $false
            } `
            -PlannedMutations @(
                [pscustomobject]@{
                    Sequence = 1
                    Action = 'CreateOrReplaceUefiBootFiles'
                    Target = 'system-partition-id'
                    Effect = 'Replace boot files.'
                }
            ) `
            -Warnings @('Verify the stable target again before execution.')
    }

    AfterEach {
        Remove-Module Recovery.Confirmation -ErrorAction SilentlyContinue
        Remove-Module Recovery.Core -ErrorAction SilentlyContinue
    }

    It 'creates a complete content-bound high-impact challenge' {
        $challenge = New-RecoveryOperationConfirmationChallenge `
            -OperationPlan $plan

        $challenge.SchemaId |
            Should -Be 'winpe-recovery.confirmation-challenge'
        $challenge.OperationId | Should -Be $operationId
        $challenge.PlanFingerprint | Should -Match '^[a-f0-9]{64}$'
        $challenge.PlanFingerprint |
            Should -Be (Get-RecoveryOperationPlanFingerprint $plan)
        $challenge.RiskTier | Should -Be 'HighImpact'
        $challenge.RequiredPhrase | Should -Be 'REPAIR BOOT target-disk-id'
        $challenge.Mutations.Count | Should -Be 1
        $challenge.Mutations[0].Action |
            Should -Be 'CreateOrReplaceUefiBootFiles'
        $challenge.Mutations[0].Target | Should -Be 'system-partition-id'
        $challenge.Warnings.Count | Should -Be 1
    }

    It 'classifies full-data-loss plans as disk destructive' {
        $plan.Parameters.DestroysAllExistingData = $true
        $plan.Parameters.RequiredConfirmation = 'ERASE target-disk-id'

        $challenge = New-RecoveryOperationConfirmationChallenge `
            -OperationPlan $plan

        $challenge.RiskTier | Should -Be 'DiskDestructive'
        $challenge.RequiredPhrase | Should -Be 'ERASE target-disk-id'
    }

    It 'uses an operation-bound phrase when a workflow has none' {
        $plan = New-RecoveryOperationPlan `
            -OperationId $operationId `
            -OperationType PublishImageSet `
            -IsMutating $true `
            -ProviderId builtin.repository-filesystem `
            -PlannedMutations @([pscustomobject]@{
                    Sequence = 1
                    Action = 'PublishImageSet'
                    Target = 'image-set-id'
                })

        $challenge = New-RecoveryOperationConfirmationChallenge `
            -OperationPlan $plan

        $challenge.RequiredPhrase | Should -Be "CONFIRM $operationId"
    }

    It 'accepts only the exact plan identity and case-sensitive phrase' {
        $challenge = New-RecoveryOperationConfirmationChallenge `
            -OperationPlan $plan

        Test-RecoveryOperationConfirmation `
            -OperationPlan $plan `
            -Challenge $challenge `
            -ConfirmedPlanId $operationId `
            -ConfirmationText 'REPAIR BOOT target-disk-id' |
            Should -BeTrue

        {
            Test-RecoveryOperationConfirmation `
                -OperationPlan $plan `
                -Challenge $challenge `
                -ConfirmedPlanId ([Guid]::NewGuid()) `
                -ConfirmationText 'REPAIR BOOT target-disk-id'
        } | Should -Throw '*identity does not match*'

        {
            Test-RecoveryOperationConfirmation `
                -OperationPlan $plan `
                -Challenge $challenge `
                -ConfirmedPlanId $operationId `
                -ConfirmationText 'repair boot target-disk-id'
        } | Should -Throw '*does not exactly match*'
    }

    It 'rejects any plan change after the challenge was displayed' {
        $challenge = New-RecoveryOperationConfirmationChallenge `
            -OperationPlan $plan
        $plan.PlannedMutations[0].Target = 'different-partition-id'

        {
            Test-RecoveryOperationConfirmation `
                -OperationPlan $plan `
                -Challenge $challenge `
                -ConfirmedPlanId $operationId `
                -ConfirmationText 'REPAIR BOOT target-disk-id'
        } | Should -Throw '*plan changed*'
    }

    It 'rejects a challenge whose phrase was altered' {
        $challenge = New-RecoveryOperationConfirmationChallenge `
            -OperationPlan $plan
        $challenge.RequiredPhrase = 'CONFIRM'

        {
            Test-RecoveryOperationConfirmation `
                -OperationPlan $plan `
                -Challenge $challenge `
                -ConfirmedPlanId $operationId `
                -ConfirmationText 'CONFIRM'
        } | Should -Throw '*does not exactly match*'
    }

    It 'refuses confirmation challenges for read-only plans' {
        $readOnly = New-RecoveryOperationPlan `
            -OperationType Inspect `
            -IsMutating $false

        { New-RecoveryOperationConfirmationChallenge -OperationPlan $readOnly } |
            Should -Throw '*provider-bound mutating plan*'
    }

    It 'contains no recovery-operation execution command' {
        $tokens = $null
        $parseErrors = $null
        $ast = [Management.Automation.Language.Parser]::ParseFile(
            (Join-Path `
                (Split-Path -Parent $modulePath) `
                'Recovery.Confirmation.psm1'),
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
                'Start-Process'
            )) {
            $commands | Should -Not -Contain $forbidden
        }
    }
}
