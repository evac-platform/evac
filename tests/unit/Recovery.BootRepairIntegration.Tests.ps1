#Requires -Version 5.1

Describe 'Disposable boot-repair integration harness contract' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $scriptPath = Join-Path $root `
            'tests/integration/Invoke-RecoveryBootRepairIntegration.ps1'
        $content = Get-Content -LiteralPath $scriptPath -Raw
    }

    It 'requires exact source and target markers plus persisted confirmation' {
        $content | Should -Match 'WINPE_RECOVERY_DISPOSABLE_BOOT_REPAIR_ROOT'
        $content | Should -Match 'WINPE_RECOVERY_DISPOSABLE_DEPLOYMENT_ROOT'
        $content | Should -Match "ValidateSet\('Prepare','Execute','Verify'\)"
        $content | Should -Match 'ConfirmedPlanId'
        $content | Should -Match 'ConfirmationText'
        $content | Should -Match 'New-RecoveryOperationConfirmationChallenge'
        $content | Should -Match 'ConfirmIntegrationRun'
    }

    It 'copies only a detached verified deployment VHD and preserves its hash' {
        $content | Should -Match 'deployment-verification-result.clixml'
        $content | Should -Match 'OfflineDeploymentVerification: Passed'
        $content | Should -Match 'sourceImage.Attached'
        $content | Should -Match 'Get-FileHash -LiteralPath \$sourceVhd'
        $content | Should -Match 'SourceSha256Before'
        $content | Should -Match 'SourceSha256After'
        $content | Should -Match 'SourceUnchanged'
    }

    It 'creates a recoverable missing-BCD fixture on the copied VHD only' {
        $content | Should -Match 'boot-repair-target.vhdx'
        $content | Should -Match 'BCD.pre-repair'
        $content | Should -Match 'Move-Item -LiteralPath \$bcdPath'
        $content | Should -Match "diagnosis.State -ne 'Repairable'"
        $content | Should -Not -Match 'Remove-Item'
        $content | Should -Not -Match 'select disk'
    }

    It 'fails closed and separates repair from read-only verification' {
        $content | Should -Match 'Assert-BootRepairIntegrationSafeTarget'
        $content | Should -Match "'IsBoot','IsSystem','IsReadOnly','IsOffline'"
        $content | Should -Match 'Invoke-RecoveryUefiBootRepair'
        $content | Should -Match 'Test-RecoveryUefiBootRepair'
        $content | Should -Match 'boot-repair-execution-result.clixml'
        $content | Should -Match 'boot-repair-verification-result.clixml'
        $content | Should -Match 'BootTested = \$false'
    }
}
