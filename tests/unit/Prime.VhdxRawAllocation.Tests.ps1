#Requires -Version 5.1
Describe 'Locked-volume raw NTFS allocation reader' {
    BeforeAll {
        if (-not ('Prime.Vhdx.RawNtfsAllocation' -as [type])) {
            Add-Type -Path @('VhdxNative.cs','VhdxNtfsAllocation.cs','VhdxSparseWriter.cs').ForEach({Join-Path $PSScriptRoot "../../src/Capture/$_"})
        }
        if (-not ('EvacAlignedTestStream' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.IO;
public sealed class EvacAlignedTestStream : MemoryStream {
    public EvacAlignedTestStream(byte[] bytes) : base(bytes, false) {}
    public override int Read(byte[] buffer, int offset, int count) {
        if(Position%512!=0 || count%512!=0) throw new IOException("Unaligned physical read.");
        return base.Read(buffer,offset,count);
    }
}
public sealed class EvacMetadataTestStream : Stream {
    private long position, length;
    private readonly System.Collections.Generic.Dictionary<long,byte[]> segments = new System.Collections.Generic.Dictionary<long,byte[]>();
    public EvacMetadataTestStream(long size) { length=size; }
    public void Add(long offset,byte[] data) { segments.Add(offset,data); }
    public override int Read(byte[] bytes,int offset,int count) {
        if(position%512!=0 || count%512!=0) throw new IOException("Unaligned physical read.");
        count=(int)Math.Min(count,length-position); Array.Clear(bytes,offset,count);
        foreach(var item in segments) {
            long start=Math.Max(position,item.Key), end=Math.Min(position+count,item.Key+item.Value.Length);
            if(start<end) Buffer.BlockCopy(item.Value,(int)(start-item.Key),bytes,offset+(int)(start-position),(int)(end-start));
        }
        position+=count;return count;
    }
    public override long Position { get {return position;} set {position=value;} }
    public override long Length {get {return length;} }
    public override bool CanRead {get {return true;} }
    public override bool CanSeek {get {return true;} }
    public override bool CanWrite {get {return false;} }
    public override void Flush() {}
    public override long Seek(long value,SeekOrigin origin) {position=origin==SeekOrigin.Begin?value:origin==SeekOrigin.Current?position+value:length+value;return position;}
    public override void SetLength(long value) {throw new NotSupportedException();}
    public override void Write(byte[] b,int o,int c) {throw new NotSupportedException();}
}
'@
        }
        function Set-RawField($Bytes,[int]$Offset,$Value) {
            $b=[BitConverter]::GetBytes($Value)
            [Buffer]::BlockCopy($b,0,$Bytes,$Offset,$b.Length)
        }
        function New-RawRecord([byte[]]$Runs,[long]$DataSize=16384,[long]$RunClusters=32,[switch]$VolumeInfo) {
            $b=New-Object byte[] 1024
            [Buffer]::BlockCopy([Text.Encoding]::ASCII.GetBytes('FILE'),0,$b,0,4)
            Set-RawField $b 4 ([uint16]48);Set-RawField $b 6 ([uint16]3)
            Set-RawField $b 20 ([uint16]56);Set-RawField $b 22 ([uint16]1)
            Set-RawField $b 28 ([int]1024)
            if($VolumeInfo) {
                Set-RawField $b 56 ([uint32]0x70);Set-RawField $b 60 ([int]40)
                Set-RawField $b 72 ([int]12);Set-RawField $b 76 ([uint16]24)
                $b[88]=3;$b[89]=1;$end=96
            } else {
                $length=[int]([Math]::Ceiling((64+$Runs.Length)/8.0)*8)
                Set-RawField $b 56 ([uint32]0x80);Set-RawField $b 60 ([int]$length)
                $b[64]=1
                Set-RawField $b 80 ([long]($RunClusters-1));Set-RawField $b 88 ([uint16]64)
                Set-RawField $b 96 ([long]($RunClusters*512))
                Set-RawField $b 104 ([long]$DataSize);Set-RawField $b 112 ([long]$DataSize)
                [Buffer]::BlockCopy($Runs,0,$b,120,$Runs.Length);$end=56+$length
            }
            Set-RawField $b $end ([uint32]::MaxValue);Set-RawField $b 24 ([int]($end+8))
            # Preserve the two sector tails in the USA, then stamp the USN.
            [Buffer]::BlockCopy($b,510,$b,50,2);[Buffer]::BlockCopy($b,1022,$b,52,2)
            Set-RawField $b 48 ([uint16]0xA55A)
            Set-RawField $b 510 ([uint16]0xA55A);Set-RawField $b 1022 ([uint16]0xA55A)
            return ,$b
        }
        function New-RawFixture([switch]$FragmentedMft,[switch]$BackwardBitmap) {
            $bytes=New-Object byte[] (33MB);$base=1MB
            [Buffer]::BlockCopy([Text.Encoding]::ASCII.GetBytes('NTFS    '),0,$bytes,($base+3),8)
            Set-RawField $bytes ($base+11) ([uint16]512);$bytes[$base+13]=1
            Set-RawField $bytes ($base+40) ([long]65535);Set-RawField $bytes ($base+48) ([long]64)
            $bytes[$base+64]=246;Set-RawField $bytes ($base+510) ([uint16]0xAA55)
            $mftRuns=if($FragmentedMft){[byte[]]@(0x11,4,64,0x11,28,16,0)}else{[byte[]]@(0x11,32,64,0)}
            $mft=New-RawRecord $mftRuns
            $info=New-RawRecord @() -VolumeInfo
            $delta=if($BackwardBitmap){240}else{16}
            $bitmapRecord=New-RawRecord ([byte[]]@(0x21,8,128,0,0x11,8,$delta,0)) 8192 16
            $mftOffset=$base+64*512
            $infoOffset=if($FragmentedMft){$base+80*512+1024}else{$mftOffset+3072}
            $recordOffset=if($FragmentedMft){$base+80*512+4096}else{$mftOffset+6144}
            [Buffer]::BlockCopy($mft,0,$bytes,$mftOffset,1024)
            [Buffer]::BlockCopy($info,0,$bytes,$infoOffset,1024)
            [Buffer]::BlockCopy($bitmapRecord,0,$bytes,$recordOffset,1024)
            $bitmap=New-Object byte[] 8192
            $bitmap[0]=3;$bitmap[4096]=0x80;$bitmap[8191]=0xC0 # cluster 65535 is padding
            $secondLcn=if($BackwardBitmap){112}else{144}
            [Buffer]::BlockCopy($bitmap,0,$bytes,($base+128*512),4096)
            [Buffer]::BlockCopy($bitmap,4096,$bytes,($base+$secondLcn*512),4096)
            [pscustomobject]@{Bytes=$bytes;Base=$base;MftOffset=$mftOffset;InfoOffset=$infoOffset;RecordOffset=$recordOffset}
        }
        function Read-RawFixture($Fixture,[uint32]$Sector=512) {
            $stream=[IO.MemoryStream]::new([byte[]]$Fixture.Bytes,$false)
            try {[Prime.Vhdx.RawNtfsAllocation]::ReadMap($stream,$Fixture.Base,32MB,$Sector)}
            finally {$stream.Dispose()}
        }
    }
    It 'reads a fragmented bitmap without filesystem IOCTLs and ignores padding bits' {
        $f=New-RawFixture
        $map=Read-RawFixture $f
        $map.Length | Should -Be (65535L*512)
        $map.Ranges.Count | Should -Be 3
        $map.Ranges[0].Offset | Should -Be 1MB
        $map.Ranges[0].Length | Should -Be 1024
        $map.Ranges[1].Offset | Should -Be (1MB+32775L*512)
        $map.Ranges[2].Offset | Should -Be (1MB+65534L*512)
        $map.Ranges[2].Length | Should -Be 512
    }
    It 'follows MFT data runs instead of assuming record six is contiguous' {
        (Read-RawFixture (New-RawFixture -FragmentedMft)).Ranges.Count | Should -Be 3
    }
    It 'aligns physical reads when the last bitmap page has a partial sector' {
        $f=New-RawFixture;Set-RawField $f.Bytes ($f.Base+40) ([long]50000)
        $stream=[EvacAlignedTestStream]::new([byte[]]$f.Bytes)
        try {
            $map=[Prime.Vhdx.RawNtfsAllocation]::ReadMap($stream,$f.Base,32MB,512)
            $map.Length | Should -Be (50000L*512)
            $map.Ranges.Count | Should -Be 2
        } finally {$stream.Dispose()}
    }
    It 'streams several bitmap pages without losing runs at the page boundary' {
        $f=New-RawFixture
        Set-RawField $f.Bytes ($f.Base+40) ([long]2097151)
        $bitmap=New-Object byte[] 262144
        $bitmap[0]=3;$bitmap[131071]=128;$bitmap[131072]=1;$bitmap[262143]=0xC0
        $record=New-RawRecord ([byte[]]@(0x22,0,2,128,0,0)) 262144 512
        $stream=[EvacMetadataTestStream]::new((1GB+1MB))
        $stream.Add($f.Base,[byte[]]$f.Bytes[$f.Base..($f.Base+511)])
        $stream.Add($f.MftOffset,[byte[]]$f.Bytes[$f.MftOffset..($f.MftOffset+1023)])
        $stream.Add($f.InfoOffset,[byte[]]$f.Bytes[$f.InfoOffset..($f.InfoOffset+1023)])
        $stream.Add($f.RecordOffset,$record)
        $stream.Add(($f.Base+128*512),$bitmap)
        try {
            $map=[Prime.Vhdx.RawNtfsAllocation]::ReadMap($stream,$f.Base,1GB,512)
            $map.Ranges.Count | Should -Be 3
            $map.Ranges[1].Offset | Should -Be (1MB+1048575L*512)
            $map.Ranges[1].Length | Should -Be 1024
            $map.Ranges[2].Offset | Should -Be (1MB+2097150L*512)
        } finally {$stream.Dispose()}
    }
    It 'decodes negative relative LCNs in fragmented bitmap runs' {
        (Read-RawFixture (New-RawFixture -BackwardBitmap)).Ranges.Count | Should -Be 3
    }
    It 'rejects a torn MFT sector before using allocation data' {
        $f=New-RawFixture;$f.Bytes[$f.RecordOffset+510]=0
        {Read-RawFixture $f} | Should -Throw '*update-sequence mismatch*'
    }
    It 'rejects sparse metadata mappings' {
        $f=New-RawFixture;$f.Bytes[$f.RecordOffset+120]=1
        {Read-RawFixture $f} | Should -Throw '*sparse mapping pair*'
    }
    It 'rejects metadata runs outside the NTFS volume' {
        $f=New-RawFixture
        # First bitmap LCN becomes 65535, at the end of the cluster area.
        $f.Bytes[$f.RecordOffset+122]=255;$f.Bytes[$f.RecordOffset+123]=255
        {Read-RawFixture $f} | Should -Throw '*cluster bounds*'
    }
    It 'rejects a truncated or uninitialized allocation bitmap' {
        $f=New-RawFixture;Set-RawField $f.Bytes ($f.RecordOffset+112) ([long]512)
        {Read-RawFixture $f} | Should -Throw '*uninitialized*'
    }
    It 'refuses compressed or encrypted bitmap metadata' {
        $f=New-RawFixture;Set-RawField $f.Bytes ($f.RecordOffset+68) ([uint16]0x4000)
        {Read-RawFixture $f} | Should -Throw '*encrypted*'
    }
    It 'rejects an unsupported NTFS version' {
        $f=New-RawFixture;$f.Bytes[$f.InfoOffset+88]=4
        {Read-RawFixture $f} | Should -Throw '*NTFS 3.0/3.1*'
    }
    It 'rejects a bad boot signature and geometry outside the partition' {
        $f=New-RawFixture;$f.Bytes[$f.Base+510]=0
        {Read-RawFixture $f} | Should -Throw '*boot sector*'
        $f=New-RawFixture;Set-RawField $f.Bytes ($f.Base+40) ([long]999999)
        {Read-RawFixture $f} | Should -Throw '*geometry*'
    }
    It 'rejects bitmap attribute-list extensions rather than skipping their data' {
        $f=New-RawFixture;$at=$f.RecordOffset+128
        Set-RawField $f.Bytes $at ([uint32]0x20);Set-RawField $f.Bytes ($at+4) ([int]24)
        Set-RawField $f.Bytes ($at+24) ([uint32]::MaxValue)
        Set-RawField $f.Bytes ($f.RecordOffset+24) ([int]160)
        {Read-RawFixture $f} | Should -Throw '*attribute-list extensions*'
    }
    It 'rejects a forged MFT data origin and malformed attribute lengths' {
        $f=New-RawFixture;$f.Bytes[$f.MftOffset+122]=65
        {Read-RawFixture $f} | Should -Throw '*MFT DATA origin*'
        $f=New-RawFixture;Set-RawField $f.Bytes ($f.RecordOffset+60) ([int]0)
        {Read-RawFixture $f} | Should -Throw '*attribute length*'
    }
    It 'refuses unqualified 4Kn parsing rather than inferring the fixup stride' {
        {Read-RawFixture (New-RawFixture) 4096} | Should -Throw '*512-byte logical sectors*'
    }
}
