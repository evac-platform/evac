#Requires -Version 5.1
Describe 'TUI restore with wipe or reformat' {
    BeforeAll { Import-Module (Join-Path $PSScriptRoot '../../src/Tui/Prime.Tui.psd1') -Force }
    BeforeEach {
        InModuleScope Prime.Tui {
            $script:calls = New-Object System.Collections.Generic.List[string]
            $script:answers = New-Object System.Collections.Generic.Queue[string]
            $script:failures = @{}
            $script:restorePlan = [pscustomobject]@{
                OperationType = 'RestoreOfflineWindows'; OperationId = '22222222-2222-2222-2222-222222222222'; ProviderId = 'microsoft.dism'
                Parameters = [pscustomobject]@{
                    Restore = [pscustomobject]@{ RequiredFreeBytes = 2GB; WorkRoot = 'work' }
                    Source = [pscustomobject]@{ CaptureType = 'WindowsVolumeCapture'; Sha256 = 'hash'; ImageSetId = 'set'; ImageIndex = 1; ImagePath = 'image.wim'; RepositoryPath = 'repo'; RepositoryDiskStableId = 'repo-disk'; RepositoryPartitionStableId = 'repo-part' }
                    Target = [pscustomobject]@{ DiskStableId = 'target-disk'; WindowsPartitionStableId = 'win'; WindowsRoot = 'W:\'; SystemPartitionStableId = 'efi'; SystemRoot = 'S:\' }
                }
                PlannedMutations = @([pscustomobject]@{ Sequence = 1; Action = 'ApplyImage'; Source = 'a'; Target = 'W:\' })
            }
            $script:disk = [pscustomobject]@{
                DiskNumber = 2; StableId = 'target-disk'; Description = 'Disk 2 Test Disk 100.0 GiB'; BusType = 'SATA'; PartitionStyle = 'GPT'
                SerialNumber = 'SN1'; SizeBytes = [UInt64]100GB; FriendlyName = 'Test Disk'
                Partitions = @([pscustomobject]@{ PartitionNumber = 1; SizeBytes = [UInt64]260MB; Role = 'EfiSystem'; FileSystem = 'FAT32'; Label = ''; Root = '' },
                    [pscustomobject]@{ PartitionNumber = 3; SizeBytes = [UInt64]99GB; Role = 'BasicData'; FileSystem = 'NTFS'; Label = 'Windows'; Root = 'W:\' })
                Snapshot = [pscustomobject]@{ StableId = 'target-disk' }
                DesiredLayout = [pscustomobject]@{ LayoutKind = 'SemanticDisk' }
            }
            $script:partition = [pscustomobject]@{ DiskNumber = 2; PartitionNumber = 3; StableId = 'win'; PartitionRole = 'BasicData'; FileSystem = 'NTFS'; SizeBytes = [UInt64]99GB; FileSystemLabel = 'Windows' }
            $script:efi = [pscustomobject]@{ DiskNumber = 2; PartitionNumber = 1; StableId = 'efi'; PartitionRole = 'EfiSystem'; FileSystem = 'FAT32'; SizeBytes = [UInt64]260MB }
            $script:catalog = [pscustomobject]@{ Data = [pscustomobject]@{ RepositoryId = [Guid]::NewGuid(); RepositoryPath = 'repo' } }
            $script:image = [pscustomobject]@{ ImageSetId = [Guid]::NewGuid(); FriendlyName = 'My image' }
            $script:repo = [pscustomobject]@{ StableId = 'repo-part' }
            $script:repoDisk = [pscustomobject]@{ StableId = 'repo-disk' }
            $script:state = New-PrimeTuiState -PlatformContext ([pscustomobject]@{ ContextVersion = '1.0'; SessionId = [Guid]::NewGuid() })
            Mock Write-Host {}
            Mock Read-Host { $script:answers.Dequeue() }
            Mock Get-ChildItem { 1..3 | ForEach-Object { [pscustomobject]@{ Name = "item$_" } } }
            Mock Invoke-PrimeCommand {
                $script:calls.Add($Name)
                if ($script:failures.ContainsKey($Name)) {
                    return [pscustomobject]@{ Status = 'Failed'; Errors = @([pscustomobject]@{ Message = $script:failures[$Name]; TechnicalDetails = '' }); Data = $null }
                }
                switch ($Name) {
                    'restore.inspect' { [pscustomobject]@{ Status = 'Succeeded'; Data = [pscustomobject]@{ Source = [pscustomobject]@{ Sha256 = 'abc123' }; Requirements = [pscustomobject]@{ NativeImageSizeBytes = [UInt64]10GB; RequiredFreeBytes = [UInt64]11GB } } } }
                    'restore.targets' { [pscustomobject]@{ Status = 'Succeeded'; Data = [pscustomobject]@{
                                Disks = @($script:disk)
                                ExcludedDisks = @([pscustomobject]@{ DiskNumber = 0; Description = 'Disk 0 Repo'; Reason = 'it holds the image repository' })
                                WindowsPartitions = @([pscustomobject]@{ Where = 'Disk 2, partition 3'; Disk = $script:disk; Partition = $script:partition; Root = 'W:\'
                                        EfiPartitions = @([pscustomobject]@{ Partition = $script:efi; Root = '' }) })
                                ExcludedPartitions = @() } } }
                    'layout.simulate' { [pscustomobject]@{ Status = 'Succeeded'; Data = [pscustomobject]@{ OperationId = '11111111-1111-1111-1111-111111111111'; OperationType = 'ReconstructGptDiskLayout'
                                Parameters = [pscustomobject]@{ UnallocatedBytes = [UInt64]1MB; PlannedPartitions = @(
                                        [pscustomobject]@{ Order = 1; Role = 'EFI'; SizeBytes = [UInt64]260MB; Filesystem = 'FAT32' },
                                        [pscustomobject]@{ Order = 3; Role = 'Windows'; SizeBytes = [UInt64]99GB; Filesystem = 'NTFS' }) } } } }
                    'restore.reformat.simulate' { [pscustomobject]@{ Status = 'Succeeded'; Data = [pscustomobject]@{ OperationId = '33333333-3333-3333-3333-333333333333'; OperationType = 'ReformatWindowsPartition' } } }
                    'operation.confirmation' {
                        $id = [string]$Parameters.Plan.OperationId
                        [pscustomobject]@{ Status = 'Succeeded'; Data = [pscustomobject]@{ OperationId = $id; PlanFingerprint = 'fingerprint'; RequiredPhrase = "ERASE-$id" } } }
                    'layout.execute' { [pscustomobject]@{ Status = 'SucceededWithWarnings'; Data = [pscustomobject]@{ VerificationPlan = 'layout-verification' } } }
                    'layout.verify' { [pscustomobject]@{ Status = 'Succeeded'; Data = [pscustomobject]@{ Passed = $true } } }
                    'restore.reformat.execute' { [pscustomobject]@{ Status = 'Succeeded'; Data = [pscustomobject]@{} } }
                    'storage.inventory' { [pscustomobject]@{ Status = 'Succeeded'; Data = [pscustomobject]@{ Disks = @($script:disk); Partitions = @($script:partition, $script:efi) } } }
                    'restore.target.access-paths' { [pscustomobject]@{ Status = 'Succeeded'; Data = [pscustomobject]@{ WindowsRoot = 'W:\'; SystemRoot = 'S:\'; Assigned = @() } } }
                    'restore.simulate' { [pscustomobject]@{ Status = 'Succeeded'; Data = $script:restorePlan } }
                    'restore.execute' { [pscustomobject]@{ Status = 'SucceededWithWarnings'; Warnings = @(); Data = [pscustomobject]@{ EvidencePath = 'W:\evidence.json'
                                VerificationPlan = [pscustomobject]@{ OperationType = 'VerifyOfflineVolumeRestore'; Parameters = [pscustomobject]@{ DeploymentOperationId = $script:restorePlan.OperationId; DeploymentPlanFingerprint = 'fingerprint' } } } } }
                    'restore.verify' { [pscustomobject]@{ Status = 'Succeeded'; Data = [pscustomobject]@{ Passed = $true; BootTested = $false } } }
                    default { throw "Unexpected command $Name" }
                }
            }
        }
    }
    It 'reviews missing EFI creation together with restore and retains the completion choice' -ForEach @(
        @{Answer='y';Runs=1;Action='Stay'},@{Answer='n';Runs=0;Action='Stay'},@{Answer='r';Runs=1;Action='Reboot'},@{Answer='S';Runs=1;Action='Shutdown'}
    ) {
        InModuleScope Prime.Tui -Parameters @{Answer=$Answer;Runs=$Runs;Action=$Action} {
            param($Answer,$Runs,$Action)
            $script:efiPlan=[pscustomobject]@{OperationId=[Guid]::NewGuid();Parameters=[pscustomobject]@{Target=[pscustomobject]@{EfiOffsetBytes=[UInt64]20GB}};PlannedMutations=@([pscustomobject]@{Action='CreateEfiPartition'})}
            Mock New-PrimeTuiEfiPlan { $script:efiPlan }
            Mock Invoke-PrimeTuiEfiPlanExecution { 'new-efi' }
            Mock Get-PrimeTuiPreparedTarget { [pscustomobject]@{Disk=$script:disk;Windows=$script:partition;WindowsRoot='W:\';Efi=$script:efi;EfiRoot='S:\'} }
            Mock New-PrimeTuiRestoreSimulation { $script:restorePlan }
            Mock Invoke-PrimeTuiConfirmedRestore { $State }
            $script:answers.Enqueue($Answer)
            $target=[pscustomobject]@{Disk=$script:disk;Partition=$script:partition;Root='W:\'}
            if ($Runs) {
                [void](Invoke-PrimeTuiMissingEfiRestore -State $script:state -Catalog $script:catalog -Image $script:image -Repo $script:repo -RepoDisk $script:repoDisk -Target $target)
            } else {
                { Invoke-PrimeTuiMissingEfiRestore -State $script:state -Catalog $script:catalog -Image $script:image -Repo $script:repo -RepoDisk $script:repoDisk -Target $target } | Should -Throw '*cancelled*'
            }
            Should -Invoke Invoke-PrimeTuiEfiPlanExecution -Times $Runs -Exactly
            Should -Invoke Invoke-PrimeTuiConfirmedRestore -Times $Runs -Exactly -ParameterFilter { $PreApproved -and $CompletionAction -eq $Action }
            Should -Invoke Read-Host -Times 1 -Exactly
            $script:calls | Should -Not -Contain 'layout.execute'
            $script:calls | Should -Not -Contain 'restore.reformat.execute'
        }
    }
    It 'creates a missing EFI after the approved Windows format without another confirmation' {
        InModuleScope Prime.Tui {
            Mock Invoke-PrimeCommand {
                $script:calls.Add($Name)
                [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{Disks=@();ExcludedDisks=@();WindowsPartitions=@([pscustomobject]@{Where='Disk 2, partition 3';Disk=$script:disk;Partition=$script:partition;Root='W:\';EfiPartitions=@()});ExcludedPartitions=@()}}
            } -ParameterFilter { $Name -eq 'restore.targets' }
            Mock New-PrimeTuiEfiPlan {
                [pscustomobject]@{OperationId=[Guid]::NewGuid();Parameters=[pscustomobject]@{Target=[pscustomobject]@{EfiOffsetBytes=[UInt64]20GB}};PlannedMutations=@([pscustomobject]@{Action='CreateEfiPartition'})}
            }
            Mock Invoke-PrimeTuiEfiPlanExecution { $script:calls.Add('efi.prepare');'new-efi' }
            Mock Get-PrimeTuiPreparedTarget { [pscustomobject]@{Disk=$script:disk;Windows=$script:partition;WindowsRoot='W:\';Efi=$script:efi;EfiRoot='S:\'} }
            $script:answers.Enqueue('1');$script:answers.Enqueue('y')
            [void](Invoke-PrimeTuiRestoreOverwrite -State $script:state -Mode Reformat -Catalog $script:catalog -Image $script:image -Repo $script:repo -RepoDisk $script:repoDisk)
            Should -Invoke New-PrimeTuiEfiPlan -Times 1 -ParameterFilter { $WindowsWillBeFormatted }
            Should -Invoke Invoke-PrimeTuiEfiPlanExecution -Times 1 -Exactly
            $script:calls.IndexOf('efi.prepare') | Should -BeGreaterThan $script:calls.IndexOf('restore.reformat.execute')
            Should -Invoke Read-Host -Times 2 -Exactly
            $script:state.CurrentViewModel.Status | Should -Be 'SucceededWithWarnings'
        }
    }

    It 'defaults to the option that erases nothing and understands the other choices' {
        InModuleScope Prime.Tui {
            foreach ($case in @(@('', 'Existing'), @('1', 'Existing'), @('2', 'Reformat'), @('3', 'Wipe'))) {
                $script:answers.Enqueue($case[0])
                Select-PrimeTuiRestoreMode | Should -Be $case[1]
            }
            $script:answers.Enqueue('q')
            { Select-PrimeTuiRestoreMode } | Should -Throw '*cancelled*'
            $script:answers.Enqueue('9')
            { Select-PrimeTuiRestoreMode } | Should -Throw '*Select option*'
        }
    }
    It 'wipes only after the image is verified and one approval, then restores without asking again' {
        InModuleScope Prime.Tui {
            $script:answers.Enqueue('1'); $script:answers.Enqueue('y')
            [void](Invoke-PrimeTuiRestoreOverwrite -State $script:state -Mode Wipe -Catalog $script:catalog -Image $script:image -Repo $script:repo -RepoDisk $script:repoDisk)

            $script:calls.ToArray() | Should -Be @(
                'restore.inspect', 'restore.targets', 'layout.simulate', 'operation.confirmation', 'restore.inspect', 'layout.execute', 'layout.verify',
                'storage.inventory', 'restore.target.access-paths', 'storage.inventory', 'restore.simulate', 'operation.confirmation',
                'restore.execute', 'restore.verify')
            Should -Invoke Read-Host -Times 2 -Exactly
            Should -Invoke Invoke-PrimeCommand -Times 1 -ParameterFilter { $Name -eq 'layout.execute' -and $Parameters.ConfirmationText -ceq 'ERASE-11111111-1111-1111-1111-111111111111' -and $Parameters.ConfirmedPlanId -eq '11111111-1111-1111-1111-111111111111' }
            $script:state.CurrentViewModel.Status | Should -Be 'SucceededWithWarnings'
            $script:state.CurrentViewModel.Lines -join ' ' | Should -Match 'verification passed'
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'EVERYTHING ON IT WILL BE ERASED.*Disk 2' }
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'Disk 0 Repo - it holds the image repository' }
        }
    }
    It 'passes reboot and shutdown through wipe or format without another confirmation' -ForEach @(
        @{Mode='Wipe';Choice='r';Action='Reboot'},@{Mode='Wipe';Choice='S';Action='Shutdown'},
        @{Mode='Reformat';Choice='r';Action='Reboot'},@{Mode='Reformat';Choice='S';Action='Shutdown'}
    ) {
        InModuleScope Prime.Tui -Parameters @{Mode=$Mode;Choice=$Choice;Action=$Action} {
            param($Mode,$Choice,$Action)
            $script:state.PlatformContext | Add-Member NoteProperty Environment ([pscustomobject]@{IsWinPE=$true})
            $script:answers.Enqueue('1')
            if($Mode -eq 'Reformat'){$script:answers.Enqueue('1')}
            $script:answers.Enqueue($Choice)
            [void](Invoke-PrimeTuiRestoreOverwrite -State $script:state -Mode $Mode -Catalog $script:catalog -Image $script:image -Repo $script:repo -RepoDisk $script:repoDisk)
            $script:state.ExitAction | Should -Be $Action
            $script:state.IsRunning | Should -BeFalse
            Should -Invoke Read-Host -Times $(if($Mode -eq 'Wipe'){2}else{3}) -Exactly
        }
    }
    It 'rechecks the reviewed image before either destructive preparation mode' -ForEach @(@{Mode='Wipe'},@{Mode='Reformat'}) {
        InModuleScope Prime.Tui -Parameters @{Mode=$Mode} {
            param($Mode)
            $script:inspectionCount=0
            Mock Invoke-PrimeCommand {
                $script:calls.Add($Name)
                $script:inspectionCount++
                $hash=if ($script:inspectionCount -eq 1) { 'before' } else { 'changed' }
                [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{Source=[pscustomobject]@{Sha256=$hash};Requirements=[pscustomobject]@{NativeImageSizeBytes=[UInt64]10GB;RequiredFreeBytes=[UInt64]11GB}}}
            } -ParameterFilter { $Name -eq 'restore.inspect' }
            $script:answers.Enqueue('1')
            if ($Mode -eq 'Reformat') { $script:answers.Enqueue('1') }
            $script:answers.Enqueue('y')
            { Invoke-PrimeTuiRestoreOverwrite -State $script:state -Mode $Mode -Catalog $script:catalog -Image $script:image -Repo $script:repo -RepoDisk $script:repoDisk } | Should -Throw '*changed after review*'
            $script:calls | Should -Not -Contain 'layout.execute'
            $script:calls | Should -Not -Contain 'restore.reformat.execute'
            $script:calls | Should -Not -Contain 'restore.execute'
        }
    }
    It 'erases nothing when the approval is declined' {
        InModuleScope Prime.Tui {
            $script:answers.Enqueue('1'); $script:answers.Enqueue('n')
            { Invoke-PrimeTuiRestoreOverwrite -State $script:state -Mode Wipe -Catalog $script:catalog -Image $script:image -Repo $script:repo -RepoDisk $script:repoDisk } |
                Should -Throw '*Nothing was erased*'
            $script:calls | Should -Not -Contain 'layout.execute'
            $script:calls | Should -Not -Contain 'restore.execute'
        }
    }
    It 'erases nothing and offers no disk when the image fails verification' {
        InModuleScope Prime.Tui {
            $script:failures['restore.inspect'] = 'Restore source SHA-256 mismatch.'
            { Invoke-PrimeTuiRestoreOverwrite -State $script:state -Mode Wipe -Catalog $script:catalog -Image $script:image -Repo $script:repo -RepoDisk $script:repoDisk } |
                Should -Throw '*did not pass verification, so nothing was erased*SHA-256 mismatch*'
            $script:calls.ToArray() | Should -Be @('restore.inspect')
        }
    }
    It 'explains why no disk can be wiped and plans nothing' {
        InModuleScope Prime.Tui {
            Mock Invoke-PrimeCommand {
                $script:calls.Add($Name)
                switch ($Name) {
                    'restore.inspect' { [pscustomobject]@{ Status = 'Succeeded'; Data = [pscustomobject]@{ Source = [pscustomobject]@{ Sha256 = 'a' }; Requirements = [pscustomobject]@{ NativeImageSizeBytes = [UInt64]10GB; RequiredFreeBytes = [UInt64]11GB } } } }
                    'restore.targets' { [pscustomobject]@{ Status = 'Succeeded'; Data = [pscustomobject]@{ Disks = @(); WindowsPartitions = @(); ExcludedPartitions = @()
                                ExcludedDisks = @([pscustomobject]@{ DiskNumber = 0; Description = 'Disk 0 Repo'; Reason = 'it holds the image repository' }, [pscustomobject]@{ DiskNumber = 1; Description = 'Disk 1 USB'; Reason = 'it looks like Ventoy boot media' }) } } }
                    default { throw "Unexpected command $Name" }
                }
            }
            { Invoke-PrimeTuiRestoreOverwrite -State $script:state -Mode Wipe -Catalog $script:catalog -Image $script:image -Repo $script:repo -RepoDisk $script:repoDisk } |
                Should -Throw '*No disk can be wiped*Disk 1 USB - it looks like Ventoy boot media*'
            $script:calls | Should -Not -Contain 'layout.simulate'
        }
    }
    It 'reports a failed erase without starting the restore' {
        InModuleScope Prime.Tui {
            $script:answers.Enqueue('1'); $script:answers.Enqueue('y')
            $script:failures['layout.execute'] = 'Clear-Disk failed'
            { Invoke-PrimeTuiRestoreOverwrite -State $script:state -Mode Wipe -Catalog $script:catalog -Image $script:image -Repo $script:repo -RepoDisk $script:repoDisk } |
                Should -Throw '*Erasing and rebuilding Disk 2 failed: Clear-Disk failed*partly changed*'
            $script:calls | Should -Not -Contain 'restore.simulate'
        }
    }
    It 'says plainly that the disk was erased when the restore cannot start afterwards' {
        InModuleScope Prime.Tui {
            $script:answers.Enqueue('1'); $script:answers.Enqueue('y')
            $script:failures['restore.simulate'] = 'Native WIM inspection failed'
            { Invoke-PrimeTuiRestoreOverwrite -State $script:state -Mode Wipe -Catalog $script:catalog -Image $script:image -Repo $script:repo -RepoDisk $script:repoDisk } |
                Should -Throw '*The disk was erased and rebuilt, but the restore did not start*Native WIM inspection failed*untouched in the repository*'
            $script:calls | Should -Not -Contain 'restore.execute'
        }
    }
    It 'formats the chosen partition after one approval, then restores' {
        InModuleScope Prime.Tui {
            $script:answers.Enqueue('1'); $script:answers.Enqueue('1'); $script:answers.Enqueue('y')
            [void](Invoke-PrimeTuiRestoreOverwrite -State $script:state -Mode Reformat -Catalog $script:catalog -Image $script:image -Repo $script:repo -RepoDisk $script:repoDisk)

            $script:calls.ToArray() | Should -Be @(
                'restore.inspect', 'restore.targets', 'restore.reformat.simulate', 'operation.confirmation', 'restore.inspect', 'restore.reformat.execute',
                'storage.inventory', 'restore.target.access-paths', 'storage.inventory', 'restore.simulate', 'operation.confirmation',
                'restore.execute', 'restore.verify')
            Should -Invoke Read-Host -Times 3 -Exactly
            Should -Invoke Invoke-PrimeCommand -Times 1 -ParameterFilter { $Name -eq 'restore.reformat.execute' -and $Parameters.ConfirmationText -ceq 'ERASE-33333333-3333-3333-3333-333333333333' }
            Should -Invoke Write-Host -ParameterFilter { $Object -match '3 item\(s\) will be erased|Disk 2, partition 3' }
            Should -Invoke Write-Host -ParameterFilter { $Object -match 'drive letter will be assigned' }
            $script:state.CurrentViewModel.Status | Should -Be 'SucceededWithWarnings'
        }
    }
    It 'formats nothing when the approval is declined' {
        InModuleScope Prime.Tui {
            $script:answers.Enqueue('1'); $script:answers.Enqueue('1'); $script:answers.Enqueue('n')
            { Invoke-PrimeTuiRestoreOverwrite -State $script:state -Mode Reformat -Catalog $script:catalog -Image $script:image -Repo $script:repo -RepoDisk $script:repoDisk } |
                Should -Throw '*Nothing was erased*'
            $script:calls | Should -Not -Contain 'restore.reformat.execute'
        }
    }
    It 'routes option 3 from the restore menu to the wipe flow with the repository bound' {
        InModuleScope Prime.Tui {
            $repoRoot = [IO.Path]::GetFullPath((Join-Path ([IO.Path]::GetTempPath()) 'EvacImages'))
            Mock Select-PrimeTuiRepository { [pscustomobject]@{ RepositoryPath = $repoRoot } }
            Mock Invoke-PrimeTuiRestoreOverwrite { $State }
            Mock Invoke-PrimeCommand {
                switch ($Name) {
                    'images.catalog' { [pscustomobject]@{ Status = 'Succeeded'; Data = [pscustomobject]@{ RepositoryPath = $repoRoot; RepositoryId = 'r'
                                Entries = @([pscustomobject]@{ State = 'Available'; CaptureType = 'WindowsVolumeCapture'; FriendlyName = 'Image'; ImageSetId = 'i' }) } } }
                    'storage.inventory' { [pscustomobject]@{ Status = 'Succeeded'; Data = [pscustomobject]@{
                                Disks = @([pscustomobject]@{ DiskNumber = 0; StableId = 'repo-disk' })
                                Partitions = @([pscustomobject]@{ DiskNumber = 0; StableId = 'repo-part'; AccessPaths = @([IO.Path]::GetPathRoot($repoRoot)) }) } } }
                    default { throw "Unexpected command $Name" }
                }
            }
            $script:answers.Enqueue('1'); $script:answers.Enqueue('3')

            [void](Invoke-PrimeTuiRestorePlan -State $script:state)

            $script:state.RestoreVerificationAttemptId | Should -Be ([Guid]::Empty)
            Should -Invoke Invoke-PrimeTuiRestoreOverwrite -Times 1 -Exactly -ParameterFilter {
                $Mode -eq 'Wipe' -and $Repo.StableId -eq 'repo-part' -and $RepoDisk.StableId -eq 'repo-disk' }
        }
    }
}
