#Requires -Version 5.1
Describe 'Guarded VHDX disk restore' {
    BeforeAll {
        $root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
        Import-Module (Join-Path $root 'src/Restore/Prime.VhdxRestore.psd1') -Force
        Import-Module (Join-Path $root 'src/Core/Confirmation/Prime.Confirmation.psd1')
        function New-RestoreFixtureDisk($Id,$Number,$Size){
            [pscustomobject]@{StableId=$Id;DiskNumber=$Number;IdentityKind='UniqueId';UniqueId=('device-'+$Id);SerialNumber=('serial-'+$Id);BusType='SCSI';SizeBytes=$Size;LogicalSectorSize=512;PhysicalSectorSize=4096;IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$false;HealthStatus='Healthy';OperationalStatus=@('Online');SafetyFlags=@();ProtectedReasons=@();AddressableForMutation=$true;PartitionStyle='GPT';Guid='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';FriendlyName=$Id}
        }
        function Invoke-RestoreFixture {
            param([Threading.CancellationToken]$Token=[Threading.CancellationToken]::None)
            Invoke-PrimeVhdxRestore -Plan $plan -Challenge $challenge -ConfirmedPlanId $plan.OperationId -ConfirmationText Y -CancellationToken $Token
        }
    }
    BeforeEach {
        $folder=Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'));[void](New-Item -ItemType Directory -Path $folder)
        $imagePath=Join-Path $folder 'disk-001.vhdx';[IO.File]::WriteAllText($imagePath,'mock container')
        $manifestPath=Join-Path $folder 'capture-set.json'
        $manifest=[ordered]@{SchemaId='evac.vhdx-capture-set';SchemaVersion='1.0';Status='Verified';ProviderId='microsoft.virtdisk';CaptureType='OfflineUsedSpaceVhdx';Name='Fixture';SourceFlagsRestored=$true;CleanShutdownAcknowledged=$true;Disks=@([ordered]@{FileName='disk-001.vhdx';FileSha256=(Get-FileHash $imagePath).Hash.ToLowerInvariant();Source=[ordered]@{FileName='disk-001.vhdx';SizeBytes=3MB;LogicalSectorSize=512;PartitionStyle='GPT'};Verification=[ordered]@{Verified=$true;VerifiedBytes=3MB;SourceLogicalSha256=('a'*64);ImageLogicalSha256=('a'*64);Method='PreservedBytesAndOmittedZerosComparisonAndSha256'}})}
        $manifest | ConvertTo-Json -Depth 8 | Set-Content $manifestPath
        $storage=[pscustomobject]@{Disks=@((New-RestoreFixtureDisk source 2 20GB),(New-RestoreFixtureDisk target 9 3MB));Partitions=@([pscustomobject]@{StableId='source-volume';ParentDiskStableId='source';DiskNumber=2;PartitionNumber=1;OffsetBytes=1MB;SizeBytes=19GB;AccessPaths=@($folder+[IO.Path]::DirectorySeparatorChar);FileSystem='NTFS';IsReadOnly=$false;IsBoot=$false;IsSystem=$false;ProtectedReasons=@()})}
        $info=[pscustomobject]@{SizeBytes=3MB;LogicalSectorSize=512;PartitionStyle='GPT';DiskGuid='11111111-1111-1111-1111-111111111111'}
        Mock -ModuleName Prime.VhdxRestore Get-PrimeStorageInventory {$storage}
        Mock -ModuleName Prime.VhdxRestore Get-VhdxRestoreImageInfo {$info}
        Mock -ModuleName Prime.VhdxRestore Test-VhdxRestoreWinPE {$true}
        Mock -ModuleName Prime.VhdxRestore Set-VhdxRestoreOffline {$storage.Disks[1].IsOffline=$true;$storage.Disks[1].SafetyFlags=@('Offline','DiskOperationalStatusNotHealthy');$storage.Disks[1].OperationalStatus=@('Offline');$storage.Disks[1].AddressableForMutation=$false}
        $lease=[pscustomobject]@{Current=$true;Disposals=0};$lease | Add-Member ScriptMethod IsCurrent {$this.Current};$lease | Add-Member ScriptMethod Dispose {$this.Disposals++}
        Mock -ModuleName Prime.VhdxRestore Open-VhdxRestoreLease {$lease}
        $image=[pscustomobject]@{SizeBytes=3MB;LogicalSectorSize=512;PartitionStyle='GPT';DiskGuid=$info.DiskGuid;DiskNumber=77;Data=[IO.MemoryStream]::new();Disposed=$false};$image | Add-Member ScriptMethod Dispose {$this.Disposed=$true;$this.Data.Dispose()}
        Mock -ModuleName Prime.VhdxRestore Open-VhdxRestoreImage {$image}
        $targetStreamFixture=[IO.MemoryStream]::new()
        Mock -ModuleName Prime.VhdxRestore Open-VhdxRestoreTarget {$targetStreamFixture}
        $worker=[pscustomobject]@{Complete=$true;VerifiedSha256=('a'*64);Started=$false;Disposed=$false}
        $worker | Add-Member ScriptMethod Start {param($Source,$Target,$Length,$Digest);$this.Started=$true}
        $worker | Add-Member ScriptMethod CheckResult {}
        $worker | Add-Member ScriptMethod Dispose {$this.Disposed=$true}
        Mock -ModuleName Prime.VhdxRestore New-VhdxRestoreCopyJob {$worker}
        $plan=New-PrimeVhdxRestorePlan -CaptureSetPath $folder -ImageFileName disk-001.vhdx -TargetDiskStableId target
        $challenge=New-PrimeOperationConfirmationChallenge $plan
    }
    It 'plans a whole-disk overwrite without taking any disk offline' {
        $plan.Parameters.DestroysAllExistingData | Should -BeTrue
        $plan.Parameters.RequiredConfirmation | Should -Be Y
        $plan.PlannedMutations.Count | Should -Be 3
        $plan.Parameters.Source.Disk.StableId | Should -Be source
        Should -Invoke -ModuleName Prime.VhdxRestore Set-VhdxRestoreOffline -Times 0
    }
    It 'writes only after explicit bound confirmation and leaves a verified offline target with a journal' {
        $result=Invoke-RestoreFixture
        $result.Verified | Should -BeTrue
        $result.BootTested | Should -BeFalse
        $result.TargetRemainsOffline | Should -BeTrue
        $worker.Started | Should -BeTrue
        $worker.Disposed | Should -BeTrue
        $lease.Disposals | Should -Be 2
        $image.Disposed | Should -BeTrue
        $events=@(Get-Content $result.JournalPath | ForEach-Object {$_ | ConvertFrom-Json})
        $events[-1].Stage | Should -Be Verified
        Should -Invoke -ModuleName Prime.VhdxRestore Set-VhdxRestoreOffline -Exactly 1
    }
    It 'updates active copy progress for disk-sized byte counts' -ForEach @(
        @{Total=[long]500107862016;Done=[long]250053931008;Percent=50},
        @{Total=[long]4TB;Done=[long]3TB;Percent=75},
        @{Total=[long]1GB;Done=[long]1GB;Percent=100},
        @{Total=[long]0;Done=[long]0;Percent=0}
    ) {
        $worker | Add-Member NoteProperty PollCount 0
        $worker | Add-Member NoteProperty CopyTotal $Total
        $worker | Add-Member NoteProperty CopyDone $Done
        # The native worker initially exposes zero before its thread sets total.
        # Exercise the same progress call site both before and after that update.
        $worker | Add-Member ScriptProperty TotalBytes {if($this.PollCount -eq 1){return [long]0};return $this.CopyTotal}
        $worker | Add-Member ScriptProperty CompletedBytes {if($this.PollCount -eq 1){return [long]0};return $this.CopyDone}
        $worker | Add-Member NoteProperty Stage 'Writing'
        $worker | Add-Member ScriptProperty Complete {$this.PollCount++;return $this.PollCount -gt 2} -Force
        Mock -ModuleName Prime.VhdxRestore Write-Progress {}
        Mock -ModuleName Prime.VhdxRestore Start-Sleep {}
        $result=Invoke-RestoreFixture
        $result.Verified | Should -BeTrue
        $worker.PollCount | Should -Be 3
        $expectedUpdates=if($Percent -eq 0){2}else{1}
        Should -Invoke -ModuleName Prime.VhdxRestore Write-Progress -Times $expectedUpdates -Exactly -ParameterFilter {
            $Id -eq 74 -and $PercentComplete -eq $Percent -and -not $Completed
        }
        $worker.Disposed | Should -BeTrue
        $image.Disposed | Should -BeTrue
        $lease.Disposals | Should -Be 2
        $storage.Disks[1].IsOffline | Should -BeTrue
    }
    It 'rejects a smaller or larger target' -ForEach @(@{Size=2MB},@{Size=4MB}) {
        $storage.Disks[1].SizeBytes=$Size
        {New-PrimeVhdxRestorePlan -CaptureSetPath $folder -ImageFileName disk-001.vhdx -TargetDiskStableId target} | Should -Throw '*eligible target*'
    }
    It 'rejects unsafe or unknown target state' -ForEach @(
        @{Field='IsBoot';Value=$true},@{Field='IsSystem';Value=$true},@{Field='IsReadOnly';Value=$true},@{Field='IsBoot';Value=$null},@{Field='IsOffline';Value=$true},@{Field='BusType';Value='USB'},@{Field='IdentityKind';Value='DiskNumber'},@{Field='HealthStatus';Value='Unknown'},@{Field='LogicalSectorSize';Value=4096},@{Field='SafetyFlags';Value=@('DiskHealthUnknown')}
    ) {
        $storage.Disks[1].$Field=$Value
        {New-PrimeVhdxRestorePlan -CaptureSetPath $folder -ImageFileName disk-001.vhdx -TargetDiskStableId target} | Should -Throw '*eligible target*'
    }
    It 'protects capture storage even when it matches capacity' {
        $storage.Disks[0].SizeBytes=3MB
        {New-PrimeVhdxRestorePlan -CaptureSetPath $folder -ImageFileName disk-001.vhdx -TargetDiskStableId source} | Should -Throw '*eligible target*'
    }
    It 'protects another disk carrying the captured GPT identity' {
        $storage.Disks+=New-RestoreFixtureDisk original 12 3MB;$storage.Disks[2].Guid=$info.DiskGuid
        {New-PrimeVhdxRestorePlan -CaptureSetPath $folder -ImageFileName disk-001.vhdx -TargetDiskStableId target} | Should -Throw '*eligible target*'
    }
    It 'refuses an ambiguous stable identity' {
        $storage.Disks+=New-RestoreFixtureDisk target 10 3MB
        {New-PrimeVhdxRestorePlan -CaptureSetPath $folder -ImageFileName disk-001.vhdx -TargetDiskStableId target} | Should -Throw '*unique eligible*'
    }
    It 'requires correct confirmation before inspecting or changing storage' {
        {Invoke-PrimeVhdxRestore -Plan $plan -Challenge $challenge -ConfirmedPlanId $plan.OperationId -ConfirmationText No} | Should -Throw '*phrase*'
        Should -Invoke -ModuleName Prime.VhdxRestore Open-VhdxRestoreLease -Times 0
        Should -Invoke -ModuleName Prime.VhdxRestore Set-VhdxRestoreOffline -Times 0
    }
    It 'refuses full Windows execution' {
        Mock -ModuleName Prime.VhdxRestore Test-VhdxRestoreWinPE {$false}
        {Invoke-RestoreFixture} | Should -Throw '*WinPE*'
        Should -Invoke -ModuleName Prime.VhdxRestore Set-VhdxRestoreOffline -Times 0
    }
    It 'rejects changed source bytes before taking the target offline' {
        [IO.File]::WriteAllText($imagePath,'tampered container')
        {Invoke-RestoreFixture} | Should -Throw '*digest mismatch*'
        Should -Invoke -ModuleName Prime.VhdxRestore Set-VhdxRestoreOffline -Times 0
    }
    It 'rejects a changed manifest before target mutation' {
        $manifest.Name='changed';$manifest | ConvertTo-Json -Depth 8 | Set-Content $manifestPath
        {Invoke-RestoreFixture} | Should -Throw '*plan changed*'
        Should -Invoke -ModuleName Prime.VhdxRestore Set-VhdxRestoreOffline -Times 0
    }
    It 'rejects changed target identity after opening its handle' {
        Mock -ModuleName Prime.VhdxRestore Open-VhdxRestoreTarget {$storage.Disks[1].UniqueId='changed';$targetStreamFixture}
        {Invoke-RestoreFixture} | Should -Throw '*hardware or geometry changed*'
        $worker.Started | Should -BeFalse
    }
    It 'checks custody immediately before writing' {
        Mock -ModuleName Prime.VhdxRestore Open-VhdxRestoreTarget {$lease.Current=$false;$targetStreamFixture}
        {Invoke-RestoreFixture} | Should -Throw '*custody changed*'
        $worker.Started | Should -BeFalse
    }
    It 'honors cancellation before changing target state' {
        $cancel=[Threading.CancellationTokenSource]::new();$cancel.Cancel()
        try{{Invoke-RestoreFixture -Token $cancel.Token} | Should -Throw '*cancel*';Should -Invoke -ModuleName Prime.VhdxRestore Set-VhdxRestoreOffline -Times 0}finally{$cancel.Dispose()}
    }
    It 'records partial-write failures and disposes all custody without bringing the target online' {
        $worker | Add-Member ScriptMethod CheckResult {throw 'fixture write failure'} -Force
        {Invoke-RestoreFixture} | Should -Throw '*fixture write failure*'
        $worker.Disposed | Should -BeTrue
        $image.Disposed | Should -BeTrue
        $lease.Disposals | Should -Be 2
        $storage.Disks[1].IsOffline | Should -BeTrue
        $events=@(Get-Content (Join-Path $folder ('restore-'+$plan.OperationId+'.jsonl')) | ForEach-Object {$_ | ConvertFrom-Json})
        $events[-1].Stage | Should -Be Failed
        $events[-1].TargetMutationStarted | Should -BeTrue
    }
    It 'refuses unpublished captures and traversal file names' {
        $manifest.Status='Staging';$manifest | ConvertTo-Json -Depth 8 | Set-Content $manifestPath
        {New-PrimeVhdxRestorePlan -CaptureSetPath $folder -ImageFileName disk-001.vhdx -TargetDiskStableId target} | Should -Throw '*published verified*'
        $manifest.Status='Verified';$manifest.Disks[0].FileName='../other.vhdx';$manifest | ConvertTo-Json -Depth 8 | Set-Content $manifestPath
        {New-PrimeVhdxRestorePlan -CaptureSetPath $folder -ImageFileName '../other.vhdx' -TargetDiskStableId target} | Should -Throw '*metadata is invalid*'
    }
}
Describe 'VHDX native logical-copy engine' {
    BeforeAll {
        if(-not ('Prime.VhdxRestore.CopyJob' -as [type])){Add-Type -Path (Join-Path $PSScriptRoot '../../src/Restore/VhdxRestoreNative.cs')}
        function Get-ByteDigest([byte[]]$Data){$h=[Security.Cryptography.SHA256]::Create();try{([BitConverter]::ToString($h.ComputeHash($Data))).Replace('-','').ToLowerInvariant()}finally{$h.Dispose()}}
    }
    It 'restores metadata and sparse zeros over existing nonzero data, then verifies every byte' {
        $bytes=New-Object byte[] (3MB);$bytes[0]=17;$bytes[1MB]=99;$bytes[-1]=45
        $old=New-Object byte[] (3MB);for($i=0;$i -lt $old.Length;$i++){$old[$i]=255}
        $source=[IO.MemoryStream]::new($bytes,$false);$target=[IO.MemoryStream]::new($old,$true);$job=[Prime.VhdxRestore.CopyJob]::new()
        try{$job.Start($source,$target,$bytes.Length,(Get-ByteDigest $bytes));while(-not $job.Complete){Start-Sleep -Milliseconds 10};$job.CheckResult();$job.VerifiedSha256 | Should -Be (Get-ByteDigest $bytes);$old[0] | Should -Be 17;$old[1MB] | Should -Be 99;$old[2MB] | Should -Be 0;$old[-1] | Should -Be 45}
        finally{$job.Dispose();$source.Dispose();$target.Dispose()}
    }
    It 'does not commit boot metadata when the source logical digest is wrong' {
        $bytes=New-Object byte[] (3MB);$bytes[0]=99;$source=[IO.MemoryStream]::new($bytes,$false);$target=[IO.MemoryStream]::new((New-Object byte[] (3MB)),$true);$job=[Prime.VhdxRestore.CopyJob]::new()
        try{$job.Start($source,$target,$bytes.Length,('a'*64));while(-not $job.Complete){Start-Sleep -Milliseconds 10};{$job.CheckResult()} | Should -Throw '*logical digest differs*';$target.Position=0;$target.ReadByte() | Should -Be 0}
        finally{$job.Dispose();$source.Dispose();$target.Dispose()}
    }
    It 'stops a cancelled copy and reports an incomplete destination' {
        $source=[IO.MemoryStream]::new((New-Object byte[] (3MB)),$false);$target=[IO.MemoryStream]::new((New-Object byte[] (3MB)),$true);$job=[Prime.VhdxRestore.CopyJob]::new()
        try{$job.Cancel();$job.Start($source,$target,3MB,('a'*64));while(-not $job.Complete){Start-Sleep -Milliseconds 10};{$job.CheckResult()} | Should -Throw '*cancelled*'}finally{$job.Dispose();$source.Dispose();$target.Dispose()}
    }
}

Describe 'VHDX stream failures' {
    BeforeAll {
        if(-not ('Prime.VhdxRestore.CopyJob' -as [type])){Add-Type -Path (Join-Path $PSScriptRoot '../../src/Restore/VhdxRestoreNative.cs')}
        if(-not ('EvacRestoreFaultStream' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Threading;
public sealed class EvacRestoreFaultStream : MemoryStream {
    public bool CorruptReads;
    public long FailWriteAt=-1;
    public long FailReadAt=-1;
    public int MaxRead=int.MaxValue;
    public int DelayRead;
    public EvacRestoreFaultStream(byte[] bytes) : base(bytes,true) {}
    public override int Read(byte[] buffer,int offset,int count){if(FailReadAt>=0 && Position>=FailReadAt)throw new IOException("fixture disk read failed");if(DelayRead>0)Thread.Sleep(DelayRead);int read=base.Read(buffer,offset,Math.Min(count,MaxRead));if(CorruptReads && read>0)buffer[offset]^=1;return read;}
    public override void Write(byte[] bytes,int offset,int count){if(FailWriteAt>=0 && Position>=FailWriteAt)throw new IOException("fixture disk write failed");base.Write(bytes,offset,count);}
}
'@
        }
        function Get-FaultFixtureDigest($Bytes){$hash=[Security.Cryptography.SHA256]::Create();try{([BitConverter]::ToString($hash.ComputeHash($Bytes))).Replace('-','').ToLowerInvariant()}finally{$hash.Dispose()}}
    }
    It 'rejects target read-back corruption even when all writes returned successfully' {
        $bytes=New-Object byte[] (3MB);$source=[IO.MemoryStream]::new($bytes,$false);$target=[EvacRestoreFaultStream]::new((New-Object byte[] (3MB)));$target.CorruptReads=$true;$job=[Prime.VhdxRestore.CopyJob]::new()
        try{$job.Start($source,$target,3MB,(Get-FaultFixtureDigest $bytes));while(-not $job.Complete){Start-Sleep -Milliseconds 10};{$job.CheckResult()} | Should -Throw '*read-back mismatch*'}finally{$job.Dispose();$source.Dispose();$target.Dispose()}
    }
    It 'fails a partial device write without committing the source boot prefix' {
        $bytes=New-Object byte[] (3MB);$bytes[0]=55;$source=[IO.MemoryStream]::new($bytes,$false);$target=[EvacRestoreFaultStream]::new((New-Object byte[] (3MB)));$target.FailWriteAt=1MB;$job=[Prime.VhdxRestore.CopyJob]::new()
        try{$job.Start($source,$target,3MB,(Get-FaultFixtureDigest $bytes));while(-not $job.Complete){Start-Sleep -Milliseconds 10};{$job.CheckResult()} | Should -Throw '*fixture disk write failed*';$target.Position=0;$target.ReadByte() | Should -Be 0}finally{$job.Dispose();$source.Dispose();$target.Dispose()}
    }
    It 'handles short stream reads without silently truncating data' {
        $bytes=New-Object byte[] (3MB);$bytes[-1]=71;$source=[EvacRestoreFaultStream]::new($bytes);$source.MaxRead=3072;$target=[IO.MemoryStream]::new((New-Object byte[] (3MB)),$true);$job=[Prime.VhdxRestore.CopyJob]::new()
        try{$job.Start($source,$target,3MB,(Get-FaultFixtureDigest $bytes));while(-not $job.Complete){Start-Sleep -Milliseconds 10};$job.CheckResult();$target.Position=3MB-1;$target.ReadByte() | Should -Be 71}finally{$job.Dispose();$source.Dispose();$target.Dispose()}
    }
    It 'copies many pipelined blocks byte-for-byte with a ragged final block' {
        $length=(9*1MB)+512;$bytes=New-Object byte[] $length;(New-Object Random 12345).NextBytes($bytes)
        $source=[IO.MemoryStream]::new($bytes,$false);$old=New-Object byte[] $length;for($i=0;$i -lt $old.Length;$i++){$old[$i]=255};$target=[IO.MemoryStream]::new($old,$true);$job=[Prime.VhdxRestore.CopyJob]::new()
        try{$job.Start($source,$target,$length,(Get-FaultFixtureDigest $bytes));while(-not $job.Complete){Start-Sleep -Milliseconds 10};$job.CheckResult();$job.Stage | Should -Be 'Verified';$job.CompletedBytes | Should -Be $length;(Get-FaultFixtureDigest $old) | Should -Be (Get-FaultFixtureDigest $bytes)}finally{$job.Dispose();$source.Dispose();$target.Dispose()}
    }
    It 'fails cleanly without hanging when a source read fails mid-stream and never commits the prefix' {
        $bytes=New-Object byte[] (8MB);$bytes[0]=55;$source=[EvacRestoreFaultStream]::new($bytes);$source.FailReadAt=4MB;$target=[IO.MemoryStream]::new((New-Object byte[] (8MB)),$true);$job=[Prime.VhdxRestore.CopyJob]::new()
        try{$job.Start($source,$target,8MB,(Get-FaultFixtureDigest $bytes));$watch=[Diagnostics.Stopwatch]::StartNew();while(-not $job.Complete -and $watch.ElapsedMilliseconds -lt 10000){Start-Sleep -Milliseconds 10};$job.Complete | Should -BeTrue;{$job.CheckResult()} | Should -Throw '*fixture disk read failed*';$target.Position=0;$target.ReadByte() | Should -Be 0}finally{$job.Dispose();$source.Dispose();$target.Dispose()}
    }
    It 'fails when the destination cannot be read back after successful writes' {
        $length=7MB;$bytes=New-Object byte[] $length;$source=[IO.MemoryStream]::new($bytes,$false);$target=[EvacRestoreFaultStream]::new((New-Object byte[] $length));$target.FailReadAt=3MB;$job=[Prime.VhdxRestore.CopyJob]::new()
        try{$job.Start($source,$target,$length,(Get-FaultFixtureDigest $bytes));$watch=[Diagnostics.Stopwatch]::StartNew();while(-not $job.Complete -and $watch.ElapsedMilliseconds -lt 10000){Start-Sleep -Milliseconds 10};$job.Complete | Should -BeTrue;$job.Stage | Should -Be 'Failed';$job.CompletedBytes | Should -Be 3MB;$job.VerifiedSha256 | Should -BeNullOrEmpty;{$job.CheckResult()} | Should -Throw '*fixture disk read failed*'}
        finally{$job.Dispose();$source.Dispose();$target.Dispose()}
    }
    It 'cancels while reading back the destination without reporting a verified result' {
        $length=8MB;$bytes=New-Object byte[] $length;$source=[IO.MemoryStream]::new($bytes,$false);$target=[EvacRestoreFaultStream]::new((New-Object byte[] $length));$target.DelayRead=100;$job=[Prime.VhdxRestore.CopyJob]::new()
        try{
            $job.Start($source,$target,$length,(Get-FaultFixtureDigest $bytes))
            $watch=[Diagnostics.Stopwatch]::StartNew()
            while(($job.Stage -ne 'Verifying' -or $job.CompletedBytes -lt 1MB) -and -not $job.Complete -and $watch.ElapsedMilliseconds -lt 10000){Start-Sleep -Milliseconds 5}
            $job.Stage | Should -Be 'Verifying'
            $job.Cancel()
            $watch.Restart()
            while(-not $job.Complete -and $watch.ElapsedMilliseconds -lt 10000){Start-Sleep -Milliseconds 10}
            $job.Complete | Should -BeTrue
            $job.Stage | Should -Be 'Cancelled'
            $job.VerifiedSha256 | Should -BeNullOrEmpty
            {$job.CheckResult()} | Should -Throw '*cancelled*'
        }finally{$job.Dispose();$source.Dispose();$target.Dispose()}
    }
    It 'fails cleanly without hanging when a late destination write fails in a multi-block copy' {
        $bytes=New-Object byte[] (8MB);$bytes[0]=55;$source=[IO.MemoryStream]::new($bytes,$false);$target=[EvacRestoreFaultStream]::new((New-Object byte[] (8MB)));$target.FailWriteAt=6MB;$job=[Prime.VhdxRestore.CopyJob]::new()
        try{$job.Start($source,$target,8MB,(Get-FaultFixtureDigest $bytes));$watch=[Diagnostics.Stopwatch]::StartNew();while(-not $job.Complete -and $watch.ElapsedMilliseconds -lt 10000){Start-Sleep -Milliseconds 10};$job.Complete | Should -BeTrue;{$job.CheckResult()} | Should -Throw '*fixture disk write failed*';$target.Position=0;$target.ReadByte() | Should -Be 0}finally{$job.Dispose();$source.Dispose();$target.Dispose()}
    }
    It 'cancels after data writes and keeps primary boot metadata invalidated' {
        $bytes=New-Object byte[] (3MB);$bytes[0]=55;$bytes[1MB]=33;$source=[EvacRestoreFaultStream]::new($bytes);$source.DelayRead=100;$target=[IO.MemoryStream]::new((New-Object byte[] (3MB)),$true);$job=[Prime.VhdxRestore.CopyJob]::new()
        try{$job.Start($source,$target,3MB,(Get-FaultFixtureDigest $bytes));$watch=[Diagnostics.Stopwatch]::StartNew();while($job.CompletedBytes -lt 2MB -and -not $job.Complete -and $watch.ElapsedMilliseconds -lt 5000){Start-Sleep -Milliseconds 5};$job.Cancel();while(-not $job.Complete){Start-Sleep -Milliseconds 10};{$job.CheckResult()} | Should -Throw '*cancelled*';$target.Position=0;$target.ReadByte() | Should -Be 0;$target.Position=1MB;$target.ReadByte() | Should -Be 33}finally{$job.Dispose();$source.Dispose();$target.Dispose()}
    }
}
