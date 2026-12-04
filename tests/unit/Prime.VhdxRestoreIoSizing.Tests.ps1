#Requires -Version 5.1
# Ordinary streams only; no image attachment or device access.
Describe 'VHDX restore request sizing' {
    BeforeAll {
        if(-not ('Prime.VhdxRestore.CopyJob' -as [type])){Add-Type -Path (Join-Path $PSScriptRoot '../../src/Restore/VhdxRestoreNative.cs')}
        Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Collections.Generic;
public sealed class EvacSizingStream : MemoryStream {
    public readonly List<string> Events=new List<string>();
    public int LargestRead, MaxRead=int.MaxValue;
    public bool CorruptReads, FailBodyWrite, FailFlush;
    public long FailReadAt=-1;
    public object CancelOnWrite, CancelOnRead;
    public EvacSizingStream(byte[] data) : base(data,true) {}
    public override int Read(byte[] data,int offset,int count) {
        LargestRead=Math.Max(LargestRead,count);
        if(FailReadAt>=0 && Position>=FailReadAt)throw new IOException("fixture read failure");
        int n=base.Read(data,offset,Math.Min(count,MaxRead));
        if(CorruptReads && n>0)data[offset]^=1;
        if(CancelOnRead!=null)CancelOnRead.GetType().GetMethod("Cancel").Invoke(CancelOnRead,null);
        return n;
    }
    public override void Write(byte[] data,int offset,int count) {
        Events.Add("W:"+Position+":"+count);
        if(FailBodyWrite && Position>=1048576)throw new IOException("fixture write failure");
        base.Write(data,offset,count);
        if(CancelOnWrite!=null && Position>1048576)CancelOnWrite.GetType().GetMethod("Cancel").Invoke(CancelOnWrite,null);
    }
    public override void Flush() {
        Events.Add("F");
        if(FailFlush && Position>1048576)throw new IOException("fixture flush failure");
        base.Flush();
    }
}
'@
        function Get-SizingDigest([byte[]]$Data){
            $h=[Security.Cryptography.SHA256]::Create()
            try{([BitConverter]::ToString($h.ComputeHash($Data))).Replace('-','').ToLowerInvariant()}finally{$h.Dispose()}
        }
        function Wait-SizingJob($Job){
            $watch=[Diagnostics.Stopwatch]::StartNew()
            while(-not $Job.Complete -and $watch.ElapsedMilliseconds -lt 10000){Start-Sleep -Milliseconds 5}
            $Job.Complete | Should -BeTrue
        }
    }
    It 'retains defaults and rejects unsupported sizes' {
        $job=[Prime.VhdxRestore.CopyJob]::new()
        try{$job.WriteRequestMiB | Should -Be 1;$job.VerificationRequestMiB | Should -Be 1}finally{$job.Dispose()}
        foreach($size in @(0,2,3,16,-1)){
            {[Prime.VhdxRestore.CopyJob]::new($size,1)} | Should -Throw '*1, 4 or 8*'
            {[Prime.VhdxRestore.CopyJob]::new(1,$size)} | Should -Throw '*1, 4 or 8*'
        }
    }
    It 'uses 4 MiB writes and 4 MiB verification reads through the restore factory' {
        Import-Module (Join-Path $PSScriptRoot '../../src/Restore/Prime.VhdxRestore.psd1') -Force
        $module=Get-Module Prime.VhdxRestore
        $job=& $module {New-VhdxRestoreCopyJob}
        $length=9MB+512;$data=New-Object byte[] $length;[Random]::new(173).NextBytes($data)
        $source=[EvacSizingStream]::new($data);$target=[EvacSizingStream]::new((New-Object byte[] $length))
        try{
            $digest=Get-SizingDigest $data
            $job.Start($source,$target,$length,$digest);Wait-SizingJob $job;$job.CheckResult()
            $target.LargestRead | Should -Be 4MB
            $source.LargestRead | Should -Be 4MB
            @($target.Events | Where-Object {$_ -like 'W:*' -and [int](($_ -split ':')[2]) -gt 4MB}).Count | Should -Be 0
            @($target.Events | Where-Object {$_ -like 'W:*:4194304'}).Count | Should -BeGreaterThan 0
            $job.CompletedBytes | Should -Be $length
            $job.VerifiedSha256 | Should -Be $digest
        }finally{$job.Dispose();$source.Dispose();$target.Dispose()}
    }
    It 'preserves preflight rejection before any target mutation with mixed requests' {
        $source=[EvacSizingStream]::new((New-Object byte[] (3MB)))
        $target=[EvacSizingStream]::new((New-Object byte[] (3MB)))
        $job=[Prime.VhdxRestore.CopyJob]::new(8,4)
        try{
            {$job.Start($source,$target,2MB,('a'*64))} | Should -Throw '*stream contract*'
            {$job.Start($source,$target,(3MB+1),('a'*64))} | Should -Throw '*stream contract*'
            {$job.Start($source,$target,3MB,'invalid')} | Should -Throw '*stream contract*'
            {$job.Start($source,$source,3MB,('a'*64))} | Should -Throw '*stream contract*'
            $target.Events.Count | Should -Be 0
            $job.Stage | Should -Be Pending
        }finally{$job.Dispose();$source.Dispose();$target.Dispose()}
    }
    It 'copies ordered bytes with requests <W>/<V> and a ragged tail' -ForEach @(
        @{W=1;V=1},@{W=1;V=4},@{W=1;V=8},@{W=4;V=1},@{W=4;V=4},@{W=4;V=8},@{W=8;V=1},@{W=8;V=4},@{W=8;V=8}
    ) {
        $length=17MB+512;$data=New-Object byte[] $length;[Random]::new(123).NextBytes($data)
        $source=[EvacSizingStream]::new($data);$target=[EvacSizingStream]::new((New-Object byte[] $length));$job=[Prime.VhdxRestore.CopyJob]::new($W,$V)
        try{
            $digest=Get-SizingDigest $data;$job.Start($source,$target,$length,$digest);Wait-SizingJob $job;$job.CheckResult()
            $job.VerifiedSha256 | Should -Be $digest
            (Get-SizingDigest $target.ToArray()) | Should -Be $digest
            $source.LargestRead | Should -Be ($W*1MB);$target.LargestRead | Should -Be ($V*1MB)
            $target.Events[0] | Should -Be 'W:0:1048576';$target.Events[1] | Should -Be F
            $firstBody=if($W -eq 1){1MB}else{($W-1)*1MB}
            $target.Events[2] | Should -Be ('W:1048576:'+$firstBody)
            ($target.Events -join ',') | Should -Match ',F,W:0:1048576,F$'
            @($target.Events | Where-Object {$_ -eq 'W:0:1048576'}).Count | Should -Be 2
        }finally{$job.Dispose();$source.Dispose();$target.Dispose()}
    }
    It 'handles a source smaller than the selected request and repeated short reads' {
        $data=New-Object byte[] (3MB+512);[Random]::new(91).NextBytes($data)
        $source=[EvacSizingStream]::new($data);$source.MaxRead=3072
        $target=[EvacSizingStream]::new((New-Object byte[] $data.Length));$target.MaxRead=1536
        $job=[Prime.VhdxRestore.CopyJob]::new(8,4)
        try{$job.Start($source,$target,$data.Length,(Get-SizingDigest $data));Wait-SizingJob $job;$job.CheckResult();(Get-SizingDigest $target.ToArray()) | Should -Be (Get-SizingDigest $data)}
        finally{$job.Dispose();$source.Dispose();$target.Dispose()}
    }
    It 'keeps exactly the first MiB invalid on <Fault> with larger requests' -ForEach @(
        @{Fault='digest'},@{Fault='write'},@{Fault='read'},@{Fault='flush'},@{Fault='cancel'}
    ) {
        $length=17MB+512;$data=New-Object byte[] $length;[Random]::new(45).NextBytes($data)
        $source=[EvacSizingStream]::new($data);$target=[EvacSizingStream]::new((New-Object byte[] $length));$job=[Prime.VhdxRestore.CopyJob]::new(8,4)
        $digest=Get-SizingDigest $data
        switch($Fault){cancel {$target.CancelOnWrite=$job};digest {$digest='a'*64};write {$target.FailBodyWrite=$true};read {$source.FailReadAt=8MB};flush {$target.FailFlush=$true}}
        try{
            $job.Start($source,$target,$length,$digest);Wait-SizingJob $job;{$job.CheckResult()} | Should -Throw
            $prefix=New-Object byte[] (1MB);$target.Position=0;[void]$target.Read($prefix,0,$prefix.Length)
            (Get-SizingDigest $prefix) | Should -Be (Get-SizingDigest (New-Object byte[] (1MB)))
            @($target.Events | Where-Object {$_ -eq 'W:0:1048576'}).Count | Should -Be 1
            if($Fault -eq 'digest'){$actual=$target.ToArray();$actual[1MB] | Should -Be $data[1MB];$actual[-1] | Should -Be $data[-1]}
            $job.Stage | Should -Be $(if($Fault -eq 'cancel'){'Cancelled'}else{'Failed'})
        }finally{$job.Dispose();$source.Dispose();$target.Dispose()}
    }
    It 'cancels larger verification reads without reporting success' {
        $data=New-Object byte[] (9MB+512)
        $source=[EvacSizingStream]::new($data);$target=[EvacSizingStream]::new((New-Object byte[] $data.Length))
        $job=[Prime.VhdxRestore.CopyJob]::new(4,8);$target.CancelOnRead=$job
        try{$job.Start($source,$target,$data.Length,(Get-SizingDigest $data));Wait-SizingJob $job;{$job.CheckResult()} | Should -Throw '*cancelled*';$job.Stage | Should -Be Cancelled;$job.VerifiedSha256 | Should -BeNullOrEmpty}
        finally{$job.Dispose();$source.Dispose();$target.Dispose()}
    }
    It 'rejects corruption with mixed requests <W>/<V>' -ForEach @(@{W=4;V=8},@{W=8;V=4}) {
        $data=New-Object byte[] (9MB+512);[Random]::new(8).NextBytes($data)
        $source=[EvacSizingStream]::new($data);$target=[EvacSizingStream]::new((New-Object byte[] $data.Length));$target.CorruptReads=$true
        $job=[Prime.VhdxRestore.CopyJob]::new($W,$V)
        try{$job.Start($source,$target,$data.Length,(Get-SizingDigest $data));Wait-SizingJob $job;{$job.CheckResult()} | Should -Throw '*read-back mismatch*';$job.Stage | Should -Be Failed}
        finally{$job.Dispose();$source.Dispose();$target.Dispose()}
    }
}
