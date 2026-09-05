#Requires -Version 5.1

Describe 'Disposable capture integration harness contract' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $scriptPath = Join-Path $root `
            'tests/integration/Invoke-RecoveryCaptureIntegration.ps1'
        $content = Get-Content -LiteralPath $scriptPath -Raw
    }

    It 'requires an exact marker and persisted plan-bound confirmation' {
        $content | Should -Match 'WINPE_RECOVERY_DISPOSABLE_CAPTURE_ROOT'
        $content | Should -Match "'PlanEvidence'"
        $content | Should -Match "'ExecuteEvidence'"
        $content | Should -Match "'PlanPublication'"
        $content | Should -Match "'ExecutePublication'"
        $content | Should -Match 'ConfirmedPlanId'
        $content | Should -Match 'ConfirmationText'
        $content | Should -Match 'New-RecoveryOperationConfirmationChallenge'
        $content | Should -Match 'Export-Clixml'
        $content | Should -Match 'ConfirmIntegrationRun'
    }

    It 'binds the source through the exact VHD and partition stable identity' {
        $content | Should -Match 'Get-DiskImage -ImagePath \$vhdPath'
        $content | Should -Match 'SourcePartitionStableId'
        $content | Should -Match 'DestinationPartitionStableId'
        $content | Should -Match 'QualificationFixture'
        $content | Should -Match 'Get-RecoveryPartition -DiskNumber \$nativeDisk.Number'
        $content | Should -Match "BusType -ne 'File Backed Virtual'"
        $content | Should -Not -Match 'Get-Disk\s*\|\s*Select-Object\s+-First'
        $content | Should -Not -Match 'select disk'
    }

    It 'uses guarded capture and separate read-only verification without publication' {
        $content | Should -Match 'Invoke-RecoveryOfflineCapture'
        $content | Should -Match 'Test-RecoveryCapturedImageSet'
        $content | Should -Match 'EvidencePersisted = \$false'
        $content | Should -Match 'Published = \$false'
        $content | Should -Match 'SyntheticFixture = \$true'
    }

    It 'keeps evidence and publication behind separate confirmation gates' {
        $content | Should -Match 'New-RecoveryCaptureEvidencePersistencePlan'
        $content | Should -Match 'Invoke-RecoveryCaptureEvidencePersistence'
        $content | Should -Match 'New-RecoveryImageSetPublicationPlan'
        $content | Should -Match 'Invoke-RecoveryImageSetPublication'
        $content | Should -Match 'evidence-challenge.clixml'
        $content | Should -Match 'publication-challenge.clixml'
    }
}
