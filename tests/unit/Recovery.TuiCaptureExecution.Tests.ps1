#Requires -Version 5.1
Describe 'TUI guarded capture execution' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Tui/Recovery.Tui.psd1') -Force
    }
    BeforeEach {
        InModuleScope Recovery.Tui {
            $script:capturePlan = [pscustomobject]@{
                OperationId='22222222-2222-2222-2222-222222222222'; ProviderId='microsoft.dism'
                Parameters=[pscustomobject]@{
                    ImageSetId='image-id'
                    Output=[pscustomobject]@{StagingPath='R:\Images\.staging\op';ImagePath='R:\Images\.staging\op\windows.wim'}
                    Source=[pscustomobject]@{RootPath='W:\';DiskStableId='source-disk';PartitionStableId='source-partition'}
                    Repository=[pscustomobject]@{RepositoryPath='R:\Images';RepositoryId='repo-id'}
                }
                PlannedMutations=@([pscustomobject]@{Sequence=1;Action='CaptureWindowsVolumeToWim';Source='W:\';Target='R:\Images\.staging\op\windows.wim'})
            }
            $script:challenge = [pscustomobject]@{
                OperationId=$script:capturePlan.OperationId
                RequiredPhrase='CONFIRM 22222222-2222-2222-2222-222222222222'; Warnings=@('Staged only')
            }
            $script:confirmationStatus='Succeeded'
            $script:executionStatus='SucceededWithWarnings'
            $script:verificationStatus='SucceededWithWarnings'
            $script:verificationPassed=$true
            $script:phrase='y'
            $script:verificationPlan=[pscustomobject]@{OperationId='verify-id';OperationType='VerifyCapturedImageSet';Parameters=[pscustomobject]@{
                CaptureOperationId=$script:capturePlan.OperationId; ImageSetId='image-id';RepositoryId='repo-id';RepositoryPath='R:\Images'
                StagingPath='R:\Images\.staging\op';ImagePath='R:\Images\.staging\op\windows.wim'
            }}
            $script:state=New-RecoveryTuiState -PlatformContext ([pscustomobject]@{ContextVersion='1.0';SessionId=[Guid]::NewGuid()})
            Mock Write-Host {}
            Mock Read-Host { if ($Prompt -like 'Capture, verify*') { $script:phrase } else { '' } }
            Mock Invoke-RecoveryTuiCapturePublication { [pscustomobject]@{Status='Succeeded';Lines=@('Published Image Set: R:\Images\image-id')} }
            Mock Invoke-RecoveryCommand {
                switch ($Name) {
                    'operation.confirmation' { return [pscustomobject]@{Status=$script:confirmationStatus;Data=$script:challenge;Errors=@()} }
                    'capture.execute' { return [pscustomobject]@{Status=$script:executionStatus;Data=[pscustomobject]@{StagingPath='R:\Images\.staging\op';VerificationPlan=$script:verificationPlan};Errors=@()} }
                    'capture.verify' { return [pscustomobject]@{Status=$script:verificationStatus;Data=[pscustomobject]@{Passed=$script:verificationPassed};Errors=@()} }
                    default { throw "Unexpected command $Name" }
                }
            }
        }
    }
    It 'passes exact plan and challenge to execution and verifies the returned staged plan' {
        InModuleScope Recovery.Tui {
            [void](Invoke-RecoveryTuiConfirmedCapture -State $script:state -Plan $script:capturePlan)
            $script:state.CurrentViewModel.Status | Should -Be 'Succeeded'
            $script:state.CurrentViewModel.Lines -join ' ' | Should -Match 'verification passed'
            $script:state.CurrentViewModel.Lines -join ' ' | Should -Match 'Published Image Set'
            Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter {
                $Name -eq 'capture.execute' -and $Parameters.Plan -eq $script:capturePlan -and
                $Parameters.Challenge -eq $script:challenge -and $Parameters.ConfirmedPlanId -eq $script:capturePlan.OperationId -and
                $Parameters.ConfirmationText -ceq $script:challenge.RequiredPhrase
            }
            Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter {
                $Name -eq 'capture.verify' -and $Parameters.VerificationPlan -eq $script:verificationPlan
            }
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter { $Name -like 'capture.publish.*' -or $Name -like 'capture.evidence.*' }
            $script:state.PSObject.Properties.Name | Should -Not -Contain 'Plan'
            $script:state.PSObject.Properties.Name | Should -Not -Contain 'Challenge'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'CaptureWindowsVolumeToWim.*W:.*R:' }
        }
    }
    It 'cancels without execution unless affirmative' -ForEach @(
        @{Phrase=''}, @{Phrase='confirm 22222222-2222-2222-2222-222222222222'},
        @{Phrase='no'}, @{Phrase='E'}
    ) {
        InModuleScope Recovery.Tui -Parameters @{EnteredPhrase=$Phrase} {
            param($EnteredPhrase)
            $script:phrase=$EnteredPhrase
            [void](Invoke-RecoveryTuiConfirmedCapture -State $script:state -Plan $script:capturePlan)
            $script:state.CurrentViewModel.Status | Should -Be 'Cancelled'
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter { $Name -eq 'capture.execute' -or $Name -eq 'capture.verify' }
        }
    }
    It 'stops if confirmation preparation fails' {
        InModuleScope Recovery.Tui {
            $script:confirmationStatus='Failed'
            [void](Invoke-RecoveryTuiConfirmedCapture -State $script:state -Plan $script:capturePlan)
            $script:state.CurrentViewModel.Status | Should -Be 'Failed'
            Should -Invoke Read-Host -Times 0
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter { $Name -eq 'capture.execute' }
        }
    }
    It 'rejects a challenge for another operation before asking for confirmation' {
        InModuleScope Recovery.Tui {
            $script:challenge.OperationId=[Guid]::NewGuid().ToString()
            [void](Invoke-RecoveryTuiConfirmedCapture -State $script:state -Plan $script:capturePlan)
            $script:state.CurrentViewModel.Status | Should -Be 'Failed'
            Should -Invoke Read-Host -Times 0
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter { $Name -eq 'capture.execute' }
        }
    }
    It 'preserves execution failure and does not try verification' {
        InModuleScope Recovery.Tui {
            $script:executionStatus='Failed'
            [void](Invoke-RecoveryTuiConfirmedCapture -State $script:state -Plan $script:capturePlan)
            $script:state.CurrentViewModel.Status | Should -Be 'Failed'
            $script:state.CurrentViewModel.Lines -join ' ' | Should -Match 'R:.*staging'
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter { $Name -eq 'capture.verify' }
        }
    }
    It 'does not claim success when read-only verification fails' {
        InModuleScope Recovery.Tui {
            $script:verificationPassed=$false
            $script:verificationStatus='Failed'
            [void](Invoke-RecoveryTuiConfirmedCapture -State $script:state -Plan $script:capturePlan)
            $script:state.CurrentViewModel.Status | Should -Be 'Failed'
            $script:state.CurrentViewModel.Lines -join ' ' | Should -Match 'Staging is preserved'
        }
    }
    It 'fails when successful execution omits its verification plan' {
        InModuleScope Recovery.Tui {
            $script:verificationPlan=$null
            [void](Invoke-RecoveryTuiConfirmedCapture -State $script:state -Plan $script:capturePlan)
            $script:state.CurrentViewModel.Status | Should -Be 'Failed'
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter { $Name -eq 'capture.verify' }
        }
    }
}
