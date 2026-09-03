#Requires -Version 5.1

Describe 'Recovery.Core contracts' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Core/Operations/Recovery.Core.psd1') -Force
    }

    It 'creates a JSON-friendly versioned operation plan' {
        $plan = New-RecoveryOperationPlan `
            -OperationType InspectWim `
            -IsMutating $false `
            -Parameters @{ ImagePath = 'sample.wim' }

        $plan.SchemaId | Should -Be 'winpe-recovery.operation-plan'
        $plan.SchemaVersion | Should -Be '1.0'
        { $plan | ConvertTo-Json -Depth 8 -ErrorAction Stop } | Should -Not -Throw
    }

    It 'requires mutating plans to bind a provider' {
        {
            New-RecoveryOperationPlan -OperationType Apply -IsMutating $true
        } | Should -Throw '*must bind a capability provider*'
    }

    It 'keeps unknown progress indeterminate' {
        $progress = New-RecoveryOperationProgress `
            -OperationId ([Guid]::NewGuid()) `
            -OperationType InspectWim `
            -Stage Inspect

        $progress.StageProgress | Should -BeNullOrEmpty
        $progress.OverallProgress | Should -BeNullOrEmpty
    }

    It 'rejects fabricated out-of-range progress' {
        {
            New-RecoveryOperationProgress `
                -OperationId ([Guid]::NewGuid()) `
                -OperationType InspectWim `
                -Stage Inspect `
                -OverallProgress 101
        } | Should -Throw '*between 0 and 100*'
    }

    It 'normalizes provider errors without losing provider identity' {
        $errorRecord = New-RecoveryOperationError `
            -Code Imaging.ProviderFailure `
            -Category Provider `
            -Message 'Inspection failed.' `
            -ProviderId microsoft.dism `
            -ProviderErrorCode 87

        $errorRecord.Category | Should -Be 'Provider'
        $errorRecord.ProviderId | Should -Be 'microsoft.dism'
        $errorRecord.ProviderErrorCode | Should -Be '87'
    }
}
