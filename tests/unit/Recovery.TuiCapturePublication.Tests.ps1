#Requires -Version 5.1
Describe 'TUI single approval capture continuation' {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '../../src/Tui/Recovery.Tui.psd1') -Force
    }
    BeforeEach {
        InModuleScope Recovery.Tui {
            $script:approved=[pscustomobject]@{OperationId='capture-id';Parameters=[pscustomobject]@{
                ImageSetId='image-id'; Repository=[pscustomobject]@{RepositoryId='repo-id';RepositoryPath='R:\Images'}
                Output=[pscustomobject]@{StagingPath='R:\Images\.staging\capture-id';ImagePath='R:\Images\.staging\capture-id\images\windows.wim'}
            }}
            $script:verification=[pscustomobject]@{OperationId='verify-id';OperationType='VerifyCapturedImageSet';Parameters=[pscustomobject]@{
                CaptureOperationId='capture-id';ImageSetId='image-id';RepositoryId='repo-id';RepositoryPath='R:\Images'
                StagingPath=$script:approved.Parameters.Output.StagingPath;ImagePath=$script:approved.Parameters.Output.ImagePath
            }}
            $script:evidence=[pscustomobject]@{OperationId='evidence-id';OperationType='RecordCaptureVerification';Parameters=$script:verification.Parameters.PSObject.Copy()}
            $script:publication=[pscustomobject]@{OperationId='publish-id';OperationType='PublishImageSet';Parameters=[pscustomobject]@{
                StagingOperationId='capture-id';ImageSetId='image-id';RepositoryId='repo-id';RepositoryPath='R:\Images'
                SourcePath=$script:approved.Parameters.Output.StagingPath;DestinationPath=[IO.Path]::Combine('R:\Images','image-id')
            }}
            $script:verified=[pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{Passed=$true}}
            $script:state=New-RecoveryTuiState -PlatformContext ([pscustomobject]@{ContextVersion='1.0';SessionId=[Guid]::NewGuid()})
            $script:recordStatus='Succeeded';$script:challengeMismatch=$false
            Mock Write-Host {}
            Mock Read-Host { throw 'No additional approval prompt is allowed.' }
            Mock Invoke-RecoveryCommand {
                switch ($Name) {
                    'capture.evidence.simulate' { [pscustomobject]@{Status='Succeeded';Data=$script:evidence} }
                    'operation.confirmation' { [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{
                        OperationId=$(if($script:challengeMismatch){'other'}else{$Parameters.Plan.OperationId});RequiredPhrase='EXACT SERVICE PHRASE'
                    }} }
                    'capture.evidence.execute' { [pscustomobject]@{Status=$script:recordStatus;Data=[pscustomobject]@{PublicationPlan=$script:publication};Errors=@()} }
                    'capture.publish.execute' { [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{PublishedPath='R:\Images\image-id'}} }
                    default { throw "Unexpected command $Name" }
                }
            }
        }
    }
    It 'records evidence and publishes with exact service challenges without another prompt' {
        InModuleScope Recovery.Tui {
            $result=Invoke-RecoveryTuiCapturePublication -State $script:state -VerificationPlan $script:verification -VerificationResult $script:verified -ApprovedCapturePlan $script:approved
            $result.Status | Should -Be 'Succeeded'
            Should -Invoke Read-Host -Times 0
            Should -Invoke Invoke-RecoveryCommand -Times 2 -ParameterFilter {
                $Name -in @('capture.evidence.execute','capture.publish.execute') -and
                $Parameters.ConfirmationText -ceq 'EXACT SERVICE PHRASE' -and
                $Parameters.ConfirmedPlanId -eq $Parameters.Plan.OperationId
            }
        }
    }
    It 'rejects changed continuation identities and paths before recording' -ForEach @(
        @{Field='ImageSetId'},@{Field='RepositoryId'},@{Field='RepositoryPath'},@{Field='CaptureOperationId'},@{Field='StagingPath'},@{Field='ImagePath'}
    ) {
        InModuleScope Recovery.Tui -Parameters @{Field=$Field} {
            param($Field)
            $script:verification.Parameters.$Field='changed'
            $result=Invoke-RecoveryTuiCapturePublication -State $script:state -VerificationPlan $script:verification -VerificationResult $script:verified -ApprovedCapturePlan $script:approved
            $result.Status | Should -Be 'Failed'
            Should -Invoke Invoke-RecoveryCommand -Times 0
        }
    }
    It 'does not publish changed publication plans' -ForEach @(
        @{Field='StagingOperationId'},@{Field='SourcePath'},@{Field='DestinationPath'},@{Field='ImageSetId'}
    ) {
        InModuleScope Recovery.Tui -Parameters @{Field=$Field} {
            param($Field)
            $script:publication.Parameters.$Field='changed'
            $result=Invoke-RecoveryTuiCapturePublication -State $script:state -VerificationPlan $script:verification -VerificationResult $script:verified -ApprovedCapturePlan $script:approved
            $result.Status | Should -Be 'Failed'
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter {$Name -eq 'capture.publish.execute'}
        }
    }
    It 'stops if verification fails' {
        InModuleScope Recovery.Tui {
            $script:verified.Data.Passed=$false
            (Invoke-RecoveryTuiCapturePublication -State $script:state -VerificationPlan $script:verification -VerificationResult $script:verified -ApprovedCapturePlan $script:approved).Status | Should -Be 'Failed'
            Should -Invoke Invoke-RecoveryCommand -Times 0
        }
    }
    It 'stops on a mismatched challenge' {
        InModuleScope Recovery.Tui {
            $script:challengeMismatch=$true
            (Invoke-RecoveryTuiCapturePublication -State $script:state -VerificationPlan $script:verification -VerificationResult $script:verified -ApprovedCapturePlan $script:approved).Status | Should -Be 'Failed'
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter {$Name -like '*.execute'}
        }
    }
    It 'does not publish when evidence recording fails' {
        InModuleScope Recovery.Tui {
            $script:recordStatus='Failed'
            (Invoke-RecoveryTuiCapturePublication -State $script:state -VerificationPlan $script:verification -VerificationResult $script:verified -ApprovedCapturePlan $script:approved).Status | Should -Be 'Failed'
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter {$Name -eq 'capture.publish.execute'}
        }
    }
}
