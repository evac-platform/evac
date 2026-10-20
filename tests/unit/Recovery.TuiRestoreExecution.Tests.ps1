#Requires -Version 5.1
Describe 'TUI guarded restore execution' {
    BeforeAll { Import-Module (Join-Path $PSScriptRoot '../../src/Tui/Recovery.Tui.psd1') -Force }
    BeforeEach {
        InModuleScope Recovery.Tui {
            $script:plan=[pscustomobject]@{
                OperationType='RestoreOfflineWindows';OperationId='22222222-2222-2222-2222-222222222222';ProviderId='microsoft.dism'
                Parameters=[pscustomobject]@{
                    Restore=[pscustomobject]@{RequiredFreeBytes=2GB;WorkRoot='R:\RecoveryRestore\operation'}
                    Source=[pscustomobject]@{CaptureType='WindowsVolumeCapture';Sha256='hash';ImageSetId='image-set';ImageIndex=1;ImagePath='R:\image.wim';RepositoryPath='R:\RecoveryImages';RepositoryDiskStableId='repo-disk';RepositoryPartitionStableId='repo-partition'}
                    Target=[pscustomobject]@{DiskStableId='target-disk';WindowsPartitionStableId='windows-partition';WindowsRoot='W:\';SystemPartitionStableId='efi-partition';SystemRoot='S:\'}
                }
                PlannedMutations=@([pscustomobject]@{Sequence=1;Action='ApplyImage';Source='R:\image.wim';Target='W:\'},[pscustomobject]@{Sequence=2;Action='ProvisionBootFiles';Source='W:\';Target='S:\'})
            }
            $script:challenge=[pscustomobject]@{OperationId=$script:plan.OperationId;PlanFingerprint='fingerprint';RequiredPhrase='RESTORE target-disk';Warnings=@('Empty target required')}
            $script:phrase='y';$script:confirmationStatus='Succeeded';$script:executionStatus='SucceededWithWarnings';$script:verificationStatus='Succeeded';$script:passed=$true
            $script:verificationPlan=[pscustomobject]@{OperationId='verify';OperationType='VerifyOfflineVolumeRestore';Parameters=[pscustomobject]@{DeploymentOperationId=$script:plan.OperationId;DeploymentPlanFingerprint='fingerprint'}}
            $script:state=New-RecoveryTuiState -PlatformContext ([pscustomobject]@{ContextVersion='1.0';SessionId=[Guid]::NewGuid()})
            Mock Write-Host {}
            Mock Read-Host { $script:phrase }
            Mock Invoke-RecoveryCommand {
                switch ($Name) {
                    'operation.confirmation' { return [pscustomobject]@{Status=$script:confirmationStatus;Data=$script:challenge;Errors=@()} }
                    'restore.execute' { return [pscustomobject]@{Status=$script:executionStatus;Data=[pscustomobject]@{EvidencePath='W:\evidence.json';VerificationPlan=$script:verificationPlan};Errors=@()} }
                    'restore.verify' { return [pscustomobject]@{Status=$script:verificationStatus;Data=[pscustomobject]@{Passed=$script:passed;BootTested=$false};Errors=@()} }
                    default { throw "Unexpected command $Name" }
                }
            }
        }
    }
    It 'binds execution to the exact plan and challenge, then verifies the returned plan without claiming Windows boot' {
        InModuleScope Recovery.Tui {
            [void](Invoke-RecoveryTuiConfirmedRestore $script:state $script:plan)
            $script:state.CurrentViewModel.Status | Should -Be 'SucceededWithWarnings'
            $script:state.CurrentViewModel.Lines -join ' ' | Should -Match 'verification passed.*boot must still be tested'
            Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter { $Name -eq 'restore.execute' -and $Parameters.Plan -eq $script:plan -and $Parameters.Challenge -eq $script:challenge -and $Parameters.ConfirmedPlanId -eq $script:plan.OperationId -and $Parameters.ConfirmationText -ceq 'RESTORE target-disk' }
            Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter { $Name -eq 'restore.verify' -and $Parameters.VerificationPlan -eq $script:verificationPlan }
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Windows partition: windows-partition.*W:' }
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'EFI partition: efi-partition.*S:' }
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Repository:.*repo-disk.*repo-partition' }
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'ProvisionBootFiles.*W:.*S:' }
            Should -Invoke Read-Host -Times 1 -Exactly
            $script:state.PSObject.Properties.Name | Should -Not -Contain 'Plan'
            $script:state.PSObject.Properties.Name | Should -Not -Contain 'Challenge'
        }
    }
    It 'cancels without mutation or verification for a non-affirmative answer' -ForEach @(@{Phrase=''},@{Phrase='n'},@{Phrase='RESTORE target-disk'},@{Phrase='no'}) {
        InModuleScope Recovery.Tui -Parameters @{Phrase=$Phrase} {
            param($Phrase)
            $script:phrase=$Phrase
            [void](Invoke-RecoveryTuiConfirmedRestore $script:state $script:plan)
            $script:state.CurrentViewModel.Status | Should -Be 'Cancelled'
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter { $Name -eq 'restore.execute' -or $Name -eq 'restore.verify' }
        }
    }
    It 'stops when confirmation preparation fails' {
        InModuleScope Recovery.Tui {
            $script:confirmationStatus='Failed'
            [void](Invoke-RecoveryTuiConfirmedRestore $script:state $script:plan)
            $script:state.CurrentViewModel.Status | Should -Be 'Failed'
            Should -Invoke Read-Host -Times 0
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter { $Name -eq 'restore.execute' }
        }
    }
    It 'rejects another operation challenge before prompting' {
        InModuleScope Recovery.Tui {
            $script:challenge.OperationId='other'
            [void](Invoke-RecoveryTuiConfirmedRestore $script:state $script:plan)
            $script:state.CurrentViewModel.Status | Should -Be 'Failed'
            Should -Invoke Read-Host -Times 0
        }
    }
    It 'does not verify after failed execution and warns about partial changes' {
        InModuleScope Recovery.Tui {
            $script:executionStatus='Failed'
            [void](Invoke-RecoveryTuiConfirmedRestore $script:state $script:plan)
            $script:state.CurrentViewModel.Status | Should -Be 'Failed'
            $script:state.CurrentViewModel.Lines -join ' ' | Should -Match 'partial changes may remain'
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter { $Name -eq 'restore.verify' }
        }
    }
    It 'stops on cancelled execution without trying verification' {
        InModuleScope Recovery.Tui {
            $script:executionStatus='Cancelled'
            [void](Invoke-RecoveryTuiConfirmedRestore $script:state $script:plan)
            $script:state.CurrentViewModel.Status | Should -Be 'Cancelled'
            $script:state.CurrentViewModel.Lines -join ' ' | Should -Match 'partial changes may remain'
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter { $Name -eq 'restore.verify' }
        }
    }
    It 'fails if execution omits its verification plan' {
        InModuleScope Recovery.Tui {
            $script:verificationPlan=$null
            [void](Invoke-RecoveryTuiConfirmedRestore $script:state $script:plan)
            $script:state.CurrentViewModel.Status | Should -Be 'Failed'
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter { $Name -eq 'restore.verify' }
        }
    }
    It 'reports verification failure' {
        InModuleScope Recovery.Tui {
            $script:passed=$false
            [void](Invoke-RecoveryTuiConfirmedRestore $script:state $script:plan)
            $script:state.CurrentViewModel.Status | Should -Be 'Failed'
            $script:state.CurrentViewModel.Status | Should -Be 'Failed'
        }
    }
    It 'retains selection failures in analytics without mutation' {
        InModuleScope Recovery.Tui {
            Mock Select-RecoveryTuiRepository { throw 'Repository unavailable during selection' }
            [void](Invoke-RecoveryTuiRestorePlan -State $script:state)
            $script:state.PlatformContext.RestoreHistory[-1].Status | Should -Be 'Failed'
            $script:state.PlatformContext.RestoreHistory[-1].Lines -join ' ' | Should -Match 'Repository unavailable'
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter { $Name -eq 'restore.execute' }
        }
    }

    It 'explains why each NTFS partition is not an eligible Windows target' {
        InModuleScope Recovery.Tui -Parameters @{Root=$TestDrive} {
            param($Root)
            $script:repoPath=Join-Path $Root 'RecoveryImages'
            $script:root=$Root
            $flags={ param($n,$style,$ro) [pscustomobject]@{DiskNumber=$n;StableId="d$n";FriendlyName="Disk $n";SizeBytes=10GB;PartitionStyle=$style;IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$ro;AddressableForMutation=$true;ProtectedReasons=@()} }
            $part={ param($d,$n,$id,$paths) [pscustomobject]@{DiskNumber=$d;PartitionNumber=$n;StableId=$id;PartitionRole='BasicData';FileSystem='NTFS';AccessPaths=$paths;IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$false;AddressableForMutation=$true;ProtectedReasons=@()} }
            $script:inventory=[pscustomobject]@{
                Disks=@((& $flags 0 'GPT' $false),(& $flags 1 'GPT' $true))
                Partitions=@((& $part 0 1 'repo' @($Root)),(& $part 0 2 'noletter' @('\\?\Volume{x}\')),(& $part 1 3 'readonly' @('\\?\Volume{y}\')))
            }
            Mock Select-RecoveryTuiRepository { [pscustomobject]@{RepositoryPath=$script:repoPath} }
            Mock Invoke-RecoveryCommand {
                switch ($Name) {
                    'images.catalog' { [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{RepositoryPath=$script:repoPath;RepositoryId='r';Entries=@([pscustomobject]@{State='Available';CaptureType='WindowsVolumeCapture';FriendlyName='Image';ImageSetId='i'})}} }
                    'storage.inventory' { [pscustomobject]@{Status='Succeeded';Data=$script:inventory} }
                    default { throw "Unexpected command $Name" }
                }
            }
            Mock Read-Host { '1' }

            [void](Invoke-RecoveryTuiRestorePlan -State $script:state)

            $lines=$script:state.PlatformContext.RestoreHistory[-1].Lines -join "`n"
            $script:state.PlatformContext.RestoreHistory[-1].Status | Should -Be 'Failed'
            $lines | Should -Match 'No empty Windows target is available'
            $lines | Should -Match 'Disk 0, partition 1 - holds the image repository'
            $lines | Should -Match 'Disk 0, partition 2 - needs exactly one drive letter'
            $lines | Should -Match 'Disk 1, partition 3 - not eligible: IsReadOnly is set'
            $lines | Should -Match 'Preparing an empty target'
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter { $Name -eq 'restore.simulate' }
        }
    }
    It 'tells the technician how to give an EFI partition a drive letter the platform can see' {
        InModuleScope Recovery.Tui -Parameters @{Root=$TestDrive} {
            param($Root)
            $script:repoPath=Join-Path $Root 'RecoveryImages'
            $script:winRoot=Join-Path $Root 'empty-windows'
            [void][IO.Directory]::CreateDirectory($script:winRoot)
            $disk={ param($n) [pscustomobject]@{DiskNumber=$n;StableId="d$n";FriendlyName="Disk $n";SizeBytes=10GB;PartitionStyle='GPT';IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$false;AddressableForMutation=$true;ProtectedReasons=@()} }
            $part={ param($d,$n,$id,$role,$fs,$paths) [pscustomobject]@{DiskNumber=$d;PartitionNumber=$n;StableId=$id;PartitionRole=$role;FileSystem=$fs;AccessPaths=$paths;SizeBytes=1GB;IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$false;AddressableForMutation=$true;ProtectedReasons=@()} }
            $script:inventory=[pscustomobject]@{
                Disks=@((& $disk 0),(& $disk 1))
                Partitions=@((& $part 0 1 'repo' 'BasicData' 'NTFS' @($Root)),(& $part 1 2 'win' 'BasicData' 'NTFS' @('placeholder')),(& $part 1 1 'efi' 'EfiSystem' 'FAT32' @('\\?\Volume{e}\')))
            }
            Mock Select-RecoveryTuiRepository { [pscustomobject]@{RepositoryPath=$script:repoPath} }
            Mock Get-RecoveryTuiRestorePartitionRoot { if ($Partition.StableId -eq 'win') { $script:winRoot } else { '' } }
            Mock Invoke-RecoveryCommand {
                switch ($Name) {
                    'images.catalog' { [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{RepositoryPath=$script:repoPath;RepositoryId='r';Entries=@([pscustomobject]@{State='Available';CaptureType='WindowsVolumeCapture';FriendlyName='Image';ImageSetId='i'})}} }
                    'storage.inventory' { [pscustomobject]@{Status='Succeeded';Data=$script:inventory} }
                    default { throw "Unexpected command $Name" }
                }
            }
            Mock Read-Host { '1' }

            [void](Invoke-RecoveryTuiRestorePlan -State $script:state)

            $lines=$script:state.PlatformContext.RestoreHistory[-1].Lines -join "`n"
            $lines | Should -Match 'No usable EFI partition'
            $lines | Should -Match 'Disk 1, EFI partition 1 - no single drive letter'
            $lines | Should -Match 'Add-PartitionAccessPath -DiskNumber 1 -PartitionNumber 1 -AccessPath S:\\'
            $lines | Should -Match 'assign letter'
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter { $Name -eq 'restore.simulate' }
        }
    }
    It 'shows when evidence from an earlier restore was kept' {
        InModuleScope Recovery.Tui {
            Mock Invoke-RecoveryCommand {
                switch ($Name) {
                    'operation.confirmation' { [pscustomobject]@{Status='Succeeded';Data=$script:challenge;Errors=@()} }
                    'restore.execute' { [pscustomobject]@{Status='SucceededWithWarnings';Data=[pscustomobject]@{EvidencePath='W:\evidence.json';VerificationPlan=$script:verificationPlan};Errors=@();Warnings=@('Offline image application completed but has not booted; run separate verification.','The image already contained evidence from an earlier operation; it was kept as restore-evidence.previous-x.json.')} }
                    'restore.verify' { [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{Passed=$true;BootTested=$false};Errors=@()} }
                    default { throw "Unexpected command $Name" }
                }
            }
            [void](Invoke-RecoveryTuiConfirmedRestore $script:state $script:plan)
            ($script:state.CurrentViewModel.Lines -join "`n") | Should -Match 'kept as restore-evidence\.previous-x\.json'
        }
    }
}
