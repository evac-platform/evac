#Requires -Version 5.1
Describe 'Restore target preparation' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        foreach ($module in @('Core/Operations/Recovery.Core', 'Core/Confirmation/Recovery.Confirmation',
                'Layout/Recovery.LayoutPlanning', 'Restore/Recovery.RestorePreparation')) {
            Import-Module (Join-Path $root ('src/' + $module + '.psd1')) -Force
        }
        function New-TestDisk($Number, $Id, $Size = 100GB, $Style = 'GPT', $Name = 'Test Disk') {
            [pscustomobject]@{
                DiskNumber = $Number; StableId = $Id; FriendlyName = $Name; SizeBytes = [UInt64]$Size; PartitionStyle = $Style
                BusType = 'SATA'; SerialNumber = "serial-$Number"; IsBoot = $false; IsSystem = $false; IsOffline = $false
                IsReadOnly = $false; AddressableForMutation = $true; ProtectedReasons = @()
            }
        }
        function New-TestPartition($Disk, $Number, $Id, $Role, $Fs, $Size, $Offset, $Paths = @(), $Label = '') {
            [pscustomobject]@{
                DiskNumber = $Disk; PartitionNumber = $Number; StableId = $Id; PartitionRole = $Role; FileSystem = $Fs
                FileSystemLabel = $Label; SizeBytes = [UInt64]$Size; OffsetBytes = [UInt64]$Offset; Type = $Role
                AccessPaths = $Paths; IsBoot = $false; IsSystem = $false; IsOffline = $false; IsReadOnly = $false
                AddressableForMutation = $true; ProtectedReasons = @()
            }
        }
    }
    BeforeEach {
        $script:inventory = [pscustomobject]@{
            Disks = @(
                (New-TestDisk 0 'repo-disk' 500GB)
                (New-TestDisk 1 'ventoy-disk' 460GB 'MBR' 'USB SanDisk')
                (New-TestDisk 2 'target-disk' 100GB)
                (New-TestDisk 3 'tiny-disk' 8GB)
            )
            Partitions = @(
                (New-TestPartition 0 1 'repo-part' 'BasicData' 'NTFS' 400GB 1MB @('R:\'))
                (New-TestPartition 1 1 'ventoy-data' 'BasicData' 'exFAT' 360GB 1MB @('V:\') 'Ventoy')
                (New-TestPartition 1 2 'ventoy-efi' 'BasicData' 'FAT' 32MB 361GB @() 'VTOYEFI')
                (New-TestPartition 2 1 'target-efi' 'EfiSystem' 'FAT32' 260MB 1MB @('\\?\Volume{e}\'))
                (New-TestPartition 2 2 'target-msr' 'MicrosoftReserved' '' 16MB 262MB @())
                (New-TestPartition 2 3 'target-win' 'BasicData' 'NTFS' 99GB 300MB @('W:\') 'Windows')
            )
        }
        Mock -ModuleName Recovery.RestorePreparation Get-RecoveryStorageInventory { $script:inventory }
        Mock -ModuleName Recovery.RestorePreparation Invoke-RecoveryPartitionReformatNative {}
        Mock -ModuleName Recovery.RestorePreparation Invoke-RecoveryPartitionAccessPathAdd {}
    }

    It 'builds a wipe layout the real layout planner accepts' {
        $imageSet = [Guid]::NewGuid()
        $layout = New-RecoveryRestoreWipeLayoutDocument -ImageSetId $imageSet -DiskSizeBytes 100GB
        @($layout.Partitions.Role) | Should -Be @('EFI', 'MSR', 'Windows')
        $layout.Partitions[0].SizeBytes | Should -Be ([UInt64]260MB)
        $layout.Partitions[1].SizeBytes | Should -Be ([UInt64]16MB)
        ([UInt64]$layout.Partitions[2].SizeBytes % 1MB) | Should -Be 0
        $total = [UInt64]0; foreach ($p in $layout.Partitions) { $total += [UInt64]$p.SizeBytes }
        $total | Should -BeLessThan ([UInt64]100GB)

        $candidates = Get-RecoveryRestoreTargetCandidates -Inventory $script:inventory `
            -RepositoryDiskStableId 'repo-disk' -RepositoryPartitionStableId 'repo-part' -RequiredWindowsBytes 10GB -ImageSetId $imageSet
        $disk = @($candidates.Disks | Where-Object StableId -eq 'target-disk')[0]
        $plan = New-RecoveryBareMetalLayoutPlan -TargetDiskStableId 'target-disk' -TargetDiskSnapshot $disk.Snapshot `
            -ImageSetId $imageSet -DesiredLayout $disk.DesiredLayout `
            -ProviderId 'microsoft.storage'
        $plan.OperationType | Should -Be 'ReconstructGptDiskLayout'
        $plan.Parameters.RequiredConfirmation | Should -Be 'ERASE target-disk'
    }
    It 'lists a cleaned RAW disk and builds its guarded wipe plan without existing partitions' {
        $script:inventory.Disks[2].PartitionStyle = 'RAW'
        $script:inventory.Partitions = @($script:inventory.Partitions | Where-Object DiskNumber -ne 2)
        $imageSet = [Guid]::NewGuid()
        $result = Get-RecoveryRestoreTargetCandidates -Inventory $script:inventory `
            -RepositoryDiskStableId 'repo-disk' -RepositoryPartitionStableId 'repo-part' `
            -RequiredWindowsBytes 10GB -ImageSetId $imageSet
        $disk = @($result.Disks | Where-Object StableId -eq 'target-disk')
        $disk.Count | Should -Be 1
        @($disk[0].Partitions).Count | Should -Be 0
        @($disk[0].Snapshot.Partitions).Count | Should -Be 0
        $disk[0].Snapshot.PartitionStyle | Should -Be 'RAW'
        @($result.WindowsPartitions).Count | Should -Be 0
        @($result.ExcludedDisks.DiskNumber) | Should -Not -Contain 2
        $plan = New-RecoveryBareMetalLayoutPlan -TargetDiskStableId 'target-disk' `
            -TargetDiskSnapshot $disk[0].Snapshot -ImageSetId $imageSet `
            -DesiredLayout $disk[0].DesiredLayout -ProviderId 'microsoft.storage'
        $plan.OperationType | Should -Be 'ReconstructGptDiskLayout'
        $plan.Parameters.RequiredConfirmation | Should -Be 'ERASE target-disk'
        @($disk[0].DesiredLayout.Partitions.Role) | Should -Be @('EFI', 'MSR', 'Windows')
        Should -Invoke Invoke-RecoveryPartitionReformatNative -ModuleName Recovery.RestorePreparation -Times 0
    }
    It 'refuses a disk too small for the layout' {
        { New-RecoveryRestoreWipeLayoutDocument -ImageSetId ([Guid]::NewGuid()) -DiskSizeBytes 1GB } | Should -Throw '*too small*'
    }
    It 'lists only safe disks and says why every other disk was left out' {
        $script:inventory.Disks += (New-TestDisk 4 'boot-disk' 200GB); $script:inventory.Disks[4].IsBoot = $true
        $script:inventory.Disks += (New-TestDisk 5 'unknown-disk' 200GB); $script:inventory.Disks[5].IsOffline = $null
        $result = Get-RecoveryRestoreTargetCandidates -Inventory $script:inventory `
            -RepositoryDiskStableId 'repo-disk' -RepositoryPartitionStableId 'repo-part' -RequiredWindowsBytes 10GB -ImageSetId ([Guid]::NewGuid())
        @($result.Disks.StableId) | Should -Be @('target-disk')
        $reasons = @{}; foreach ($d in $result.ExcludedDisks) { $reasons[[string]$d.DiskNumber] = $d.Reason }
        $reasons['0'] | Should -Match 'holds the image repository'
        $reasons['1'] | Should -Match 'Ventoy boot media'
        $reasons['3'] | Should -Match 'too small'
        $reasons['4'] | Should -Match 'IsBoot is set'
        $reasons['5'] | Should -Match 'IsOffline is unknown'
        $disk = $result.Disks[0]
        @($disk.Partitions.Role) | Should -Be @('EfiSystem', 'MicrosoftReserved', 'BasicData')
        $disk.Partitions[2].Root | Should -Be 'W:\'
        $disk.Snapshot.Partitions.Count | Should -Be 3
    }
    It 'lists replaceable Windows partitions and the reason for each exclusion' {
        $script:inventory.Disks += (New-TestDisk 4 'mbr-disk' 100GB 'MBR')
        $script:inventory.Partitions += (New-TestPartition 4 1 'mbr-win' 'BasicData' 'NTFS' 50GB 1MB @('M:\'))
        $script:inventory.Disks += (New-TestDisk 5 'noefi-disk' 100GB)
        $script:inventory.Partitions += (New-TestPartition 5 1 'noefi-win' 'BasicData' 'NTFS' 50GB 1MB @('N:\'))
        $result = Get-RecoveryRestoreTargetCandidates -Inventory $script:inventory `
            -RepositoryDiskStableId 'repo-disk' -RepositoryPartitionStableId 'repo-part' -RequiredWindowsBytes 10GB -ImageSetId ([Guid]::NewGuid())
        @($result.WindowsPartitions.Partition.StableId) | Should -Be @('target-win','noefi-win')
        $result.WindowsPartitions[0].Root | Should -Be 'W:\'
        $result.WindowsPartitions[0].EfiPartitions[0].Root | Should -Be ''
        $text = ($result.ExcludedPartitions | ForEach-Object { $_.Where + ' ' + $_.Reason }) -join "`n"
        $text | Should -Match 'Disk 0, partition 1 holds the image repository|Disk 0, partition 1 it holds the image repository'
        $text | Should -Match 'Disk 4, partition 1 the disk is MBR'
        $result.WindowsPartitions[1].EfiNeedsCreation | Should -BeTrue
    }

    Context 'formatting one Windows partition' {
        BeforeEach {
            $script:imageSet = [Guid]::NewGuid()
            function Get-TestPlan { New-RecoveryWindowsPartitionReformatPlan -TargetDiskStableId 'target-disk' `
                    -TargetPartitionStableId 'target-win' -RepositoryDiskStableId 'repo-disk' `
                    -RepositoryPartitionStableId 'repo-part' -ImageSetId $script:imageSet -ProviderId 'microsoft.storage' }
            function Invoke-TestReformat($Plan) {
                $challenge = New-RecoveryOperationConfirmationChallenge -OperationPlan $Plan
                Invoke-RecoveryWindowsPartitionReformat -Plan $Plan -Challenge $challenge -ConfirmedPlanId $Plan.OperationId `
                    -ConfirmationText $challenge.RequiredPhrase -Confirm:$false
            }
        }
        It 'plans exactly one bound format and changes nothing' {
            $plan = Get-TestPlan
            $plan.OperationType | Should -Be 'ReformatWindowsPartition'
            $plan.Parameters.RequiredConfirmation | Should -Be 'ERASE target-win'
            @($plan.PlannedMutations).Count | Should -Be 1
            $plan.PlannedMutations[0].Action | Should -Be 'FormatExistingWindowsPartition'
            Should -Invoke Invoke-RecoveryPartitionReformatNative -ModuleName Recovery.RestorePreparation -Times 0
        }
        It 'rejects identities that are numbers or drive letters and the repository partition' {
            { New-RecoveryWindowsPartitionReformatPlan -TargetDiskStableId '2' -TargetPartitionStableId 'target-win' -RepositoryDiskStableId 'repo-disk' -RepositoryPartitionStableId 'repo-part' -ImageSetId $script:imageSet -ProviderId 'microsoft.storage' } | Should -Throw '*stable*'
            { New-RecoveryWindowsPartitionReformatPlan -TargetDiskStableId 'repo-disk' -TargetPartitionStableId 'repo-part' -RepositoryDiskStableId 'repo-disk' -RepositoryPartitionStableId 'repo-part' -ImageSetId $script:imageSet -ProviderId 'microsoft.storage' } | Should -Throw '*repository*'
        }
        It 'rejects unsafe, non-NTFS or non-GPT targets' -ForEach @(
            @{ Change = 'boot' } ; @{ Change = 'efi' } ; @{ Change = 'mbr' }
        ) {
            switch ($Change) {
                'boot' { $script:inventory.Disks[2].IsBoot = $true }
                'efi' { $script:inventory.Partitions[5].PartitionRole = 'EfiSystem' }
                'mbr' { $script:inventory.Disks[2].PartitionStyle = 'MBR' }
            }
            { Get-TestPlan } | Should -Throw
        }
        It 'formats only the confirmed partition after fresh revalidation' {
            $result = Invoke-TestReformat (Get-TestPlan)
            $result.Status | Should -Be 'Succeeded'
            $result.Data.Journal.State | Should -Be 'Completed'
            Should -Invoke Invoke-RecoveryPartitionReformatNative -ModuleName Recovery.RestorePreparation -Times 1 -Exactly `
                -ParameterFilter { $DiskNumber -eq 2 -and $PartitionNumber -eq 3 -and $PartitionStableId -eq 'target-win' -and $FileSystem -eq 'NTFS' }
        }
        It 'refuses a wrong confirmation phrase without formatting' {
            $plan = Get-TestPlan; $challenge = New-RecoveryOperationConfirmationChallenge -OperationPlan $plan
            { Invoke-RecoveryWindowsPartitionReformat -Plan $plan -Challenge $challenge -ConfirmedPlanId $plan.OperationId -ConfirmationText 'yes' -Confirm:$false } | Should -Throw
            Should -Invoke Invoke-RecoveryPartitionReformatNative -ModuleName Recovery.RestorePreparation -Times 0
        }
        It 'refuses when the partition changed or became the repository after review' -ForEach @(
            @{ Change = 'size' } ; @{ Change = 'repo' } ; @{ Change = 'flag' }
        ) {
            $plan = Get-TestPlan
            switch ($Change) {
                'size' { $script:inventory.Partitions[5].SizeBytes = [UInt64]50GB }
                'repo' { $plan.Parameters.RepositoryPartitionStableId = 'target-win' }
                'flag' { $script:inventory.Partitions[5].IsReadOnly = $true }
            }
            $challenge = New-RecoveryOperationConfirmationChallenge -OperationPlan $plan
            { Invoke-RecoveryWindowsPartitionReformat -Plan $plan -Challenge $challenge -ConfirmedPlanId $plan.OperationId -ConfirmationText $challenge.RequiredPhrase -Confirm:$false } | Should -Throw
            Should -Invoke Invoke-RecoveryPartitionReformatNative -ModuleName Recovery.RestorePreparation -Times 0
        }
        It 'reports a native failure as a failed result with a failed journal' {
            Mock -ModuleName Recovery.RestorePreparation Invoke-RecoveryPartitionReformatNative { throw 'format blew up' }
            $result = Invoke-TestReformat (Get-TestPlan)
            $result.Status | Should -Be 'Failed'
            $result.Data.Journal.State | Should -Be 'Failed'
            $result.Errors[0].TechnicalDetails | Should -Be 'format blew up'
        }
    }

    Context 'drive letters for the target partitions' {
        It 'gives a letterless EFI partition S: and keeps the Windows letter' {
            $script:calls = @()
            Mock -ModuleName Recovery.RestorePreparation Invoke-RecoveryPartitionAccessPathAdd {
                $script:calls += "$DiskNumber/$PartitionNumber/$AccessPath"
                $part = @($script:inventory.Partitions | Where-Object { $_.DiskNumber -eq $DiskNumber -and $_.PartitionNumber -eq $PartitionNumber })[0]
                $part.AccessPaths = @($AccessPath) + @($part.AccessPaths)
            }
            $result = Set-RecoveryRestoreTargetAccessPaths -DiskStableId 'target-disk' -WindowsPartitionStableId 'target-win' `
                -SystemPartitionStableId 'target-efi' -Confirm:$false
            $result.WindowsRoot | Should -Be 'W:\'
            $result.SystemRoot | Should -Not -BeNullOrEmpty
            @($result.Assigned).Count | Should -Be 1
            $script:calls.Count | Should -Be 1
            $script:calls[0] | Should -BeLike '2/1/?:\'
        }
        It 'does nothing when both partitions already have exactly one letter' {
            $script:inventory.Partitions[3].AccessPaths = @('S:\')
            $result = Set-RecoveryRestoreTargetAccessPaths -DiskStableId 'target-disk' -WindowsPartitionStableId 'target-win' `
                -SystemPartitionStableId 'target-efi' -Confirm:$false
            $result.SystemRoot | Should -Be 'S:\'
            @($result.Assigned).Count | Should -Be 0
            Should -Invoke Invoke-RecoveryPartitionAccessPathAdd -ModuleName Recovery.RestorePreparation -Times 0
        }
        It 'refuses ambiguous letters, unsafe disks and swapped partitions' -ForEach @(
            @{ Change = 'two' } ; @{ Change = 'boot' } ; @{ Change = 'swap' }
        ) {
            switch ($Change) {
                'two' { $script:inventory.Partitions[5].AccessPaths = @('W:\', 'Y:\') }
                'boot' { $script:inventory.Disks[2].IsBoot = $true }
                'swap' { }
            }
            $windowsId = if ($Change -eq 'swap') { 'target-efi' } else { 'target-win' }
            { Set-RecoveryRestoreTargetAccessPaths -DiskStableId 'target-disk' -WindowsPartitionStableId $windowsId `
                    -SystemPartitionStableId 'target-efi' -Confirm:$false } | Should -Throw
            Should -Invoke Invoke-RecoveryPartitionAccessPathAdd -ModuleName Recovery.RestorePreparation -Times 0
        }
        It 'fails if the platform still cannot see a drive letter afterwards' {
            { Set-RecoveryRestoreTargetAccessPaths -DiskStableId 'target-disk' -WindowsPartitionStableId 'target-win' `
                    -SystemPartitionStableId 'target-efi' -Confirm:$false } | Should -Throw '*no single drive letter*'
        }
    }
}
