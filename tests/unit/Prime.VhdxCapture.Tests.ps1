#Requires -Version 5.1
Describe 'Offline whole-disk VHDX capture' -Skip:($env:OS -ne 'Windows_NT') {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Capture/Prime.VhdxCapture.psd1') -Force
        Import-Module (Join-Path $root 'src/Core/Confirmation/Prime.Confirmation.psd1') -Force
        if (-not ('Prime.Vhdx.Probe' -as [type])) {
            Add-Type -Path @('VhdxNative.cs', 'VhdxNtfsAllocation.cs', 'VhdxSparseWriter.cs').ForEach({ Join-Path $root "src/Capture/$_" })
        }
        function New-VhdxTestDisk($id, $number) {
            [pscustomobject]@{StableId=$id;UniqueId=$id;Guid=$id;SerialNumber=$id;DiskNumber=$number
                SizeBytes=[UInt64]128MB;LogicalSectorSize=512;PhysicalSectorSize=4096;PartitionStyle='GPT';BusType='SCSI'
                IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$false;HealthStatus='Healthy';OperationalStatus=@('Online');ProtectedReasons=@()}
        }
        function New-VhdxTestPartition($id, $disk, $number, $access) {
            [pscustomobject]@{StableId=$id;ParentDiskStableId=$disk;DiskNumber=$number;PartitionNumber=1
                OffsetBytes=[UInt64]1MB;SizeBytes=[UInt64]100MB;SizeRemainingBytes=[UInt64]20GB
                GptType='ebd0a0a2-b9e5-4433-87c0-68b6b72699c7';MbrType='';IsActive=$false
                FileSystem='NTFS';PartitionRole='WindowsOrData';TechnicianProtected=$false;IsReadOnly=$false
                VolumeHealthStatus='Healthy';VolumeOperationalStatus=@('OK');AccessPaths=@($access)
                BitLockerAssessment=[pscustomobject]@{Status='NotEncrypted'}}
        }
        function Invoke-TestVhdxCapture {
            Invoke-PrimeVhdxCapture -Plan $plan -Challenge $challenge -ConfirmedPlanId $plan.OperationId -ConfirmationText Y -CleanShutdownConfirmed -RuntimeIdentity $identity
        }
    }
    BeforeEach {
        $output = Join-Path $TestDrive ([Guid]::NewGuid().ToString())
        [void][IO.Directory]::CreateDirectory($output)
        $storage = [pscustomobject]@{Disks=@((New-VhdxTestDisk source 7),(New-VhdxTestDisk destination 9))
            Partitions=@((New-VhdxTestPartition source-part source 7 'Q:\'),(New-VhdxTestPartition destination-part destination 9 $output))}
        $arguments = @{SourceDiskStableId=@('source');DestinationDiskStableId='destination';DestinationPartitionStableId='destination-part';DestinationRoot=$output;Name='Server migration'}
        Mock -ModuleName Prime.VhdxCapture Get-PrimeVhdxCaptureInventory { $storage }
        Mock -ModuleName Prime.VhdxCapture Get-PrimeStorageInventory { $storage }
        Mock -ModuleName Prime.VhdxCapture Test-PrimeVhdxWinPE { $true }
        Mock -ModuleName Prime.VhdxCapture Initialize-PrimeVhdxNative {}
        Mock -ModuleName Prime.VhdxCapture Test-PrimeVhdxPlainNtfsSystemPartition {throw 'Unexpected header probe.'}
        Mock -ModuleName Prime.VhdxCapture Set-Disk {
            param($Number,$IsReadOnly,$IsOffline)
            $disk = @($storage.Disks | Where-Object DiskNumber -eq $Number)[0]
            if ($PSBoundParameters.ContainsKey('IsOffline')) { $disk.IsOffline=$IsOffline }
            if ($PSBoundParameters.ContainsKey('IsReadOnly')) { $disk.IsReadOnly=$IsReadOnly }
        }
        Mock -ModuleName Prime.VhdxCapture Invoke-PrimeVhdxNativeCapture {
            param($Source,$OutputPath,$SparseMap,$Protection,$RecordContext)
            foreach ($d in @($storage.Disks | Where-Object {$_.StableId -in @('source','source-two')})) {
                $p = $Protection
                if ($d.IsOffline -ne $p.IsOffline -or $d.IsReadOnly -ne $p.IsReadOnly) { throw 'Source flags must match the established protection.' }
                if ($null -eq $p.WindowsRefusal -and (-not $d.IsOffline -or (-not $d.IsReadOnly -and $plan.Parameters.Mode -ne 'UsedSpaceOffline'))) { throw 'All sources must be quiescent before any clone.' }
            }
            [IO.File]::WriteAllText($OutputPath, 'mock disk image')
            $method = if ($null -ne $SparseMap) {'PreservedBytesAndOmittedZerosComparisonAndSha256'} else {'FullLogicalByteComparisonAndSha256'}
            [pscustomobject]@{Verified=$true;VerifiedBytes=$Source.SizeBytes;SourceLogicalSha256=('a'*64);ImageLogicalSha256=('a'*64);Method=$method}
        }
        $plan = New-PrimeVhdxCapturePlan @arguments
        $challenge = New-PrimeOperationConfirmationChallenge $plan
        $identity = [pscustomobject]@{SchemaId='evac.runtime-build';PlatformVersion='0.1.0';GitCommit='test'}
    }
    It 'keeps the journal, verification and restoration records with the published capture' {
        $result=Invoke-TestVhdxCapture
        $events=@(Get-Content (Join-Path $result.CaptureSetPath 'capture-events.jsonl') | ForEach-Object {$_ | ConvertFrom-Json})
        $events[0].OperationId | Should -Be $plan.OperationId
        $events[0].Stage | Should -Be Preparation
        $events[-1].Stage | Should -Be Publication
        $events[-1].Status | Should -Be Completed
        # Check the raw line: PowerShell 7's ConvertFrom-Json turns the ISO string into a DateTime.
        (Get-Content (Join-Path $result.CaptureSetPath 'capture-events.jsonl'))[0] | Should -Match '"TimestampUtc"\s*:\s*"[^"]+Z"'
        $file=$plan.Parameters.Sources[0].FileName
        (Get-Content (Join-Path $result.CaptureSetPath ($file+'.verification.json')) -Raw | ConvertFrom-Json).Verified | Should -BeTrue
        (Get-Content (Join-Path $result.CaptureSetPath 'source-restoration.json') -Raw | ConvertFrom-Json).Restored | Should -BeTrue
        Test-Path $plan.Parameters.StagingPath | Should -BeFalse
    }
    It 'persists completed read-back before hashing and records a hash failure separately' {
        Mock -ModuleName Prime.VhdxCapture Get-PrimeFileSha256 {throw 'mock hash failure'}
        {Invoke-TestVhdxCapture} | Should -Throw '*mock hash failure*'
        $file=$plan.Parameters.Sources[0].FileName
        (Get-Content (Join-Path $plan.Parameters.StagingPath ($file+'.verification.json')) -Raw | ConvertFrom-Json).Verified | Should -BeTrue
        $failure=Get-Content (Join-Path $plan.Parameters.StagingPath 'failure.json') -Raw | ConvertFrom-Json
        $failure.FailedStage | Should -Be FileHash
        Test-Path $plan.Parameters.FinalPath | Should -BeFalse
        $storage.Disks[0].IsOffline | Should -BeFalse
    }
    It 'restores source state even when later journal writes fail' {
        Mock -ModuleName Prime.VhdxCapture Invoke-PrimeVhdxNativeCapture {
            param($Source,$OutputPath,$SparseMap,$Protection,$RecordContext)
            # Simulate an unwritable journal while leaving the selected destination available.
            $RecordContext.Path=Join-Path $RecordContext.Path 'unwritable.jsonl'
            throw 'mock native failure with journal loss'
        }
        {Invoke-TestVhdxCapture -WarningAction SilentlyContinue} | Should -Throw '*mock native failure with journal loss*'
        $storage.Disks[0].IsOffline | Should -BeFalse
        $storage.Disks[0].IsReadOnly | Should -BeFalse
        (Get-Content (Join-Path $plan.Parameters.StagingPath 'source-restoration.json') -Raw | ConvertFrom-Json).Restored | Should -BeTrue
    }
    It 'refuses source mutation if the destination journal cannot be initialized' {
        Mock -ModuleName Prime.VhdxCapture Write-PrimeVhdxCaptureEvent {}
        Mock -ModuleName Prime.VhdxCapture Write-PrimeVhdxCaptureEvent {throw 'mock initial journal failure'} -ParameterFilter {$Required}
        {Invoke-TestVhdxCapture} | Should -Throw '*mock initial journal failure*'
        Should -Invoke -ModuleName Prime.VhdxCapture Set-Disk -Times 0
        Should -Invoke -ModuleName Prime.VhdxCapture Invoke-PrimeVhdxNativeCapture -Times 0
    }
    It 'retains the failing verification stage and throttles repeated progress writes' {
        Mock -ModuleName Prime.VhdxCapture Invoke-PrimeVhdxNativeCapture {
            param($Source,$OutputPath,$SparseMap,$Protection,$RecordContext)
            & (Get-Module Prime.VhdxCapture) {
            param($RecordContext,$Source)
            Write-PrimeVhdxCaptureEvent $RecordContext Verification Started @{FileName=$Source.FileName}
            Write-PrimeVhdxCaptureEvent $RecordContext Verification Progress @{VerifiedBytes=512} -Throttled
            # Force one elapsed heartbeat, then ensure its immediate repeat is suppressed.
            $RecordContext.LastProgress.Verification=[DateTime]::UtcNow.AddSeconds(-16)
            Write-PrimeVhdxCaptureEvent $RecordContext Verification Progress @{VerifiedBytes=1024} -Throttled
            Write-PrimeVhdxCaptureEvent $RecordContext Verification Progress @{VerifiedBytes=2048} -Throttled
            } $RecordContext $Source
            throw 'mock read-back failure'
        }
        {Invoke-TestVhdxCapture} | Should -Throw '*mock read-back failure*'
        $events=@(Get-Content (Join-Path $plan.Parameters.StagingPath 'capture-events.jsonl') | ForEach-Object {$_ | ConvertFrom-Json})
        $progress=@($events | Where-Object {$_.Stage -eq 'Verification' -and $_.Status -eq 'Progress'})
        $progress.Count | Should -Be 1
        $progress[0].Details.VerifiedBytes | Should -Be 1024
        @($events | Where-Object {$_.Stage -eq 'Verification' -and $_.Status -eq 'Failed'}).Count | Should -Be 1
        (Get-Content (Join-Path $plan.Parameters.StagingPath 'failure.json') -Raw | ConvertFrom-Json).FailedStage | Should -Be Verification
        $events[-1].Status | Should -Be Incomplete
    }
    It 'plans read-only with all partitions and conservative full-capacity space' {
        $plan.Parameters.Sources.Count | Should -Be 1
        $plan.Parameters.RequiredFreeBytes | Should -Be (128MB+1GB)
        $plan.PlannedMutations.Count | Should -Be 4
        Test-Path $plan.Parameters.StagingPath | Should -BeFalse
        Should -Invoke -ModuleName Prime.VhdxCapture Set-Disk -Times 0
    }
    It 'plans a 500 GB source when the one-percent reserve exceeds Int32' {
        $storage.Disks[0].SizeBytes = [UInt64]500107862016
        $storage.Partitions[1].SizeRemainingBytes = [UInt64]1TB

        $largePlan = New-PrimeVhdxCapturePlan @arguments

        $largePlan.Parameters.RequiredFreeBytes | Should -Be ([UInt64]505108940637)
        Should -Invoke -ModuleName Prime.VhdxCapture Set-Disk -Times 0
    }
    It 'plans and publishes used-space capture with less destination space than source capacity' {
        $storage.Disks[0].SizeBytes = [UInt64]500GB
        Mock -ModuleName Prime.VhdxCapture Get-PrimeVhdxSparseMap {
            [pscustomobject]@{Sha256=('b'*64);PayloadBytes=[UInt64]2GB;Ranges=@()}
        }
        $plan = New-PrimeVhdxCapturePlan @arguments -Mode UsedSpace
        $plan.Parameters.RequiredFreeBytes | Should -Be 3GB
        $challenge = New-PrimeOperationConfirmationChallenge $plan
        $result = Invoke-TestVhdxCapture
        $manifest = Get-Content (Join-Path $result.CaptureSetPath 'capture-set.json') -Raw | ConvertFrom-Json
        $manifest.CaptureType | Should -Be OfflineUsedSpaceVhdx
        $manifest.Disks[0].Verification.Method | Should -Be PreservedBytesAndOmittedZerosComparisonAndSha256
        Should -Invoke -ModuleName Prime.VhdxCapture Get-PrimeVhdxSparseMap -Times 3 -Exactly
    }
    It 'restores source flags and writes no image if the read-only allocation map changes' {
        Mock -ModuleName Prime.VhdxCapture Get-PrimeVhdxSparseMap {
            param($Disk)
            $hash = if ($Disk.IsReadOnly) {'c'*64} else {'b'*64}
            [pscustomobject]@{Sha256=$hash;PayloadBytes=[UInt64]32MB;Ranges=@()}
        }
        $plan = New-PrimeVhdxCapturePlan @arguments -Mode UsedSpace
        $challenge = New-PrimeOperationConfirmationChallenge $plan
        { Invoke-TestVhdxCapture } | Should -Throw '*allocation changed*'
        $storage.Disks[0].IsReadOnly | Should -BeFalse
        $storage.Disks[0].IsOffline | Should -BeFalse
        Test-Path $plan.Parameters.FinalPath | Should -BeFalse
        Test-Path (Join-Path $plan.Parameters.StagingPath 'failure.json') | Should -BeTrue
        Should -Invoke -ModuleName Prime.VhdxCapture Invoke-PrimeVhdxNativeCapture -Times 0
    }
    It 'allows a source containing WinRE without relaxing running-environment protection' {
        $storage.Disks[0].ProtectedReasons=@('InternalDisk','ContainsRecoveryEnvironment')
        {New-PrimeVhdxCapturePlan @arguments} | Should -Not -Throw
        $storage.Disks[0].IsSystem=$true
        {New-PrimeVhdxCapturePlan @arguments} | Should -Throw '*running OS*'
    }
    It 'accepts omitted WinRE only with a positively validated plain NTFS header' {
        $storage.Partitions[0].PartitionRole='WindowsRecovery'
        $storage.Partitions[0].BitLockerAssessment.Status='Unsupported'
        Mock -ModuleName Prime.VhdxCapture Test-PrimeVhdxPlainNtfsSystemPartition {$true}
        $safePlan=New-PrimeVhdxCapturePlan @arguments
        $safePlan.Parameters.Sources[0].PlainNtfsSystemPartitionOffsets | Should -Contain 1MB
        Mock -ModuleName Prime.VhdxCapture Test-PrimeVhdxPlainNtfsSystemPartition {$false}
        {New-PrimeVhdxCapturePlan @arguments} | Should -Throw '*validated plain NTFS*'
    }
    It 'never uses the system-header exception for known encryption or ordinary data' {
        $storage.Partitions[0].PartitionRole='WindowsRecovery'
        $storage.Partitions[0].BitLockerAssessment.Status='ProtectionSuspended'
        {New-PrimeVhdxCapturePlan @arguments} | Should -Throw '*Encrypted source*'
        $storage.Partitions[0].PartitionRole='BasicData'
        $storage.Partitions[0].BitLockerAssessment.Status='Unsupported'
        {New-PrimeVhdxCapturePlan @arguments} | Should -Throw '*NotEncrypted*'
        Should -Invoke -ModuleName Prime.VhdxCapture Test-PrimeVhdxPlainNtfsSystemPartition -Times 0
    }
    It 'requires exact NTFS identity, sector geometry and boot signature; FVE is rejected' {
        $header=New-Object byte[] 512
        [Text.Encoding]::ASCII.GetBytes('NTFS    ').CopyTo($header,3)
        $header[12]=2;$header[510]=0x55;$header[511]=0xAA
        [Prime.Vhdx.Probe]::IsPlainNtfsHeader($header,512) | Should -BeTrue
        [Prime.Vhdx.Probe]::IsPlainNtfsHeader($header,4096) | Should -BeFalse
        [Text.Encoding]::ASCII.GetBytes('-FVE-FS-').CopyTo($header,3)
        [Prime.Vhdx.Probe]::IsPlainNtfsHeader($header,512) | Should -BeFalse
    }
    It 'publishes verified disks, hashes and provenance only after restoring flags' {
        $result = Invoke-TestVhdxCapture
        $result.Status | Should -Be Succeeded
        $storage.Disks[0].IsOffline | Should -BeFalse
        $storage.Disks[0].IsReadOnly | Should -BeFalse
        Test-Path $plan.Parameters.StagingPath | Should -BeFalse
        $manifest = Get-Content (Join-Path $result.CaptureSetPath 'capture-set.json') -Raw | ConvertFrom-Json
        $manifest.SourceFlagsRestored | Should -BeTrue
        $manifest.BootTested | Should -BeFalse
        $manifest.ApplicationTested | Should -BeFalse
        $manifest.Disks[0].FileSha256 | Should -Be ((Get-FileHash (Join-Path $result.CaptureSetPath 'disk-001.vhdx')).Hash.ToLowerInvariant())
        $manifest.Disks[0].Source.Partitions.Count | Should -Be 1
    }
    It 'captures a multi-disk set only after all sources are offline and read-only' {
        $storage.Disks += New-VhdxTestDisk source-two 12
        $storage.Partitions += New-VhdxTestPartition second-part source-two 12 'R:\'
        $arguments.SourceDiskStableId=@('source','source-two')
        $plan=New-PrimeVhdxCapturePlan @arguments
        $challenge=New-PrimeOperationConfirmationChallenge $plan
        $result=Invoke-TestVhdxCapture
        $result.DiskCount | Should -Be 2
        Test-Path (Join-Path $result.CaptureSetPath 'disk-002.vhdx') | Should -BeTrue
        $storage.Disks[2].IsOffline | Should -BeFalse
    }
    It 'rejects source/destination overlap, duplicate source selections and absent identities' {
        $arguments.SourceDiskStableId=@('destination')
        {New-PrimeVhdxCapturePlan @arguments} | Should -Throw '*different disks*'
        $arguments.SourceDiskStableId=@('source','source')
        {New-PrimeVhdxCapturePlan @arguments} | Should -Throw '*distinct*'
        $arguments.SourceDiskStableId=@('missing')
        {New-PrimeVhdxCapturePlan @arguments} | Should -Throw '*identity*'
    }
    It 'rejects the running OS, dynamic disks and unsupported sector sizes' {
        $storage.Disks[0].IsBoot=$true
        {New-PrimeVhdxCapturePlan @arguments} | Should -Throw '*running OS*'
        $storage.Disks[0].IsBoot=$false
        $storage.Partitions[0].GptType='af9b60a0-1431-4f62-bc68-3311714a69ad'
        {New-PrimeVhdxCapturePlan @arguments} | Should -Throw '*Dynamic*'
        $storage.Partitions[0].GptType='ebd0a0a2-b9e5-4433-87c0-68b6b72699c7'
        $storage.Disks[0].LogicalSectorSize=1024
        {New-PrimeVhdxCapturePlan @arguments} | Should -Throw '*sector geometry*'
    }
    It 'rejects encrypted, suspended, unknown or failed encryption assessment' -ForEach @(
        @{State='EncryptedLocked'},@{State='ProtectionSuspended'},@{State='Unknown'},@{State='AssessmentFailed'},@{State='Unsupported'}
    ) {
        $storage.Partitions[0].BitLockerAssessment.Status=$State
        {New-PrimeVhdxCapturePlan @arguments} | Should -Throw
    }
    It 'rejects encrypted and unknown FAT data while retaining unencrypted EFI support' {
        $storage.Partitions[0].FileSystem='FAT32'
        $storage.Partitions[0].BitLockerAssessment.Status='EncryptedUnlocked'
        {New-PrimeVhdxCapturePlan @arguments} | Should -Throw '*Encrypted source*'
        $storage.Partitions[0].BitLockerAssessment.Status='Unknown'
        {New-PrimeVhdxCapturePlan @arguments} | Should -Throw '*NotEncrypted*'
        $storage.Partitions[0].PartitionRole='EfiSystem'
        {New-PrimeVhdxCapturePlan @arguments} | Should -Not -Throw
    }
    It 'rejects insufficient space and paths owned by another partition' {
        $storage.Partitions[1].SizeRemainingBytes=128MB
        {New-PrimeVhdxCapturePlan @arguments} | Should -Throw '*free space*'
        { New-PrimeVhdxCapturePlan @arguments } |
            Should -Throw '*Required: 1207959552 bytes (1.1 GiB)*available: 134217728 bytes (0.1 GiB) free*'
        $storage.Partitions[1].SizeRemainingBytes=$null
        { New-PrimeVhdxCapturePlan @arguments } |
            Should -Throw '*free space could not be read*'
        $storage.Partitions[1].SizeRemainingBytes=20GB
        $arguments.DestinationRoot='Q:\capture'
        {New-PrimeVhdxCapturePlan @arguments} | Should -Throw '*selected destination*'
    }
    It 'rejects tampered plans or changed identities before any disk state mutation' {
        $plan.Parameters.Name='tampered'
        {Invoke-TestVhdxCapture} | Should -Throw
        $plan.Parameters.Name=$arguments.Name
        $storage.Disks[0].SerialNumber='replacement'
        {Invoke-TestVhdxCapture} | Should -Throw '*fresh discovery*'
        Should -Invoke -ModuleName Prime.VhdxCapture Set-Disk -Times 0
    }
    It 'refuses execution outside WinPE or without clean-shutdown acknowledgement' {
        Mock -ModuleName Prime.VhdxCapture Test-PrimeVhdxWinPE {$false}
        {Invoke-TestVhdxCapture} | Should -Throw '*requires WinPE*'
        Mock -ModuleName Prime.VhdxCapture Test-PrimeVhdxWinPE {$true}
        {Invoke-PrimeVhdxCapture -Plan $plan -Challenge $challenge -ConfirmedPlanId $plan.OperationId -ConfirmationText Y -CleanShutdownConfirmed:$false -RuntimeIdentity $identity} | Should -Throw '*clean server shutdown*'
        Should -Invoke -ModuleName Prime.VhdxCapture Set-Disk -Times 0
    }
    It 'retains staging, blocks publication and restores flags after provider failure' {
        Mock -ModuleName Prime.VhdxCapture Invoke-PrimeVhdxNativeCapture {throw 'mock native failure'}
        {Invoke-TestVhdxCapture} | Should -Throw '*mock native failure*'
        Test-Path $plan.Parameters.FinalPath | Should -BeFalse
        Test-Path (Join-Path $plan.Parameters.StagingPath 'failure.json') | Should -BeTrue
        $storage.Disks[0].IsOffline | Should -BeFalse
        $storage.Disks[0].IsReadOnly | Should -BeFalse
    }
    It 'blocks publication when byte count or logical hashes do not verify' {
        Mock -ModuleName Prime.VhdxCapture Invoke-PrimeVhdxNativeCapture {
            [pscustomobject]@{Verified=$true;VerifiedBytes=128MB;SourceLogicalSha256=('a'*64);ImageLogicalSha256=('b'*64)}
        }
        {Invoke-TestVhdxCapture} | Should -Throw '*verification did not pass*'
        Test-Path $plan.Parameters.FinalPath | Should -BeFalse
        $storage.Disks[0].IsOffline | Should -BeFalse
    }
    It 'restores the exact original read-only state' {
        $storage.Disks[0].IsReadOnly=$true
        $plan=New-PrimeVhdxCapturePlan @arguments
        $challenge=New-PrimeOperationConfirmationChallenge $plan
        [void](Invoke-TestVhdxCapture)
        $storage.Disks[0].IsOffline | Should -BeFalse
        $storage.Disks[0].IsReadOnly | Should -BeTrue
    }
    It 'blocks publication and records a restoration failure' {
        Mock -ModuleName Prime.VhdxCapture Set-Disk {param($Number,$IsReadOnly,$IsOffline)
            if ($PSBoundParameters.ContainsKey('IsOffline') -and -not $IsOffline) {throw 'mock restore failure'}
            if ($PSBoundParameters.ContainsKey('IsOffline')) {$storage.Disks[0].IsOffline=$IsOffline}
            if ($PSBoundParameters.ContainsKey('IsReadOnly')) {$storage.Disks[0].IsReadOnly=$IsReadOnly}
        }
        {Invoke-TestVhdxCapture} | Should -Throw '*could not be restored*'
        Test-Path $plan.Parameters.FinalPath | Should -BeFalse
        $failure=Get-Content (Join-Path $plan.Parameters.StagingPath 'failure.json') -Raw | ConvertFrom-Json
        $failure.PublicationBlocked | Should -BeTrue
        $failure.SourceFlagRestorationErrors.Count | Should -Be 1
    }
    It 'captures a critical disk Windows will not make read-only and records the refusal' {
        Mock -ModuleName Prime.VhdxCapture Set-Disk {param($Number,$IsReadOnly,$IsOffline)
            throw 'Operation not supported on a critical disk.'
        }
        $result = Invoke-TestVhdxCapture
        $result.Status | Should -Be Succeeded
        $manifest = Get-Content (Join-Path $result.CaptureSetPath 'capture-set.json') -Raw | ConvertFrom-Json
        $manifest.Disks[0].SourceProtection.IsOffline | Should -BeFalse
        $manifest.Disks[0].SourceProtection.IsReadOnly | Should -BeFalse
        $manifest.Disks[0].SourceProtection.WindowsRefusal | Should -BeLike '*IsReadOnly to True*critical disk*'
        $storage.Disks[0].IsOffline | Should -BeFalse
        $storage.Disks[0].IsReadOnly | Should -BeFalse
    }
    It 'records full protection when Windows allows the flag changes' {
        $result = Invoke-TestVhdxCapture
        $manifest = Get-Content (Join-Path $result.CaptureSetPath 'capture-set.json') -Raw | ConvertFrom-Json
        $manifest.Disks[0].SourceProtection.IsOffline | Should -BeTrue
        $manifest.Disks[0].SourceProtection.IsReadOnly | Should -BeTrue
        $manifest.Disks[0].SourceProtection.WindowsRefusal | Should -BeNullOrEmpty
    }
    It 'still fails on an unrelated flag-change error' {
        Mock -ModuleName Prime.VhdxCapture Set-Disk {throw 'Access is denied.'}
        {Invoke-TestVhdxCapture} | Should -Throw '*Access is denied*'
        Test-Path $plan.Parameters.FinalPath | Should -BeFalse
    }
    It 'captures used space from an unprotected critical disk after checking the allocation map' {
        Mock -ModuleName Prime.VhdxCapture Set-Disk {throw 'Operation not supported on a critical disk.'}
        Mock -ModuleName Prime.VhdxCapture Get-PrimeVhdxSparseMap {
            [pscustomobject]@{Sha256=('b'*64);PayloadBytes=[UInt64]32MB;Ranges=@()}
        }
        $plan = New-PrimeVhdxCapturePlan @arguments -Mode UsedSpace
        $challenge = New-PrimeOperationConfirmationChallenge $plan
        $result = Invoke-TestVhdxCapture
        $result.Status | Should -Be Succeeded
        Should -Invoke -ModuleName Prime.VhdxCapture Get-PrimeVhdxSparseMap -Times 3 -Exactly
    }
    It 'never overwrites an existing capture directory' {
        [void][IO.Directory]::CreateDirectory($plan.Parameters.StagingPath)
        {Invoke-TestVhdxCapture} | Should -Throw '*must be new*'
        Should -Invoke -ModuleName Prime.VhdxCapture Set-Disk -Times 0
    }
    It 'restores sources and retains staging on cancellation' {
        Mock -ModuleName Prime.VhdxCapture Invoke-PrimeVhdxNativeCapture {throw [OperationCanceledException]::new('Mock cancellation')}
        {Invoke-TestVhdxCapture} | Should -Throw '*Mock cancellation*'
        Test-Path $plan.Parameters.FinalPath | Should -BeFalse
        $storage.Disks[0].IsOffline | Should -BeFalse
        $storage.Disks[0].IsReadOnly | Should -BeFalse
    }
    It 'blocks publication when a destination mount path changes after capture' {
        Mock -ModuleName Prime.VhdxCapture Invoke-PrimeVhdxNativeCapture {
            $storage.Partitions[1].AccessPaths=@('Z:\')
            [pscustomobject]@{Verified=$true;VerifiedBytes=128MB;SourceLogicalSha256=('a'*64);ImageLogicalSha256=('a'*64)}
        }
        {Invoke-TestVhdxCapture} | Should -Throw '*not bound*'
        Test-Path $plan.Parameters.FinalPath | Should -BeFalse
        $storage.Disks[0].IsOffline | Should -BeFalse
        $storage.Disks[0].IsReadOnly | Should -BeFalse
    }
    Context 'Explicit used-space offline option' {
        BeforeEach {
            $offlineEvents=New-Object 'System.Collections.Generic.List[string]'
            $storage.Partitions[0].AccessPaths=@('Q:\','\\?\Volume{11111111-1111-1111-1111-111111111111}\')
            Mock -ModuleName Prime.VhdxCapture Get-PrimeVhdxSparseMap {
                [pscustomobject]@{Sha256=('b'*64);PayloadBytes=[UInt64]32MB;Ranges=@()}
            }
            Mock -ModuleName Prime.VhdxCapture ConvertTo-PrimeVhdxSparseMap {
                [pscustomobject]@{Sha256=('b'*64);PayloadBytes=[UInt64]32MB;Ranges=@()}
            }
            Mock -ModuleName Prime.VhdxCapture New-PrimeVhdxSourceVolumeLock {
                $guard=[pscustomobject]@{}
                $guard | Add-Member ScriptMethod Acquire {param($path,$disk,$offset,$length,$sector) $offlineEvents.Add('lock')}
                $guard | Add-Member ScriptMethod ReadMap { $offlineEvents.Add('map'); [pscustomobject]@{TestMap=$true} }
                $guard | Add-Member ScriptMethod Dispose { $offlineEvents.Add('release') }
                return $guard
            }
            $plan=New-PrimeVhdxCapturePlan @arguments -Mode UsedSpaceOffline
            $challenge=New-PrimeOperationConfirmationChallenge $plan
        }
        It 'rejects unsupported offline metadata geometry before changing source state' {
            $storage.Disks[0].LogicalSectorSize=4096
            {New-PrimeVhdxCapturePlan @arguments -Mode UsedSpaceOffline} | Should -Throw '*512-byte logical sectors*'
            Should -Invoke -ModuleName Prime.VhdxCapture Set-Disk -Times 0
        }
        It 'takes the source offline without attempting read-only and keeps full verification' {
            Mock -ModuleName Prime.VhdxCapture Set-Disk {
                param($Number,$IsReadOnly,$IsOffline)
                if ($PSBoundParameters.ContainsKey('IsReadOnly')) {throw 'Read-only must not be attempted'}
                if ($PSBoundParameters.ContainsKey('IsOffline')) {
                    $offlineEvents.Add('offline '+$IsOffline)
                    $storage.Disks[0].IsOffline=$IsOffline
                }
            }
            $result=Invoke-TestVhdxCapture
            $result.Status | Should -Be Succeeded
            ($offlineEvents -join ',') | Should -Be 'lock,map,offline True,release,offline False'
            $manifest=Get-Content (Join-Path $result.CaptureSetPath 'capture-set.json') -Raw | ConvertFrom-Json
            $manifest.Disks[0].SourceProtection.IsOffline | Should -BeTrue
            $manifest.Disks[0].SourceProtection.IsReadOnly | Should -BeFalse
            $manifest.Disks[0].Verification.Method | Should -Be 'PreservedBytesAndOmittedZerosComparisonAndSha256'
            $storage.Disks[0].IsOffline | Should -BeFalse
        }
        It 'stops before copying if offline is refused and saves the actual protection state' {
            Mock -ModuleName Prime.VhdxCapture Set-Disk { throw 'mock offline refusal' }
            {Invoke-TestVhdxCapture} | Should -Throw '*offline refusal*'
            Should -Invoke -ModuleName Prime.VhdxCapture Invoke-PrimeVhdxNativeCapture -Times 0
            ($offlineEvents -join ',') | Should -Be 'lock,map,release'
            $failure=Get-Content (Join-Path $plan.Parameters.StagingPath 'failure.json') -Raw | ConvertFrom-Json
            $failure.CaptureMode | Should -Be 'UsedSpaceOffline'
            $failure.SourceProtection.source.IsOffline | Should -BeFalse
            $failure.SourceProtection.source.WindowsRefusal | Should -BeLike '*offline refusal*'
            $failure.PublicationBlocked | Should -BeTrue
        }
        It 'closes the acquired handle if volume locking fails' {
            Mock -ModuleName Prime.VhdxCapture New-PrimeVhdxSourceVolumeLock {
                $guard=[pscustomobject]@{}
                $guard | Add-Member ScriptMethod Acquire {throw 'mock lock refused'}
                $guard | Add-Member ScriptMethod Dispose {$offlineEvents.Add('release')}
                return $guard
            }
            {Invoke-TestVhdxCapture} | Should -Throw '*lock refused*'
            ($offlineEvents -join ',') | Should -Be 'release'
            Should -Invoke -ModuleName Prime.VhdxCapture Set-Disk -Times 0
            Should -Invoke -ModuleName Prime.VhdxCapture Invoke-PrimeVhdxNativeCapture -Times 0
        }
        It 'rejects an allocation change under locks before taking the disk offline' {
            Mock -ModuleName Prime.VhdxCapture ConvertTo-PrimeVhdxSparseMap {
                [pscustomobject]@{Sha256=('c'*64);PayloadBytes=[UInt64]32MB;Ranges=@()}
            }
            {Invoke-TestVhdxCapture} | Should -Throw '*allocation changed*'
            Should -Invoke -ModuleName Prime.VhdxCapture Set-Disk -Times 0
            Should -Invoke -ModuleName Prime.VhdxCapture Invoke-PrimeVhdxNativeCapture -Times 0
            ($offlineEvents -join ',') | Should -Be 'lock,map,release'
        }
        It 'retains offline protection evidence and restores flags after a read-back failure' {
            Mock -ModuleName Prime.VhdxCapture Invoke-PrimeVhdxNativeCapture {throw 'mock logical disk mismatch'}
            {Invoke-TestVhdxCapture} | Should -Throw '*logical disk mismatch*'
            $failure=Get-Content (Join-Path $plan.Parameters.StagingPath 'failure.json') -Raw | ConvertFrom-Json
            $failure.SourceProtection.source.IsOffline | Should -BeTrue
            $failure.SourceProtection.source.IsReadOnly | Should -BeFalse
            $storage.Disks[0].IsOffline | Should -BeFalse
            $failure.PublicationBlocked | Should -BeTrue
        }
    }

}
