#Requires -Version 5.1

Describe 'Disposable deployment integration harness contract' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $scriptPath = Join-Path $root `
            'tests/integration/Invoke-RecoveryDeploymentIntegration.ps1'
        $content = Get-Content -LiteralPath $scriptPath -Raw
    }

    It 'requires an exact marker and persisted plan-bound confirmation' {
        $content | Should -Match 'WINPE_RECOVERY_DISPOSABLE_DEPLOYMENT_ROOT'
        $content | Should -Match "ValidateSet\('Prepare','Execute','Verify'\)"
        $content | Should -Match 'ConfirmedPlanId'
        $content | Should -Match 'ConfirmationText'
        $content | Should -Match 'New-RecoveryOperationConfirmationChallenge'
        $content | Should -Match 'Export-Clixml'
        $content | Should -Match 'ConfirmIntegrationRun'
    }

    It 'binds only the exact file-backed VHD and explicit source repository' {
        $content | Should -Match 'Get-DiskImage -ImagePath \$vhdPath'
        $content | Should -Match "BusType -ne 'File Backed Virtual'"
        $content | Should -Match 'RepositoryDiskStableId'
        $content | Should -Match 'RepositoryPartitionStableId'
        $content | Should -Match 'TargetWindowsPartitionStableId'
        $content | Should -Match 'TargetSystemPartitionStableId'
        $content | Should -Not -Match 'Get-Disk\s*\|\s*Select-Object\s+-First'
        $content | Should -Not -Match 'select disk'
    }

    It 'fails closed on target safety and partition roles before execution' {
        $content | Should -Match 'AddressableForMutation'
        $content | Should -Match "'IsBoot','IsSystem','IsReadOnly','IsOffline'"
        $content | Should -Match "PartitionRole -ne 'BasicData'"
        $content | Should -Match "PartitionRole -ne 'EfiSystem'"
        $content | Should -Match 'Assert-DeploymentIntegrationSafeTarget'
    }

    It 'separates guarded deployment from read-only structural verification' {
        $content | Should -Match 'Invoke-RecoveryOfflineDeployment'
        $content | Should -Match 'Test-RecoveryOfflineDeployment'
        $content | Should -Match 'deployment-execution-result.clixml'
        $content | Should -Match 'deployment-verification-plan.clixml'
        $content | Should -Match 'OfflineDeploymentVerification: Passed|Assertion'
        $content | Should -Match 'BootTested = \$false'
    }
}
