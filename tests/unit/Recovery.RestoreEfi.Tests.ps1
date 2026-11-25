#Requires -Version 5.1
Describe 'Guarded missing EFI preparation' {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '../../src/Core/Confirmation/Recovery.Confirmation.psd1') -Force
        Import-Module (Join-Path $PSScriptRoot '../../src/Restore/Recovery.RestorePreparation.psd1') -Force
        function New-EfiFixtureDisk($Number,$Id) {
            [pscustomobject]@{DiskNumber=$Number;StableId=$Id;SizeBytes=[UInt64]20GB;PartitionStyle='GPT';IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$false;AddressableForMutation=$true;ProtectedReasons=@()}
        }
        function New-EfiFixturePartition($Disk,$Id,$Root) {
            [pscustomobject]@{DiskNumber=$Disk;PartitionNumber=1;StableId=$Id;OffsetBytes=[UInt64]1MB;SizeBytes=[UInt64]10GB;PartitionRole='BasicData';FileSystem='NTFS';AccessPaths=@($Root);IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$false;AddressableForMutation=$true;ProtectedReasons=@()}
        }
        function Invoke-EfiFixturePlan($Plan) {
            $challenge=New-RecoveryOperationConfirmationChallenge -OperationPlan $Plan
            Invoke-RecoveryRestoreEfiPreparation -Plan $Plan -Challenge $challenge -ConfirmedPlanId $Plan.OperationId -ConfirmationText $challenge.RequiredPhrase -Confirm:$false
        }
    }
    BeforeEach {
        $windows=Join-Path $TestDrive ([Guid]::NewGuid().ToString())
        [void][IO.Directory]::CreateDirectory($windows)
        $script:inventory=[pscustomobject]@{Disks=@((New-EfiFixtureDisk 7 'target'),(New-EfiFixtureDisk 9 'repo'));Partitions=@((New-EfiFixturePartition 7 'windows' $windows),(New-EfiFixturePartition 9 'repository' 'R:\'))}
        $script:efiId=[Guid]::NewGuid().ToString()
        $script:calls=New-Object 'Collections.Generic.List[string]'
        $script:minimum=[UInt64]1GB
        Mock Get-RecoveryStorageInventory -ModuleName Recovery.RestorePreparation { $script:inventory }
        Mock Get-RecoveryRestoreShrinkMinimumNative -ModuleName Recovery.RestorePreparation { $script:minimum }
        Mock Invoke-RecoveryRestoreWindowsShrinkNative -ModuleName Recovery.RestorePreparation {
            $script:calls.Add('shrink');$script:inventory.Partitions[0].SizeBytes=$SizeBytes
        }
        Mock Invoke-RecoveryRestoreEfiCreateNative -ModuleName Recovery.RestorePreparation {
            $script:calls.Add('create')
            $script:inventory.Partitions+= [pscustomobject]@{DiskNumber=$DiskNumber;PartitionNumber=2;StableId=$script:efiId;OffsetBytes=$OffsetBytes;SizeBytes=[UInt64]260MB;PartitionRole='EfiSystem';FileSystem='';AccessPaths=@();IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$false;AddressableForMutation=$true;ProtectedReasons=@()}
            [pscustomobject]@{DiskNumber=$DiskNumber;PartitionNumber=2;Guid=$script:efiId;Offset=$OffsetBytes;Size=[UInt64]260MB}
        }
        Mock Invoke-RecoveryRestoreNewEfiFormatNative -ModuleName Recovery.RestorePreparation {
            $script:calls.Add('format');$script:inventory.Partitions[-1].FileSystem='FAT32'
        }
        Mock Set-RecoveryRestoreTargetAccessPaths -ModuleName Recovery.RestorePreparation {
            $script:calls.Add('letters');[pscustomobject]@{WindowsRoot=$windows;SystemRoot='S:\'}
        }
        $arguments=@{TargetDiskStableId='target';TargetWindowsPartitionStableId='windows';WindowsRoot=$windows;RepositoryDiskStableId='repo';RepositoryPartitionStableId='repository';RequiredWindowsBytes=[UInt64]2GB;ImageSetId=[Guid]::NewGuid()}
    }
    It 'plans and creates EFI in existing unallocated space without shrinking or formatting an existing partition' {
        $plan=New-RecoveryRestoreEfiPlan @arguments
        $script:calls.Count | Should -Be 0
        $plan.PlannedMutations.Action | Should -Be @('CreateEfiPartition','FormatNewEfiFat32','AssignRestoreAccessPaths')
        $result=Invoke-EfiFixturePlan $plan
        $result.Status | Should -Be 'Succeeded'
        $result.Data.EfiStableId | Should -Be $script:efiId
        $script:calls.ToArray() | Should -Be @('create','format','letters')
        $script:inventory.Partitions[0].SizeBytes | Should -Be 10GB
    }
    It 'reviews and performs an empty Windows shrink when there is no free extent' {
        $script:inventory.Partitions[0].SizeBytes=[UInt64]20GB-2MB
        $plan=New-RecoveryRestoreEfiPlan @arguments
        $plan.PlannedMutations[0].Action | Should -Be 'ShrinkEmptyWindowsPartition'
        $plan.Parameters.Target.WindowsSizeBytes | Should -BeGreaterOrEqual $arguments.RequiredWindowsBytes
        (Invoke-EfiFixturePlan $plan).Status | Should -Be 'Succeeded'
        $script:calls.ToArray() | Should -Be @('shrink','create','format','letters')
    }
    It 'refuses insufficient restored-Windows capacity or unsupported shrinking before mutations' -ForEach @(@{Kind='Capacity'},@{Kind='Minimum'}) {
        $script:inventory.Partitions[0].SizeBytes=[UInt64]20GB-2MB
        if ($Kind -eq 'Capacity') { $arguments.RequiredWindowsBytes=[UInt64]20GB } else { $script:minimum=[UInt64]20GB }
        { New-RecoveryRestoreEfiPlan @arguments } | Should -Throw
        $script:calls.Count | Should -Be 0
    }
    It 'never creates a second EFI or reformats an existing incompatible one' {
        $efi=New-EfiFixturePartition 7 'existing-efi' 'S:\';$efi.PartitionRole='EfiSystem';$efi.FileSystem='NTFS';$efi.OffsetBytes=12GB
        $script:inventory.Partitions+=$efi
        { New-RecoveryRestoreEfiPlan @arguments } | Should -Throw '*already exists*'
        $script:calls.Count | Should -Be 0
    }
    It 'requires an empty Windows target even when a plan anticipated formatting first' {
        [IO.File]::WriteAllText((Join-Path $windows 'keep.txt'),'keep')
        { New-RecoveryRestoreEfiPlan @arguments } | Should -Throw '*empty*'
        $plan=New-RecoveryRestoreEfiPlan @arguments -WindowsWillBeFormatted
        { Invoke-EfiFixturePlan $plan } | Should -Throw '*empty*'
        $script:calls.Count | Should -Be 0
    }
    It 'rejects unsafe target flags and same-disk repository placement' -ForEach @(@{Kind='Protected'},@{Kind='Repository'}) {
        if ($Kind -eq 'Protected') { $script:inventory.Disks[0].IsSystem=$true }
        else { $script:inventory.Partitions[1].DiskNumber=7;$arguments.RepositoryDiskStableId='target' }
        { New-RecoveryRestoreEfiPlan @arguments } | Should -Throw
        $script:calls.Count | Should -Be 0
    }
    It 'rejects a changed geometry and inconsistent displayed mutations before writing' -ForEach @(@{Kind='Geometry'},@{Kind='Mutation'}) {
        $plan=New-RecoveryRestoreEfiPlan @arguments
        if ($Kind -eq 'Geometry') { $script:inventory.Partitions[0].OffsetBytes=2MB }
        else { $plan.PlannedMutations[0].OffsetBytes=1MB }
        { Invoke-EfiFixturePlan $plan } | Should -Throw
        $script:calls.Count | Should -Be 0
    }
    It 'does not create or resize anything without exact confirmation' {
        $plan=New-RecoveryRestoreEfiPlan @arguments
        $challenge=New-RecoveryOperationConfirmationChallenge $plan
        { Invoke-RecoveryRestoreEfiPreparation -Plan $plan -Challenge $challenge -ConfirmedPlanId $plan.OperationId -ConfirmationText 'yes' -Confirm:$false } | Should -Throw
        $script:calls.Count | Should -Be 0
    }
    It 'preserves partial preparation evidence and stops after a native failure' {
        $plan=New-RecoveryRestoreEfiPlan @arguments
        Mock Invoke-RecoveryRestoreNewEfiFormatNative -ModuleName Recovery.RestorePreparation { throw 'native format failed' }
        $result=Invoke-EfiFixturePlan $plan
        $result.Status | Should -Be 'Failed'
        $result.Errors[0].Message | Should -Match 'partly prepared'
        $result.Errors[0].TechnicalDetails | Should -Be 'native format failed'
        $script:calls.ToArray() | Should -Be @('create')
    }
}
