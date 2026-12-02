#Requires -Version 5.1
Describe 'TUI guarded restore execution' {
    BeforeAll { Import-Module (Join-Path $PSScriptRoot '../../src/Tui/Prime.Tui.psd1') -Force }
    BeforeEach {
        InModuleScope Prime.Tui {
            $script:plan=[pscustomobject]@{
                OperationType='RestoreOfflineWindows';OperationId='22222222-2222-2222-2222-222222222222';ProviderId='microsoft.dism'
                Parameters=[pscustomobject]@{
                    Restore=[pscustomobject]@{RequiredFreeBytes=2GB;WorkRoot='R:\EvacEvidence\PrimeRestore\operation'}
                    Source=[pscustomobject]@{CaptureType='WindowsVolumeCapture';Sha256='hash';ImageSetId='image-set';ImageIndex=1;ImagePath='R:\image.wim';RepositoryPath='R:\EvacImages';RepositoryDiskStableId='repo-disk';RepositoryPartitionStableId='repo-partition'}
                    Target=[pscustomobject]@{DiskStableId='target-disk';WindowsPartitionStableId='windows-partition';WindowsRoot='W:\';SystemPartitionStableId='efi-partition';SystemRoot='S:\'}
                }
                PlannedMutations=@([pscustomobject]@{Sequence=1;Action='ApplyImage';Source='R:\image.wim';Target='W:\'},[pscustomobject]@{Sequence=2;Action='ProvisionBootFiles';Source='W:\';Target='S:\'})
            }
            $script:challenge=[pscustomobject]@{OperationId=$script:plan.OperationId;PlanFingerprint='fingerprint';RequiredPhrase='RESTORE target-disk';Warnings=@('Empty target required')}
            $script:phrase='y';$script:confirmationStatus='Succeeded';$script:executionStatus='SucceededWithWarnings';$script:verificationStatus='Succeeded';$script:passed=$true
            $script:verificationPlan=[pscustomobject]@{OperationId='verify';OperationType='VerifyOfflineVolumeRestore';Parameters=[pscustomobject]@{DeploymentOperationId=$script:plan.OperationId;DeploymentPlanFingerprint='fingerprint'}}
            $script:state=New-PrimeTuiState -PlatformContext ([pscustomobject]@{ContextVersion='1.0';SessionId=[Guid]::NewGuid()})
            Mock Write-Host {}
            Mock Read-Host { $script:phrase }
            Mock Invoke-PrimeCommand {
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
        InModuleScope Prime.Tui {
            [void](Invoke-PrimeTuiConfirmedRestore $script:state $script:plan)
            $script:state.CurrentViewModel.Status | Should -Be 'SucceededWithWarnings'
            $script:state.CurrentViewModel.Lines -join ' ' | Should -Match 'verification passed.*boot must still be tested'
            Should -Invoke Invoke-PrimeCommand -Times 1 -ParameterFilter { $Name -eq 'restore.execute' -and $Parameters.Plan -eq $script:plan -and $Parameters.Challenge -eq $script:challenge -and $Parameters.ConfirmedPlanId -eq $script:plan.OperationId -and $Parameters.ConfirmationText -ceq 'RESTORE target-disk' }
            Should -Invoke Invoke-PrimeCommand -Times 1 -ParameterFilter { $Name -eq 'restore.verify' -and $Parameters.VerificationPlan -eq $script:verificationPlan }
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Windows partition: windows-partition.*W:' }
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'EFI partition: efi-partition.*S:' }
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Repository:.*repo-disk.*repo-partition' }
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'ProvisionBootFiles.*W:.*S:' }
            Should -Invoke Read-Host -Times 1 -Exactly
            $script:state.PSObject.Properties.Name | Should -Not -Contain 'Plan'
            $script:state.PSObject.Properties.Name | Should -Not -Contain 'Challenge'
        }
    }
    It 'queues the selected power action only after the separate WIM verification' -ForEach @(@{Answer='r';Action='Reboot'},@{Answer='S';Action='Shutdown'}) {
        InModuleScope Prime.Tui -Parameters @{Answer=$Answer;Action=$Action} {
            param($Answer,$Action)
            $script:phrase=$Answer
            $script:state.PlatformContext | Add-Member NoteProperty Environment ([pscustomobject]@{IsWinPE=$true})
            [void](Invoke-PrimeTuiConfirmedRestore $script:state $script:plan)
            $script:state.ExitAction | Should -Be $Action
            $script:state.IsRunning | Should -BeFalse
            Should -Invoke Invoke-PrimeCommand -Times 1 -Exactly -ParameterFilter {$Name -eq 'restore.verify'}
            Should -Invoke Read-Host -Times 1 -Exactly
        }
    }
    It 'stays in recovery when execution or verification fails with reboot selected' -ForEach @(
        @{Execution='Failed';Verification='Succeeded';Passed=$true},@{Execution='Cancelled';Verification='Succeeded';Passed=$true},
        @{Execution='Succeeded';Verification='Failed';Passed=$true},@{Execution='Succeeded';Verification='Succeeded';Passed=$false},
        @{Execution='Succeeded';Verification='Succeeded';Passed='true'}
    ) {
        InModuleScope Prime.Tui -Parameters @{Execution=$Execution;Verification=$Verification;Passed=$Passed} {
            param($Execution,$Verification,$Passed)
            $script:phrase='R';$script:executionStatus=$Execution;$script:verificationStatus=$Verification;$script:passed=$Passed
            $script:state.PlatformContext | Add-Member NoteProperty Environment ([pscustomobject]@{IsWinPE=$true})
            [void](Invoke-PrimeTuiConfirmedRestore $script:state $script:plan)
            $script:state.IsRunning | Should -BeTrue
            $script:state.ExitAction | Should -BeNullOrEmpty
        }
    }
    It 'cancels without mutation or verification for a non-affirmative answer' -ForEach @(@{Phrase=''},@{Phrase='n'},@{Phrase='RESTORE target-disk'},@{Phrase='no'}) {
        InModuleScope Prime.Tui -Parameters @{Phrase=$Phrase} {
            param($Phrase)
            $script:phrase=$Phrase
            [void](Invoke-PrimeTuiConfirmedRestore $script:state $script:plan)
            $script:state.CurrentViewModel.Status | Should -Be 'Cancelled'
            Should -Invoke Invoke-PrimeCommand -Times 0 -ParameterFilter { $Name -eq 'restore.execute' -or $Name -eq 'restore.verify' }
        }
    }
    It 'stops when confirmation preparation fails' {
        InModuleScope Prime.Tui {
            $script:confirmationStatus='Failed'
            [void](Invoke-PrimeTuiConfirmedRestore $script:state $script:plan)
            $script:state.CurrentViewModel.Status | Should -Be 'Failed'
            Should -Invoke Read-Host -Times 0
            Should -Invoke Invoke-PrimeCommand -Times 0 -ParameterFilter { $Name -eq 'restore.execute' }
        }
    }
    It 'rejects another operation challenge before prompting' {
        InModuleScope Prime.Tui {
            $script:challenge.OperationId='other'
            [void](Invoke-PrimeTuiConfirmedRestore $script:state $script:plan)
            $script:state.CurrentViewModel.Status | Should -Be 'Failed'
            Should -Invoke Read-Host -Times 0
        }
    }
    It 'does not verify after failed execution and warns about partial changes' {
        InModuleScope Prime.Tui {
            $script:executionStatus='Failed'
            [void](Invoke-PrimeTuiConfirmedRestore $script:state $script:plan)
            $script:state.CurrentViewModel.Status | Should -Be 'Failed'
            $script:state.CurrentViewModel.Lines -join ' ' | Should -Match 'partial changes may remain'
            Should -Invoke Invoke-PrimeCommand -Times 0 -ParameterFilter { $Name -eq 'restore.verify' }
        }
    }
    It 'stops on cancelled execution without trying verification' {
        InModuleScope Prime.Tui {
            $script:executionStatus='Cancelled'
            [void](Invoke-PrimeTuiConfirmedRestore $script:state $script:plan)
            $script:state.CurrentViewModel.Status | Should -Be 'Cancelled'
            $script:state.CurrentViewModel.Lines -join ' ' | Should -Match 'partial changes may remain'
            Should -Invoke Invoke-PrimeCommand -Times 0 -ParameterFilter { $Name -eq 'restore.verify' }
        }
    }
    It 'fails if execution omits its verification plan' {
        InModuleScope Prime.Tui {
            $script:verificationPlan=$null
            [void](Invoke-PrimeTuiConfirmedRestore $script:state $script:plan)
            $script:state.CurrentViewModel.Status | Should -Be 'Failed'
            Should -Invoke Invoke-PrimeCommand -Times 0 -ParameterFilter { $Name -eq 'restore.verify' }
        }
    }
    It 'reports verification failure' {
        InModuleScope Prime.Tui {
            $script:passed=$false
            [void](Invoke-PrimeTuiConfirmedRestore $script:state $script:plan)
            $script:state.CurrentViewModel.Status | Should -Be 'Failed'
            $script:state.CurrentViewModel.Status | Should -Be 'Failed'
        }
    }
    It 'retains selection failures in analytics without mutation' {
        InModuleScope Prime.Tui {
            Mock Select-PrimeTuiRepository { throw 'Repository unavailable during selection' }
            [void](Invoke-PrimeTuiRestorePlan -State $script:state)
            $script:state.PlatformContext.RestoreHistory[-1].Status | Should -Be 'Failed'
            $script:state.PlatformContext.RestoreHistory[-1].Lines -join ' ' | Should -Match 'Repository unavailable'
            Should -Invoke Invoke-PrimeCommand -Times 0 -ParameterFilter { $Name -eq 'restore.execute' }
        }
    }

    It 'explains why each NTFS partition is not an eligible Windows target' {
        InModuleScope Prime.Tui -Parameters @{Root=$TestDrive} {
            param($Root)
            $script:repoPath=Join-Path $Root 'EvacImages'
            $script:root=$Root
            $flags={ param($n,$style,$ro) [pscustomobject]@{DiskNumber=$n;StableId="d$n";FriendlyName="Disk $n";SizeBytes=10GB;PartitionStyle=$style;IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$ro;AddressableForMutation=$true;ProtectedReasons=@()} }
            $part={ param($d,$n,$id,$paths) [pscustomobject]@{DiskNumber=$d;PartitionNumber=$n;StableId=$id;PartitionRole='BasicData';FileSystem='NTFS';AccessPaths=$paths;IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$false;AddressableForMutation=$true;ProtectedReasons=@()} }
            $script:inventory=[pscustomobject]@{
                Disks=@((& $flags 0 'GPT' $false),(& $flags 1 'GPT' $true))
                Partitions=@((& $part 0 1 'repo' @($Root)),(& $part 0 2 'noletter' @('\\?\Volume{x}\')),(& $part 1 3 'readonly' @('\\?\Volume{y}\')))
            }
            Mock Select-PrimeTuiRepository { [pscustomobject]@{RepositoryPath=$script:repoPath} }
            Mock Invoke-PrimeCommand {
                switch ($Name) {
                    'images.catalog' { [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{RepositoryPath=$script:repoPath;RepositoryId='r';Entries=@([pscustomobject]@{State='Available';CaptureType='WindowsVolumeCapture';FriendlyName='Image';ImageSetId='i'})}} }
                    'storage.inventory' { [pscustomobject]@{Status='Succeeded';Data=$script:inventory} }
                    default { throw "Unexpected command $Name" }
                }
            }
            Mock Read-Host { '1' }

            [void](Invoke-PrimeTuiRestorePlan -State $script:state)

            $lines=$script:state.PlatformContext.RestoreHistory[-1].Lines -join "`n"
            $script:state.PlatformContext.RestoreHistory[-1].Status | Should -Be 'Failed'
            $lines | Should -Match 'No empty Windows target is available'
            $lines | Should -Match 'Disk 0, partition 1 - holds the image repository'
            $lines | Should -Match 'Disk 0, partition 2 - needs exactly one drive letter'
            $lines | Should -Match 'Disk 1, partition 3 - not eligible: IsReadOnly is set'
            $lines | Should -Match 'Preparing an empty target'
            Should -Invoke Invoke-PrimeCommand -Times 0 -ParameterFilter { $Name -eq 'restore.simulate' }
        }
    }
    It 'handles unlettered EFI selection without wiping or automatic target selection: <Scenario>' -ForEach @(
        @{Scenario='Selected'}, @{Scenario='Cancelled'}, @{Scenario='AssignmentFailed'}, @{Scenario='Missing'}, @{Scenario='Unsafe'}
    ) {
        InModuleScope Prime.Tui -Parameters @{Root=$TestDrive;Scenario=$Scenario} {
            param($Root,$Scenario)
            $script:efiScenario=$Scenario
            $script:repoPath=Join-Path $Root 'EvacImages'
            $script:winRoot=Join-Path $Root 'empty-windows'
            [void][IO.Directory]::CreateDirectory($script:winRoot)
            $disk={ param($n) [pscustomobject]@{DiskNumber=$n;StableId="d$n";FriendlyName="Disk $n";SizeBytes=10GB;PartitionStyle='GPT';IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$false;AddressableForMutation=$true;ProtectedReasons=@()} }
            $part={ param($d,$n,$id,$role,$fs,$paths) [pscustomobject]@{DiskNumber=$d;PartitionNumber=$n;StableId=$id;PartitionRole=$role;FileSystem=$fs;AccessPaths=$paths;SizeBytes=1GB;IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$false;AddressableForMutation=$true;ProtectedReasons=@()} }
            $script:inventory=[pscustomobject]@{
                Disks=@((& $disk 0),(& $disk 1))
                Partitions=@((& $part 0 1 'repo' 'BasicData' 'NTFS' @($Root)),(& $part 1 2 'win' 'BasicData' 'NTFS' @('placeholder')),(& $part 1 1 'efi' 'EfiSystem' 'FAT32' @('\\?\Volume{e}\')))
            }
            if ($Scenario -eq 'Missing') { $script:inventory.Partitions=@($script:inventory.Partitions | Where-Object StableId -ne 'efi') }
            if ($Scenario -eq 'Unsafe') { $script:inventory.Partitions[2].IsReadOnly=$true }
            Mock Select-PrimeTuiRepository { [pscustomobject]@{RepositoryPath=$script:repoPath} }
            Mock Get-PrimeTuiRestorePartitionRoot { if ($Partition.StableId -eq 'win') { $script:winRoot } else { '' } }
            Mock Get-PrimeTuiPreparedTarget {
                if ($script:efiScenario -eq 'AssignmentFailed') { throw 'Drive letter assignment failed' }
                [pscustomobject]@{Disk=$script:inventory.Disks[1];Windows=$script:inventory.Partitions[1];WindowsRoot=$script:winRoot;Efi=$script:inventory.Partitions[2];EfiRoot='S:\'}
            }
            Mock New-PrimeTuiRestoreSimulation { $script:plan }
            Mock Invoke-PrimeTuiConfirmedRestore { $State }
            Mock Invoke-PrimeTuiMissingEfiRestore { $State }
            Mock Invoke-PrimeCommand {
                switch ($Name) {
                    'images.catalog' { [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{RepositoryPath=$script:repoPath;RepositoryId='r';Entries=@([pscustomobject]@{State='Available';CaptureType='WindowsVolumeCapture';FriendlyName='Image';ImageSetId='i'})}} }
                    'storage.inventory' { [pscustomobject]@{Status='Succeeded';Data=$script:inventory} }
                    default { throw "Unexpected command $Name" }
                }
            }
            Mock Read-Host { if ($Prompt -like 'EFI partition number*' -and $script:efiScenario -eq 'Cancelled') { return '' }; '1' }

            [void](Invoke-PrimeTuiRestorePlan -State $script:state)

            if ($Scenario -eq 'Missing') {
                Should -Invoke Invoke-PrimeTuiMissingEfiRestore -Times 1 -Exactly -ParameterFilter { $Target.Disk.StableId -eq 'd1' -and $Target.Partition.StableId -eq 'win' }
                Should -Invoke Get-PrimeTuiPreparedTarget -Times 0
                return
            }
            if ($Scenario -in @('Cancelled','Missing','Unsafe')) {
                Should -Invoke Get-PrimeTuiPreparedTarget -Times 0
                Should -Invoke New-PrimeTuiRestoreSimulation -Times 0
                Should -Invoke Invoke-PrimeTuiConfirmedRestore -Times 0
                if ($Scenario -eq 'Cancelled') { $script:state.CurrentViewModel.Status | Should -Be 'Cancelled' }
                else { $script:state.CurrentViewModel.Lines -join ' ' | Should -Match 'No usable EFI partition' }
                return
            }
            Should -Invoke Write-Host -Times 1 -ParameterFilter { $Object -match 'EFI partition 1, drive letter will be assigned automatically' }
            Should -Invoke Get-PrimeTuiPreparedTarget -Times 1 -Exactly -ParameterFilter {
                $DiskStableId -eq 'd1' -and $WindowsPartitionStableId -eq 'win' -and $EfiPartitionStableId -eq 'efi'
            }
            if ($Scenario -eq 'AssignmentFailed') {
                $script:state.CurrentViewModel.Lines -join ' ' | Should -Match 'Drive letter assignment failed'
                Should -Invoke New-PrimeTuiRestoreSimulation -Times 0
                Should -Invoke Invoke-PrimeTuiConfirmedRestore -Times 0
                return
            }
            Should -Invoke New-PrimeTuiRestoreSimulation -Times 1 -ParameterFilter { $EfiRoot -eq 'S:\' -and $WindowsRoot -eq $script:winRoot }
            Should -Invoke Invoke-PrimeTuiConfirmedRestore -Times 1
            Should -Invoke Invoke-PrimeCommand -Times 0 -ParameterFilter { $Name -in @('layout.execute','restore.reformat.execute') }
        }
    }
    It 'shows when evidence from an earlier restore was kept' {
        InModuleScope Prime.Tui {
            Mock Invoke-PrimeCommand {
                switch ($Name) {
                    'operation.confirmation' { [pscustomobject]@{Status='Succeeded';Data=$script:challenge;Errors=@()} }
                    'restore.execute' { [pscustomobject]@{Status='SucceededWithWarnings';Data=[pscustomobject]@{EvidencePath='W:\evidence.json';VerificationPlan=$script:verificationPlan};Errors=@();Warnings=@('Offline image application completed but has not booted; run separate verification.','The image already contained evidence from an earlier operation; it was kept as restore-evidence.previous-x.json.')} }
                    'restore.verify' { [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{Passed=$true;BootTested=$false};Errors=@()} }
                    default { throw "Unexpected command $Name" }
                }
            }
            [void](Invoke-PrimeTuiConfirmedRestore $script:state $script:plan)
            ($script:state.CurrentViewModel.Lines -join "`n") | Should -Match 'kept as restore-evidence\.previous-x\.json'
        }
    }
}
