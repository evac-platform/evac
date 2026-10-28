#Requires -Version 5.1
Describe 'Read-only machine capture assessment' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/MachineRecovery/Recovery.MachineAssessment.psd1') -Force
        function New-MachinePartition($Number, $Role, $Offset, $Size, $Fs, $Path) {
            $types = @{
                EFI='c12a7328-f81f-11d2-ba4b-00a0c93ec93b'
                MSR='e3c9e316-0b5c-4db8-817d-f92df00215ae'
                Windows='ebd0a0a2-b9e5-4433-87c0-68b6b72699c7'
                WinRE='de94bba4-06d1-4d40-a16a-bfd50179d6ac'
            }
            [pscustomobject]@{
                StableId=('00000000-0000-0000-0000-{0:d12}' -f $Number)
                IdentityIsNative=$true; DiskNumber=4; PartitionNumber=$Number
                GptType=$types[$Role]; OffsetBytes=[UInt64]$Offset; SizeBytes=[UInt64]$Size
                FileSystem=$Fs; AccessPaths=@($Path | Where-Object { $_ })
                IsBoot=$false; IsSystem=$false; IsOffline=$false; IsReadOnly=$false
                IsHidden=($Role -eq 'WinRE'); NoDefaultDriveLetter=($Role -eq 'WinRE')
                SizeRemainingBytes=[UInt64]($Size / 2); ProtectedReasons=@()
                BitLockerAssessment=[pscustomobject]@{Status='NotEncrypted'}
            }
        }
        function Invoke-MachineAssessment {
            Get-RecoveryMachineCaptureAssessment -Inventory $script:inventory `
                -WindowsInstallations $script:installations -SourceDiskStableId 'machine-source' `
                -WindowsPartitionStableId $script:windowsId
        }
    }
    BeforeEach {
        $script:inventory = [pscustomobject]@{
            Disks=@([pscustomobject]@{
                StableId='machine-source'; DiskNumber=4; SizeBytes=[UInt64]80GB
                PartitionStyle='GPT'; BusType='NVMe'; LogicalSectorSize=512; PhysicalSectorSize=4096
                IsBoot=$false; IsSystem=$false; IsOffline=$false; ProtectedReasons=@()
            })
            Partitions=@(
                (New-MachinePartition 1 EFI 1MB 260MB FAT32 'E:\')
                (New-MachinePartition 2 MSR 261MB 16MB '' '')
                (New-MachinePartition 3 Windows 277MB 70GB NTFS 'W:\')
                (New-MachinePartition 4 WinRE 72GB 1GB NTFS 'T:\')
            )
        }
        $script:windowsId=$script:inventory.Partitions[2].StableId
        $script:installations=@([pscustomobject]@{
            PartitionStableId=$script:windowsId; DiskStableId='machine-source'; RootPath='W:\'
            IsAccessible=$true; WindowsPresence='Confirmed'; HasSoftwareHive=$true
        })
    }
    It 'accounts for every partition and distinguishes content from reserved reconstruction' {
        $before=$script:inventory | ConvertTo-Json -Depth 12 -Compress
        $result=Invoke-MachineAssessment
        $result.SchemaId | Should -Be 'winpe-recovery.machine-capture-assessment'
        $result.SourceLayoutSupported | Should -BeTrue
        @($result.Blockers).Count | Should -Be 0
        @($result.Partitions.Role) | Should -Be @('EFI','MSR','Windows','WinRE')
        @($result.Partitions | Where-Object ContentAction -eq CapturePartitionContents).Count | Should -Be 3
        $result.Partitions[1].ContentAction | Should -Be 'RecreateReservedPartition'
        $result.Partitions[3].IsHidden | Should -BeTrue
        $result.Partitions[3].NoDefaultDriveLetter | Should -BeTrue
        $result.Partitions[3].OffsetBytes | Should -Be ([UInt64]72GB)
        $result.ReadyForCapture | Should -BeFalse
        $result.AuthorizesMutation | Should -BeFalse
        $result.ExecutionSupported | Should -BeFalse
        $result.BootQualified | Should -BeFalse
        $result.RequiredNextSteps.Count | Should -Be 7
        ($script:inventory | ConvertTo-Json -Depth 12 -Compress) | Should -Be $before
    }
    It 'detaches nested results from caller storage snapshots' {
        $result=Invoke-MachineAssessment
        $result.Partitions[0].AccessPaths[0]='changed'
        $result.Partitions[0].Role='changed'
        $script:inventory.Partitions[0].AccessPaths[0] | Should -Be 'E:\'
        (Invoke-MachineAssessment).Partitions[0].Role | Should -Be 'EFI'
    }
    It 'estimates all content together without assuming compression savings' {
        $result=Invoke-MachineAssessment
        [UInt64]$sum=0
        foreach($part in $result.Partitions) { $sum += $part.EstimatedCaptureBytes }
        $result.EstimatedCaptureBytes | Should -Be $sum
        $result.EstimatedCaptureBytes | Should -BeGreaterThan ([UInt64]35GB)
        $result.Partitions[1].EstimatedCaptureBytes | Should -Be 0
    }
    It 'uses partition capacity when free-space information is missing or invalid' -ForEach @(
        @{Remaining=$null}, @{Remaining=-1}, @{Remaining=[UInt64]90GB}
    ) {
        $script:inventory.Partitions[2].SizeRemainingBytes=$Remaining
        $result=Invoke-MachineAssessment
        $result.Partitions[2].EstimateBasis | Should -Be 'PartitionCapacityFallback'
        $result.Partitions[2].EstimatedCaptureBytes | Should -BeGreaterThan ([UInt64]70GB)
    }
    It 'permits a source without WinRE but records no recovery content for it' {
        $script:inventory.Partitions=@($script:inventory.Partitions | Select-Object -First 3)
        $result=Invoke-MachineAssessment
        $result.SourceLayoutSupported | Should -BeTrue
        @($result.Partitions | Where-Object Role -eq WinRE).Count | Should -Be 0
    }
    It 'never infers the selected Windows partition from its label or order' {
        $script:inventory.Partitions[2].GptType='de94bba4-06d1-4d40-a16a-bfd50179d6ac'
        $result=Invoke-MachineAssessment
        $result.SourceLayoutSupported | Should -BeFalse
        $result.Blockers.Code | Should -Contain 'UnsupportedRoleCount'
    }
    It 'rejects missing and ambiguous disk bindings' {
        $script:inventory.Disks += $script:inventory.Disks[0].PSObject.Copy()
        { Invoke-MachineAssessment } | Should -Throw '*identity*ambiguous*'
    }
    It 'rejects ambiguous native disk-number mapping' {
        $other=$script:inventory.Disks[0].PSObject.Copy(); $other.StableId='different-id'
        $script:inventory.Disks += $other
        { Invoke-MachineAssessment } | Should -Throw '*disk number*uniquely*'
    }
    It 'accepts a discovered numeric hardware ID but never substitutes a disk number' {
        $script:inventory.Disks[0].StableId='123456789'
        $script:installations[0].DiskStableId='123456789'
        $result=Get-RecoveryMachineCaptureAssessment -Inventory $script:inventory `
            -WindowsInstallations $script:installations -SourceDiskStableId '123456789' `
            -WindowsPartitionStableId $script:windowsId
        $result.SourceLayoutSupported | Should -BeTrue
        { Get-RecoveryMachineCaptureAssessment -Inventory $script:inventory `
                -WindowsInstallations $script:installations -SourceDiskStableId '4' `
                -WindowsPartitionStableId $script:windowsId } | Should -Throw '*identity*'
    }
    It 'rejects a Windows partition on a different disk' {
        $script:inventory.Partitions[2].DiskNumber=9
        { Invoke-MachineAssessment } | Should -Throw '*partition*selected source disk*'
    }
    It 'blocks missing, derived, empty and duplicate partition identities' -ForEach @(
        @{Change='Missing'}, @{Change='Derived'}, @{Change='Duplicate'}, @{Change='Number'}, @{Change='EmptyGuid'}
    ) {
        switch($Change) {
            Missing { $script:inventory.Partitions[0].StableId='' }
            Derived { $script:inventory.Partitions[0].IdentityIsNative=$false }
            Duplicate { $script:inventory.Partitions[0].StableId=$script:inventory.Partitions[1].StableId }
            Number { $script:inventory.Partitions[0].StableId='1' }
            EmptyGuid { $script:inventory.Partitions[0].StableId=[Guid]::Empty.ToString() }
        }
        (Invoke-MachineAssessment).Blockers.Code | Should -Contain 'PartitionIdentityInvalid'
    }
    It 'blocks additional data rather than omitting it from the blueprint' {
        $extra=New-MachinePartition 5 Windows 74GB 1GB NTFS 'U:\'
        $script:inventory.Partitions += $extra
        $result=Invoke-MachineAssessment
        $result.SourceLayoutSupported | Should -BeFalse
        $result.Partitions.Count | Should -Be 5
        $result.Partitions[4].Role | Should -Be 'Data'
        $result.Blockers.Code | Should -Contain 'UnsupportedPartition'
    }
    It 'blocks OEM or unrecognized GPT types without dropping their geometry' {
        $script:inventory.Partitions[3].GptType=[Guid]::NewGuid().ToString()
        $result=Invoke-MachineAssessment
        $result.Partitions[3].Role | Should -Be 'Other'
        $result.Partitions[3].SizeBytes | Should -Be ([UInt64]1GB)
        $result.Blockers.Code | Should -Contain 'UnsupportedPartition'
    }
    It 'blocks absent EFI/MSR or multiple EFI partitions' -ForEach @(
        @{Role='EFI'}, @{Role='MSR'}, @{Role='DuplicateEFI'}
    ) {
        if($Role -eq 'DuplicateEFI') { $script:inventory.Partitions[3].GptType=$script:inventory.Partitions[0].GptType }
        else {
            $index=if($Role -eq 'EFI') {0} else {1}
            $remove=$script:inventory.Partitions[$index].StableId
            $script:inventory.Partitions=@($script:inventory.Partitions | Where-Object StableId -ne $remove)
        }
        (Invoke-MachineAssessment).Blockers.Code | Should -Contain 'UnsupportedRoleCount'
    }
    It 'blocks unsafe or unknown source disk states' -ForEach @(
        @{Flag='IsBoot';Value=$true}, @{Flag='IsOffline';Value=$true}, @{Flag='IsSystem';Value=$null}
    ) {
        $script:inventory.Disks[0].$Flag=$Value
        $result=Invoke-MachineAssessment
        $result.SourceLayoutSupported | Should -BeFalse
        $result.Blockers.Code | Should -Contain 'SourceDiskUnsafe'
    }
    It 'blocks unknown sector geometry and unsupported partition style' {
        $script:inventory.Disks[0].LogicalSectorSize=$null
        $script:inventory.Disks[0].PartitionStyle='MBR'
        $result=Invoke-MachineAssessment
        $result.Blockers.Code | Should -Contain 'SectorGeometryUnknown'
        $result.Blockers.Code | Should -Contain 'UnsupportedPartitionStyle'
    }
    It 'blocks overlaps, sector misalignment and beyond-disk bounds' -ForEach @(
        @{Offset=[UInt64]260MB}, @{Offset=[UInt64]278MB+1}, @{Offset=[UInt64]79GB}
    ) {
        $script:inventory.Partitions[2].OffsetBytes=$Offset
        (Invoke-MachineAssessment).Blockers.Code | Should -Contain 'PartitionGeometryInvalid'
    }
    It 'rejects negative geometry instead of converting it to an empty partition' {
        $script:inventory.Partitions[0].SizeBytes=-1
        { Invoke-MachineAssessment } | Should -Throw '*nonnegative integer*'
    }
    It 'blocks locked, unlocked encrypted, suspended and unknown encryption' -ForEach @(
        @{State='EncryptedLocked'}, @{State='EncryptedUnlocked'}, @{State='ProtectionSuspended'}, @{State='Unsupported'}, @{State=''}
    ) {
        $script:inventory.Partitions[2].BitLockerAssessment.Status=$State
        $result=Invoke-MachineAssessment
        $result.SourceLayoutSupported | Should -BeFalse
        $result.Blockers.Code | Should -Contain 'EncryptionNotSupported'
    }
    It 'reports hidden inaccessible EFI/WinRE content without assigning access paths' {
        $script:inventory.Partitions[0].AccessPaths=@()
        $script:inventory.Partitions[3].AccessPaths=@()
        $result=Invoke-MachineAssessment
        @($result.Blockers | Where-Object Code -eq ContentNotAccessible).Count | Should -Be 2
        $script:inventory.Partitions[0].AccessPaths.Count | Should -Be 0
    }
    It 'rejects missing or mismatched offline Windows discovery and access paths' -ForEach @(
        @{Change='Missing'}, @{Change='WrongRoot'}, @{Change='MissingHive'}, @{Change='WrongDisk'}
    ) {
        switch($Change) {
            Missing { $script:installations=@() }
            WrongRoot { $script:installations[0].RootPath='X:\' }
            MissingHive { $script:installations[0].HasSoftwareHive=$false }
            WrongDisk { $script:installations[0].DiskStableId='other' }
        }
        (Invoke-MachineAssessment).SourceLayoutSupported | Should -BeFalse
    }
    It 'blocks unsupported filesystems and explicitly protected sources' {
        $script:inventory.Partitions[0].FileSystem='NTFS'
        $script:inventory.Disks[0].ProtectedReasons=@('TechnicianDefined')
        $result=Invoke-MachineAssessment
        $result.Blockers.Code | Should -Contain 'UnsupportedFilesystem'
        $result.Blockers.Code | Should -Contain 'TechnicianProtected'
    }
    It 'blocks missing partition state even for an otherwise valid role' {
        $script:inventory.Partitions[0].IsSystem=$null
        (Invoke-MachineAssessment).Blockers.Code | Should -Contain 'SourcePartitionUnsafe'
    }
    It 'handles a single remaining partition under Windows PowerShell 5.1 strict mode' {
        $script:inventory.Partitions=@($script:inventory.Partitions[2])
        $result=Invoke-MachineAssessment
        $result.SourceLayoutSupported | Should -BeFalse
        $result.Partitions.Count | Should -Be 1
        $result.Blockers.Code | Should -Contain 'UnsupportedRoleCount'
    }
    It 'never produces a confirmation-ready operation plan' {
        Import-Module (Join-Path $root 'src/Core/Confirmation/Recovery.Confirmation.psd1') -Force
        $result=Invoke-MachineAssessment
        { New-RecoveryOperationConfirmationChallenge -OperationPlan $result } | Should -Throw
    }
    It 'normalizes malformed sector values as unknown without inventing geometry' {
        $script:inventory.Disks[0].LogicalSectorSize='invalid'
        $result=Invoke-MachineAssessment
        $result.LogicalSectorSize | Should -BeNullOrEmpty
        $result.Blockers.Code | Should -Contain 'SectorGeometryUnknown'
        if($PSVersionTable.PSVersion.Major -ge 7) {
            ($result | ConvertTo-Json -Depth 16 | Test-Json -SchemaFile (Join-Path $root 'schemas/machine-capture-assessment.schema.json')) | Should -BeTrue
        }
    }
    It 'validates serialized evidence against its schema on hosts with Test-Json' {
        if($PSVersionTable.PSVersion.Major -lt 7) { return }
        $schema=Join-Path $root 'schemas/machine-capture-assessment.schema.json'
        ((Invoke-MachineAssessment) | ConvertTo-Json -Depth 16 | Test-Json -SchemaFile $schema) | Should -BeTrue
    }
}
