#Requires -Version 5.1

Describe 'Prime.Core contracts' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Core/Operations/Prime.Core.psd1') -Force
    }

    It 'creates a JSON-friendly versioned operation plan' {
        $plan = New-PrimeOperationPlan `
            -OperationType InspectWim `
            -IsMutating $false `
            -Parameters @{ ImagePath = 'sample.wim' }

        $plan.SchemaId | Should -Be 'evac.operation-plan'
        $plan.SchemaVersion | Should -Be '1.0'
        { $plan | ConvertTo-Json -Depth 8 -ErrorAction Stop } | Should -Not -Throw
    }

    It 'produces a stable custody fingerprint and rejects non-plans' {
        $plan = New-PrimeOperationPlan `
            -OperationType TestMutation `
            -IsMutating $true `
            -ProviderId test.provider `
            -PlannedMutations @([pscustomobject]@{
                    Sequence = 1; Action = 'TestAction'; Target = 'target'
                })
        $copy = $plan | ConvertTo-Json -Depth 24 | ConvertFrom-Json

        Get-PrimeOperationPlanFingerprint -OperationPlan $plan |
            Should -Be (Get-PrimeOperationPlanFingerprint -OperationPlan $copy)
        {
            Get-PrimeOperationPlanFingerprint `
                -OperationPlan ([pscustomobject]@{})
        } | Should -Throw '*supported operation plan*'
    }

    It 'requires mutating plans to bind a provider' {
        {
            New-PrimeOperationPlan -OperationType Apply -IsMutating $true
        } | Should -Throw '*must bind a capability provider*'
    }

    It 'enforces mutation presence and consecutive bounded actions' {
        {
            New-PrimeOperationPlan `
                -OperationType Apply `
                -IsMutating $true `
                -ProviderId microsoft.dism
        } | Should -Throw '*at least one mutation*'

        {
            New-PrimeOperationPlan `
                -OperationType Inspect `
                -IsMutating $false `
                -PlannedMutations @([pscustomobject]@{
                        Sequence = 1
                        Action = 'UnexpectedMutation'
                    })
        } | Should -Throw '*cannot declare mutations*'

        {
            New-PrimeOperationPlan `
                -OperationType Apply `
                -IsMutating $true `
                -ProviderId microsoft.dism `
                -PlannedMutations @([pscustomobject]@{
                        Sequence = 2
                        Action = 'ApplyImage'
                    })
        } | Should -Throw '*consecutive from one*'

        {
            New-PrimeOperationPlan `
                -OperationType Apply `
                -IsMutating $true `
                -ProviderId microsoft.dism `
                -PlannedMutations @([pscustomobject]@{
                        Sequence = 1
                        Action = 'unsafe action text'
                    })
        } | Should -Throw '*bounded action name*'
    }

    It 'rejects empty operation and invalid provider identities' {
        {
            New-PrimeOperationPlan `
                -OperationId ([Guid]::Empty) `
                -OperationType Inspect `
                -IsMutating $false
        } | Should -Throw '*non-empty UUID*'

        {
            New-PrimeOperationPlan `
                -OperationType Inspect `
                -IsMutating $false `
                -ProviderId 'Invalid Provider'
        } | Should -Throw '*provider identity is invalid*'
    }

    It 'keeps unknown progress indeterminate' {
        $progress = New-PrimeOperationProgress `
            -OperationId ([Guid]::NewGuid()) `
            -OperationType InspectWim `
            -Stage Inspect

        $progress.StageProgress | Should -BeNullOrEmpty
        $progress.OverallProgress | Should -BeNullOrEmpty
    }

    It 'rejects fabricated out-of-range progress' {
        {
            New-PrimeOperationProgress `
                -OperationId ([Guid]::NewGuid()) `
                -OperationType InspectWim `
                -Stage Inspect `
                -OverallProgress 101
        } | Should -Throw '*between 0 and 100*'
    }

    It 'normalizes provider errors without losing provider identity' {
        $errorRecord = New-PrimeOperationError `
            -Code Imaging.ProviderFailure `
            -Category Provider `
            -Message 'Inspection failed.' `
            -ProviderId microsoft.dism `
            -ProviderErrorCode 87

        $errorRecord.Category | Should -Be 'Provider'
        $errorRecord.ProviderId | Should -Be 'microsoft.dism'
        $errorRecord.ProviderErrorCode | Should -Be '87'
    }

    It 'rejects empty result and progress operation identities' {
        {
            New-PrimeOperationResult `
                -OperationId ([Guid]::Empty) `
                -OperationType Inspect `
                -Status Succeeded
        } | Should -Throw '*non-empty UUID*'

        {
            New-PrimeOperationProgress `
                -OperationId ([Guid]::Empty) `
                -OperationType Inspect `
                -Stage Start
        } | Should -Throw '*non-empty UUID*'
    }
}
