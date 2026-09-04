#Requires -Version 5.1

Describe 'Disposable layout integration harness contract' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $scriptPath = Join-Path $root `
            'tests/integration/Invoke-RecoveryLayoutIntegration.ps1'
        $content = Get-Content -LiteralPath $scriptPath -Raw
    }

    It 'requires an exact marker and two-stage target-bound confirmation' {
        $content | Should -Match 'WINPE_RECOVERY_DISPOSABLE_LAYOUT_ROOT'
        $content | Should -Match "ValidateSet\('Prepare','Execute'\)"
        $content | Should -Match 'ConfirmedTargetStableId'
        $content | Should -Match 'ConfirmationText'
        $content | Should -Match 'ERASE \$stableId'
        $content | Should -Match 'ConfirmIntegrationRun'
    }

    It 'associates the target through the exact VHD image and stable identity' {
        $content | Should -Match 'Get-DiskImage -ImagePath \$vhdPath'
        $content | Should -Match 'DiskStableId'
        $content | Should -Match 'Get-RecoveryStorageInventory'
        $content | Should -Not -Match 'Get-Disk\s*\|\s*Select-Object\s+-First'
        $content | Should -Not -Match 'select disk'
    }

    It 'uses the guarded executor and separate read-only verifier' {
        $content | Should -Match 'New-RecoveryOperationConfirmationChallenge'
        $content | Should -Match 'Invoke-RecoveryGptLayoutReconstruction'
        $content | Should -Match 'Test-RecoveryGptDiskLayout'
        $content | Should -Match 'BootTested = \$false'
    }
}
