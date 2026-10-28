#Requires -Version 5.1
Describe 'Machine capture source and repository preparation' {
    BeforeAll {
        $root=Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/MachineRecovery/Recovery.MachinePreparation.psd1') -Force
        Import-Module (Join-Path $root 'src/MachineRecovery/Recovery.MachineAssessment.psd1') -Force
        function Update-TestLayoutFingerprint {
            $script:layout.PSObject.Properties.Remove('LayoutFingerprint')
            $hash=[Security.Cryptography.SHA256]::Create()
            try {
                $json=$script:layout | ConvertTo-Json -Depth 12 -Compress
                $fingerprint=([BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($json)))).Replace('-','').ToLowerInvariant()
                Add-Member -InputObject $script:layout -NotePropertyName LayoutFingerprint -NotePropertyValue $fingerprint
            }
            finally { $hash.Dispose() }
        }
        function Invoke-TestMachinePreparation {
            Get-RecoveryMachineCapturePreparation -SourceDiskStableId source-disk `
                -WindowsPartitionStableId $script:windowsId -RepositoryId $script:repositoryId `
                -RepositoryPath $script:repositoryPath -RepositoryDiskStableId repository-disk `
                -RepositoryPartitionStableId $script:repositoryPartitionId
        }
    }
    BeforeEach {
        $script:repositoryId=[Guid]::NewGuid()
        $script:repositoryPartitionId='00000000-0000-0000-0000-000000000100'
        $destination=Join-Path $TestDrive 'destination'
        $script:repositoryPath=Join-Path $destination 'RecoveryImages'
        [void](New-Item -ItemType Directory -Path $script:repositoryPath -Force)
        $marker=[pscustomobject][ordered]@{
            SchemaId='winpe-recovery.repository';SchemaVersion='1.0';RepositoryId=$script:repositoryId.ToString()
            CreatedAtUtc='2026-10-28T12:00:00Z';PublicationMode='AtomicRename'
        }
        $script:markerPath=Join-Path $script:repositoryPath 'repository.json'
        $marker | ConvertTo-Json | Set-Content -LiteralPath $script:markerPath -Encoding UTF8
        $source=Join-Path $TestDrive 'source'
        $parts=@();$types=@('c12a7328-f81f-11d2-ba4b-00a0c93ec93b','e3c9e316-0b5c-4db8-817d-f92df00215ae','ebd0a0a2-b9e5-4433-87c0-68b6b72699c7','de94bba4-06d1-4d40-a16a-bfd50179d6ac')
        $offsets=@([UInt64]1MB,[UInt64]261MB,[UInt64]277MB,[UInt64]72GB)
        $sizes=@([UInt64]260MB,[UInt64]16MB,[UInt64]70GB,[UInt64]1GB)
        for($i=0;$i -lt 4;$i++) {
            $access=Join-Path $source ('part{0}' -f $i)
            if($i -ne 1) { [void](New-Item -ItemType Directory -Path $access -Force) }
            $parts += [pscustomobject]@{
                StableId=('00000000-0000-0000-0000-{0:d12}' -f ($i+1));IdentityIsNative=$true
                DiskNumber=4;PartitionNumber=$i+1;GptType=$types[$i];OffsetBytes=$offsets[$i];SizeBytes=$sizes[$i]
                FileSystem=if($i -eq 0) {'FAT32'} elseif($i -eq 1) {''} else {'NTFS'}
                AccessPaths=@(if($i -ne 1) {$access})
                IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$false
                IsHidden=($i -eq 3);NoDefaultDriveLetter=($i -eq 3);ProtectedReasons=@()
                BitLockerAssessment=[pscustomobject]@{Status='NotEncrypted'};SizeRemainingBytes=[UInt64]($sizes[$i]/2)
            }
        }
        $script:windowsId=$parts[2].StableId
        $repoPart=[pscustomobject]@{
            StableId=$script:repositoryPartitionId;DiskNumber=8;PartitionNumber=1;IdentityIsNative=$true
            OffsetBytes=[UInt64]1MB;SizeBytes=[UInt64]199GB;FileSystem='NTFS';AccessPaths=@($destination)
            IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$false;ProtectedReasons=@()
            SizeRemainingBytes=[UInt64]100GB;VolumeHealthStatus='Healthy';VolumeOperationalStatus=@('OK')
            BitLockerAssessment=[pscustomobject]@{Status='NotEncrypted'}
        }
        $script:before=[pscustomobject]@{
            Disks=@(
                [pscustomobject]@{StableId='source-disk';DiskNumber=4;SizeBytes=[UInt64]80GB;Guid='11111111-1111-1111-1111-111111111111';PartitionStyle='GPT';BusType='NVMe';LogicalSectorSize=512;PhysicalSectorSize=4096;IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$false;ProtectedReasons=@()}
                [pscustomobject]@{StableId='repository-disk';DiskNumber=8;SizeBytes=[UInt64]200GB;PartitionStyle='GPT';BusType='USB';IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$false;HealthStatus='Healthy';OperationalStatus=@('Online');ProtectedReasons=@()}
            )
            Partitions=@($parts)+@($repoPart)
        }
        $script:after=$script:before | ConvertTo-Json -Depth 16 | ConvertFrom-Json
        $script:beforeWindows=@([pscustomobject]@{DiskStableId='source-disk';PartitionStableId=$script:windowsId;RootPath=$parts[2].AccessPaths[0];IsAccessible=$true;WindowsPresence='Confirmed';HasSoftwareHive=$true})
        $script:afterWindows=$script:beforeWindows | ConvertTo-Json -Depth 8 | ConvertFrom-Json
        $script:layout=[pscustomobject][ordered]@{
            SchemaId='winpe-recovery.gpt-disk-layout';SchemaVersion='1.0';DiskStableId='source-disk'
            DiskGuid='11111111-1111-1111-1111-111111111111';DiskSizeBytes=[UInt64]80GB
            LogicalSectorSize=512;PhysicalSectorSize=4096;StartingUsableOffsetBytes=[UInt64]1MB
            UsableLengthBytes=[UInt64]78GB;MaximumPartitionCount=128;ReportedEntryCount=4
            Partitions=@(foreach($p in $parts) {
                [pscustomobject][ordered]@{PartitionNumber=$p.PartitionNumber;PartitionStableId=$p.StableId;GptType=$p.GptType
                    OffsetBytes=$p.OffsetBytes;SizeBytes=$p.SizeBytes;GptAttributes='0x8000000000000001';Name=('Partition '+$p.PartitionNumber)}
            })
            AuthorizesMutation=$false;ContentVerified=$false;NativeSource='IOCTL_DISK_GET_DRIVE_LAYOUT_EX'
        }
        Update-TestLayoutFingerprint
        $script:reads=0;$script:midQuery=$null
        Mock -ModuleName Recovery.MachinePreparation Get-RecoveryStorageInventory {
            $script:reads++
            if($script:reads -eq 1) {$script:before} else {$script:after}
        }
        Mock -ModuleName Recovery.MachinePreparation Get-RecoveryWindowsInstallation {
            if($Inventory -eq $script:before) {$script:beforeWindows} else {$script:afterWindows}
        }
        Mock -ModuleName Recovery.MachinePreparation Get-RecoveryGptDiskLayout {
            if($null -ne $script:midQuery) { & $script:midQuery }
            return $script:layout
        }
    }
    It 'binds source, all native metadata and an explicit repository without writing staging' {
        $files=@(Get-ChildItem -LiteralPath $TestDrive -File -Recurse | Select-Object -ExpandProperty FullName)
        $result=Invoke-TestMachinePreparation
        $result.SchemaId | Should -Be 'winpe-recovery.machine-capture-preparation'
        $result.Source.LayoutFingerprint | Should -Be $script:layout.LayoutFingerprint
        $result.Source.AssessmentFingerprint | Should -Match '^[0-9a-f]{64}$'
        $result.Repository.RepositoryId | Should -Be $script:repositoryId.ToString()
        $result.Repository.RepositoryPath | Should -Be $script:repositoryPath
        $result.Repository.MarkerSha256 | Should -Be (Get-FileHash $script:markerPath -Algorithm SHA256).Hash.ToLowerInvariant()
        $result.Partitions.Count | Should -Be 4
        $result.Partitions[3].GptAttributes | Should -Be '0x8000000000000001'
        $result.Partitions[3].Name | Should -Be 'Partition 4'
        @($result.Partitions | Where-Object ImageRelativePath).Count | Should -Be 3
        $result.Partitions[0].ImageRelativePath | Should -Be 'images/partition-0001.wim'
        $result.Partitions[1].ImageRelativePath | Should -BeNullOrEmpty
        $result.Partitions[3].ImageRelativePath | Should -Be 'images/partition-0004.wim'
        $result.RequiredRepositoryBytes | Should -Be ($result.EstimatedPayloadBytes+1GB)
        $result.PrerequisitesBound | Should -BeTrue
        $result.ReadyForCapture | Should -BeFalse
        $result.ExecutionSupported | Should -BeFalse
        $result.AuthorizesMutation | Should -BeFalse
        $result.ContentVerified | Should -BeFalse
        $result.PreparationFingerprint | Should -Match '^[0-9a-f]{64}$'
        @(Get-ChildItem -LiteralPath $TestDrive -File -Recurse | Select-Object -ExpandProperty FullName) | Should -Be $files
        Test-Path (Join-Path $script:repositoryPath '.staging') | Should -BeFalse
        Should -Invoke -ModuleName Recovery.MachinePreparation Get-RecoveryStorageInventory -Times 2 -ParameterFilter {$IncludeProtectionAssessment}
    }
    It 'returns records detached from discovery and native result objects' {
        $result=Invoke-TestMachinePreparation
        $result.Partitions[0].AccessPaths[0]='changed'
        $result.Partitions[0].Name='changed'
        $script:before.Partitions[0].AccessPaths[0] | Should -Not -Be changed
        $script:layout.Partitions[0].Name | Should -Be 'Partition 1'
    }
    It 'requires aggregate payload capacity plus overhead, not just the Windows image estimate' {
        $assessment=Get-RecoveryMachineCaptureAssessment -Inventory $script:before -WindowsInstallations $script:beforeWindows `
            -SourceDiskStableId source-disk -WindowsPartitionStableId $script:windowsId
        $script:before.Partitions[4].SizeRemainingBytes=[UInt64]$assessment.Partitions[2].EstimatedCaptureBytes
        { Invoke-TestMachinePreparation } | Should -Throw '*capacity*'
        Should -Invoke -ModuleName Recovery.MachinePreparation Get-RecoveryGptDiskLayout -Times 0
    }
    It 'allows the exact required boundary and uses fresh available capacity' {
        $first=Invoke-TestMachinePreparation
        $script:reads=0
        $script:before.Partitions[4].SizeRemainingBytes=$first.RequiredRepositoryBytes
        $script:after.Partitions[4].SizeRemainingBytes=$first.RequiredRepositoryBytes+1MB
        (Invoke-TestMachinePreparation).Repository.AvailableBytes | Should -Be ($first.RequiredRepositoryBytes+1MB)
    }
    It 'rejects the source disk as repository before any native query' {
        { Get-RecoveryMachineCapturePreparation -SourceDiskStableId source-disk -WindowsPartitionStableId $script:windowsId `
                -RepositoryDiskStableId SOURCE-DISK -RepositoryPartitionStableId $script:repositoryPartitionId `
                -RepositoryId $script:repositoryId -RepositoryPath $script:repositoryPath } | Should -Throw '*different*disk*'
        Should -Invoke -ModuleName Recovery.MachinePreparation Get-RecoveryGptDiskLayout -Times 0
    }
    It 'rejects an identity/path mismatch rather than deriving destination from the path' {
        $script:before.Partitions[4].AccessPaths=@((Join-Path $TestDrive 'unrelated'))
        { Invoke-TestMachinePreparation } | Should -Throw '*access-path binding*'
    }
    It 'rejects a more specific nested mount owned by another partition' {
        $other=$script:before.Partitions[4].PSObject.Copy()
        $other.StableId='00000000-0000-0000-0000-000000000200';$other.DiskNumber=9
        $other.AccessPaths=@($script:repositoryPath)
        $script:before.Partitions += $other
        { Invoke-TestMachinePreparation } | Should -Throw '*different or ambiguous partition*'
    }
    It 'rejects changed marker contents even when the repository UUID remains the same' {
        $script:midQuery={
            $doc=Get-Content -LiteralPath $script:markerPath -Raw | ConvertFrom-Json
            $doc.PublicationMode='CommitMarker'
            $doc | ConvertTo-Json | Set-Content -LiteralPath $script:markerPath -Encoding UTF8
        }
        { Invoke-TestMachinePreparation } | Should -Throw '*marker changed during*'
    }
    It 'rejects unavailable or mismatched repository markers' -ForEach @(@{Change='Uuid'},@{Change='Version'}) {
        $doc=Get-Content -LiteralPath $script:markerPath -Raw | ConvertFrom-Json
        if($Change -eq 'Uuid') {$doc.RepositoryId=[Guid]::NewGuid().ToString()} else {$doc.SchemaVersion='999'}
        $doc | ConvertTo-Json | Set-Content -LiteralPath $script:markerPath -Encoding UTF8
        { Invoke-TestMachinePreparation } | Should -Throw '*repository marker*'
    }
    It 'rejects insufficient capacity discovered after the native query' {
        $script:after.Partitions[4].SizeRemainingBytes=1GB
        { Invoke-TestMachinePreparation } | Should -Throw '*capacity*'
    }
    It 'rejects destination unsafe or unknown state' -ForEach @(
        @{Flag='IsReadOnly';Value=$true},@{Flag='IsOffline';Value=$null},@{Flag='IsBoot';Value=$true}
    ) {
        $script:before.Partitions[4].$Flag=$Value
        { Invoke-TestMachinePreparation } | Should -Throw '*set or unknown*'
    }
    It 'rejects unknown capacity, encryption and volume status' -ForEach @(
        @{Change='Capacity'},@{Change='Encryption'},@{Change='Health'},@{Change='Filesystem'}
    ) {
        switch($Change) {
            Capacity {$script:before.Partitions[4].SizeRemainingBytes=$null}
            Encryption {$script:before.Partitions[4].BitLockerAssessment.Status='EncryptedUnlocked'}
            Health {$script:before.Partitions[4].VolumeOperationalStatus=@()}
            Filesystem {$script:before.Partitions[4].FileSystem='exFAT'}
        }
        { Invoke-TestMachinePreparation } | Should -Throw
    }
    It 'rejects source state changes rather than reusing the original assessment' {
        $script:after.Partitions[2].OffsetBytes += 1MB
        { Invoke-TestMachinePreparation } | Should -Throw '*source assessment changed*'
    }
    It 'rejects native metadata with missing partitions, wrong identities or changed geometry' -ForEach @(
        @{Change='Coverage'},@{Change='DiskGuid'},@{Change='Offset'}
    ) {
        switch($Change) {
            Coverage {$script:layout.Partitions=@($script:layout.Partitions | Select-Object -First 3)}
            DiskGuid {$script:layout.DiskGuid=[Guid]::NewGuid().ToString()}
            Offset {$script:layout.Partitions[2].OffsetBytes += 1MB}
        }
        Update-TestLayoutFingerprint
        { Invoke-TestMachinePreparation } | Should -Throw '*Native GPT*'
    }
    It 'rejects tampered native attribute evidence by its fingerprint' {
        $script:layout.Partitions[0].GptAttributes='0xffffffffffffffff'
        { Invoke-TestMachinePreparation } | Should -Throw '*fingerprint*'
    }
    It 'rejects repository reparse ancestry without making a test write' {
        Mock -ModuleName Recovery.MachinePreparation Get-Item {
            [pscustomobject]@{PSIsContainer=$true;Attributes=[IO.FileAttributes]::ReparsePoint}
        } -ParameterFilter {$LiteralPath -eq $script:repositoryPath}
        { Invoke-TestMachinePreparation } | Should -Throw '*reparse redirects*'
    }
    It 'rejects a redirected repository marker' {
        Mock -ModuleName Recovery.MachinePreparation Get-Item {
            Microsoft.PowerShell.Management\Get-Item -LiteralPath $LiteralPath -Force -ErrorAction Stop
        }
        Mock -ModuleName Recovery.MachinePreparation Get-Item {
            [pscustomobject]@{PSIsContainer=$false;Attributes=[IO.FileAttributes]::ReparsePoint;Length=100}
        } -ParameterFilter {$LiteralPath -eq $script:markerPath}
        { Invoke-TestMachinePreparation } | Should -Throw '*regular file*'
    }
    It 'rejects a repository parent path instead of selecting its child automatically' {
        { Get-RecoveryMachineCapturePreparation -SourceDiskStableId source-disk -WindowsPartitionStableId $script:windowsId `
                -RepositoryDiskStableId repository-disk -RepositoryPartitionStableId $script:repositoryPartitionId `
                -RepositoryId $script:repositoryId -RepositoryPath (Split-Path -Parent $script:repositoryPath) } | Should -Throw '*exact RecoveryImages*'
    }
    It 'preserves native partition numbering separately from ordered payload naming' {
        $script:before.Partitions[0].PartitionNumber=9
        $script:after.Partitions[0].PartitionNumber=9
        $script:layout.Partitions[0].PartitionNumber=9
        Update-TestLayoutFingerprint
        $result=Invoke-TestMachinePreparation
        $result.Partitions[0].NativePartitionNumber | Should -Be 9
        $result.Partitions[0].Order | Should -Be 1
        $result.Partitions[0].ImageRelativePath | Should -Be 'images/partition-0001.wim'
        $result.Source.MaximumPartitionCount | Should -Be 128
        $result.Source.UsableLengthBytes | Should -Be ([UInt64]78GB)
    }
    It 'rejects a renumbered source partition even if identities and sizes are unchanged' {
        $script:after.Partitions[0].PartitionNumber=9
        { Invoke-TestMachinePreparation } | Should -Throw '*Native GPT partition*'
    }
    It 'rejects source GPT identity changes during preparation' {
        $script:after.Disks[0].Guid=[Guid]::NewGuid().ToString()
        $script:layout.DiskGuid=$script:after.Disks[0].Guid
        Update-TestLayoutFingerprint
        { Invoke-TestMachinePreparation } | Should -Throw '*GPT identity changed*'
    }
    It 'rejects repository geometry changes even when its UUID and free capacity remain valid' {
        $script:after.Partitions[4].OffsetBytes += 1MB
        { Invoke-TestMachinePreparation } | Should -Throw '*geometry*changed*'
    }
    It 'rejects a marker changed during repository discovery' {
        Mock -ModuleName Recovery.MachinePreparation Find-RecoveryImageRepository {
            Add-Content -LiteralPath $script:markerPath -Value ' '
            [pscustomobject]@{State='Available';RepositoryId=$script:repositoryId;RepositoryPath=$script:repositoryPath
                MarkerPath=$script:markerPath;PublicationMode='AtomicRename'}
        }
        { Invoke-TestMachinePreparation } | Should -Throw '*marker changed while*'
    }
    It 'blocks unsupported source content before inspecting a native device' {
        $script:before.Partitions[3].GptType=[Guid]::NewGuid().ToString()
        { Invoke-TestMachinePreparation } | Should -Throw '*source has blockers*'
        Should -Invoke -ModuleName Recovery.MachinePreparation Get-RecoveryGptDiskLayout -Times 0
    }
    It 'rejects explicitly protected repository storage' {
        $script:before.Disks[1].ProtectedReasons=@('TechnicianDefined')
        { Invoke-TestMachinePreparation } | Should -Throw '*technician-protected*'
    }
    It 'rejects missing repository identity or relative paths' -ForEach @(@{Change='Uuid'},@{Change='RelativePath'}) {
        if($Change -eq 'Uuid') {$script:repositoryId=[Guid]::Empty} else {$script:repositoryPath='relative/RecoveryImages'}
        { Invoke-TestMachinePreparation } | Should -Throw
        Should -Invoke -ModuleName Recovery.MachinePreparation Get-RecoveryGptDiskLayout -Times 0
    }
    It 'supports a source with no original WinRE without fabricating a payload' {
        $script:before.Partitions=@($script:before.Partitions | Where-Object StableId -ne '00000000-0000-0000-0000-000000000004')
        $script:after.Partitions=@($script:after.Partitions | Where-Object StableId -ne '00000000-0000-0000-0000-000000000004')
        $script:layout.Partitions=@($script:layout.Partitions | Select-Object -First 3)
        $script:layout.ReportedEntryCount=3
        Update-TestLayoutFingerprint
        $result=Invoke-TestMachinePreparation
        $result.Partitions.Count | Should -Be 3
        @($result.Partitions | Where-Object ImageRelativePath).Count | Should -Be 2
        $result.Partitions.Role | Should -Not -Contain 'WinRE'
    }
    It 'produces schema-valid detached evidence on PowerShell 7' {
        if($PSVersionTable.PSVersion.Major -lt 7) {return}
        (Invoke-TestMachinePreparation | ConvertTo-Json -Depth 24 |
            Test-Json -SchemaFile (Join-Path $root 'schemas/machine-capture-preparation.schema.json')) | Should -BeTrue
    }
}
