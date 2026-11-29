// Copyright contributors. SPDX-License-Identifier: GPL-3.0-or-later
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace Prime.Vhdx {
    public sealed class AllocatedRange {
        public long Offset { get; private set; }
        public long Length { get; private set; }

        internal AllocatedRange(long offset, long length) {
            Offset = offset;
            Length = length;
        }
    }

    public sealed class NtfsAllocationMap {
        private readonly AllocatedRange[] ranges;
        public long Offset { get; private set; }
        public long Length { get; private set; }
        public AllocatedRange[] Ranges { get { return (AllocatedRange[])ranges.Clone(); } }

        internal NtfsAllocationMap(long offset, long length, AllocatedRange[] ranges) {
            Offset = offset;
            Length = length;
            this.ranges = ranges;
        }
    }

    // Converts the native bitmap into disk-relative allocated ranges. The
    // caller must preserve the disk layout and volume boot areas separately.
    public sealed class NtfsBitmapReader {
        private const int HeaderBytes = 16;
        private const int MaximumRanges = 1000000;
        private readonly long firstClusterOffset, totalClusters;
        private readonly int clusterBytes;
        private readonly List<AllocatedRange> ranges = new List<AllocatedRange>();
        private long nextCluster;
        private long runStart = -1;

        public NtfsBitmapReader(long firstClusterOffset, long totalClusters, int clusterBytes) {
            if (firstClusterOffset < 0 || totalClusters <= 0 || clusterBytes < 512 ||
                (clusterBytes & (clusterBytes - 1)) != 0 ||
                totalClusters > (long.MaxValue - firstClusterOffset) / clusterBytes)
                throw new ArgumentException("Invalid NTFS cluster geometry.");
            this.firstClusterOffset = firstClusterOffset;
            this.totalClusters = totalClusters;
            this.clusterBytes = clusterBytes;
        }

        public long NextCluster { get { return nextCluster; } }

        public void AddPage(byte[] page, int bytesReturned, bool moreData) {
            if (page == null || bytesReturned <= HeaderBytes || bytesReturned > page.Length ||
                nextCluster == totalClusters)
                throw new InvalidDataException("Invalid NTFS allocation bitmap page.");

            long start = BitConverter.ToInt64(page, 0);
            long bitmapClusters = BitConverter.ToInt64(page, 8);
            if (start < 0 || start > nextCluster || bitmapClusters != totalClusters - start)
                throw new InvalidDataException("NTFS allocation bitmap geometry changed or contains a gap.");

            long count = Math.Min(bitmapClusters, (long)(bytesReturned - HeaderBytes) * 8);
            long end = start + count;
            if (end <= nextCluster || moreData != (end < totalClusters))
                throw new InvalidDataException("NTFS allocation bitmap is incomplete or did not advance.");

            for (long cluster = nextCluster; cluster < end; cluster++) {
                long bit = cluster - start;
                bool allocated = (page[HeaderBytes + (int)(bit / 8)] & (1 << (int)(bit % 8))) != 0;
                if (allocated && runStart < 0) runStart = cluster;
                if (!allocated && runStart >= 0) CloseRun(cluster);
            }
            nextCluster = end;
            if (nextCluster == totalClusters && runStart >= 0) CloseRun(nextCluster);
        }

        private void CloseRun(long end) {
            if (ranges.Count == MaximumRanges)
                throw new InvalidDataException("NTFS allocation map exceeds the supported fragmentation limit.");
            ranges.Add(new AllocatedRange(firstClusterOffset + runStart * clusterBytes,
                                          (end - runStart) * clusterBytes));
            runStart = -1;
        }

        public AllocatedRange[] GetRanges() {
            if (nextCluster != totalClusters)
                throw new InvalidOperationException("NTFS allocation map is incomplete.");
            return ranges.ToArray();
        }

        public NtfsAllocationMap GetMap() {
            return new NtfsAllocationMap(firstClusterOffset, totalClusters * clusterBytes, GetRanges());
        }
    }

    public static class NtfsAllocation {
        private const uint VolumeDiskExtents = 0x00560000;
        private const uint NtfsVolumeData = 0x00090064;
        private const uint VolumeBitmap = 0x0009006F;
        private const int ErrorMoreData = 234;

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool DeviceIoControl(SafeFileHandle device, uint code,
            byte[] input, int inputBytes, [Out] byte[] output, int outputBytes,
            out int bytesReturned, IntPtr overlapped);

        // This is a point-in-time, read-only query. Capture must read the map
        // again with writes blocked and validate the source identity afresh.
        public static AllocatedRange[] Read(string volumeGuidPath, uint diskNumber,
                                           long partitionOffset, long partitionLength, uint logicalSector) {
            return ReadMap(volumeGuidPath, diskNumber, partitionOffset, partitionLength, logicalSector).Ranges;
        }

        public static NtfsAllocationMap ReadMap(string volumeGuidPath, uint diskNumber,
                                               long partitionOffset, long partitionLength, uint logicalSector) {
            const string prefix = @"\\?\Volume";
            Guid id;
            string path = (volumeGuidPath ?? "").TrimEnd('\\');
            if (!path.StartsWith(prefix, StringComparison.OrdinalIgnoreCase) ||
                !Guid.TryParseExact(path.Substring(prefix.Length), "B", out id))
                throw new ArgumentException("An exact volume GUID path is required.");
            if ((logicalSector != 512 && logicalSector != 4096) || partitionOffset < 0 ||
                partitionLength <= 0 || partitionOffset % logicalSector != 0 ||
                partitionLength % logicalSector != 0 || partitionLength > long.MaxValue - partitionOffset)
                throw new ArgumentException("Invalid partition geometry.");

            using (var privilege = new VolumePrivilege())
            using (SafeFileHandle volume = Native.CreateFile(path, 0x80000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero)) {
                if (volume.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error());
                return ReadHeldMap(volume, diskNumber, partitionOffset, partitionLength, logicalSector);

            }
        }

        internal static NtfsAllocationMap ReadHeldMap(SafeFileHandle volume, uint diskNumber,
                                                      long partitionOffset, long partitionLength, uint logicalSector) {
                byte[] extents = Query(volume, VolumeDiskExtents, 32);
                if (BitConverter.ToUInt32(extents, 0) != 1 ||
                    BitConverter.ToUInt32(extents, 8) != diskNumber ||
                    BitConverter.ToInt64(extents, 16) != partitionOffset ||
                    BitConverter.ToInt64(extents, 24) != partitionLength)
                    throw new InvalidDataException("Volume is not bound to the selected single disk extent.");

                byte[] ntfs = Query(volume, NtfsVolumeData, 512, 96);
                long clusters = BitConverter.ToInt64(ntfs, 16);
                uint sectorBytes = BitConverter.ToUInt32(ntfs, 40);
                int clusterBytes = BitConverter.ToInt32(ntfs, 44);
                if (sectorBytes != logicalSector || clusterBytes < sectorBytes ||
                    clusterBytes % sectorBytes != 0 || clusters <= 0 ||
                    clusters > partitionLength / clusterBytes)
                    throw new InvalidDataException("NTFS cluster geometry exceeds the selected partition.");

                // NTFS addresses clusters from the volume start. Confirm the
                // raw NTFS boot sector and MFT location against the mounted
                // filesystem before applying its bitmap to the disk extent.
                long mftCluster = BitConverter.ToInt64(ntfs, 64);
                ValidateNtfsOrigin(diskNumber, partitionOffset, logicalSector, clusterBytes, clusters, mftCluster);
                var reader = new NtfsBitmapReader(partitionOffset, clusters, clusterBytes);
                byte[] page = new byte[16 + 128 * 1024];
                while (reader.NextCluster < clusters) {
                    byte[] input = BitConverter.GetBytes(reader.NextCluster);
                    int bytes;
                    bool ok = DeviceIoControl(volume, VolumeBitmap, input, input.Length,
                                              page, page.Length, out bytes, IntPtr.Zero);
                    if (!ok) {
                        int error = Marshal.GetLastWin32Error();
                        if (error != ErrorMoreData) throw new Win32Exception(error, "FSCTL_GET_VOLUME_BITMAP failed.");
                    }
                    reader.AddPage(page, bytes, !ok);
                }
                return reader.GetMap();
        }

        private static void ValidateNtfsOrigin(uint diskNumber, long offset, uint sector,
                                               int clusterBytes, long clusters, long mftCluster) {
            if (mftCluster < 0 || mftCluster >= clusters)
                throw new InvalidDataException("NTFS MFT lies outside the cluster area.");
            using (FileStream disk = Native.ReadDisk(@"\\.\PhysicalDrive" + diskNumber)) {
                var header = new byte[sector];
                disk.Seek(offset, SeekOrigin.Begin);
                if (disk.Read(header, 0, header.Length) != header.Length ||
                    !Probe.IsPlainNtfsHeader(header, sector) ||
                    (long)header[13] * sector != clusterBytes ||
                    BitConverter.ToInt64(header, 48) != mftCluster)
                    throw new InvalidDataException("Raw NTFS boot geometry differs from the mounted volume.");

                disk.Seek(offset + mftCluster * clusterBytes, SeekOrigin.Begin);
                if (disk.Read(header, 0, header.Length) != header.Length ||
                    header[0] != 'F' || header[1] != 'I' || header[2] != 'L' || header[3] != 'E')
                    throw new InvalidDataException("Raw NTFS MFT signature is missing at the expected offset.");
            }
        }

        internal static byte[] Query(SafeFileHandle volume, uint control, int capacity, int minimum = 0) {
            byte[] buffer = new byte[capacity];
            int bytes;
            if (!DeviceIoControl(volume, control, null, 0, buffer, buffer.Length, out bytes, IntPtr.Zero)) {
                int error=Marshal.GetLastWin32Error();
                throw new Win32Exception(error, "Windows volume control 0x" + control.ToString("X8") +
                    " failed (Win32 " + error + ": " + new Win32Exception(error).Message + ").");
            }
            if (bytes < (minimum == 0 ? capacity : minimum) || bytes > capacity)
                throw new InvalidDataException("Unexpected Windows volume control response length.");
            return buffer;
        }
    }

    // Locks are held across allocation discovery until the source is offline.
    // Closing the handle releases the lock without forcing a dismount.
    public sealed class SourceVolumeLock : IDisposable {
        private SafeFileHandle handle;
        private uint diskNumber, sector;
        private long offset, length;
        public void Acquire(string volumePath, uint disk, long partitionOffset, long partitionLength, uint logicalSector) {
            const string prefix = @"\\?\Volume";
            string path = (volumePath ?? "").TrimEnd('\\');
            Guid id;
            if (!path.StartsWith(prefix, StringComparison.OrdinalIgnoreCase) ||
                !Guid.TryParseExact(path.Substring(prefix.Length), "B", out id) || handle != null ||
                (logicalSector != 512 && logicalSector != 4096) || partitionOffset < 0 || partitionLength <= 0 ||
                partitionOffset % logicalSector != 0 || partitionLength % logicalSector != 0)
                throw new ArgumentException("A fresh bound source volume and valid geometry are required.");
            try {
                using (var privilege = new VolumePrivilege()) {
                    handle = Native.CreateFile(path, 0xC0000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero);
                    if (handle.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error());
                    byte[] extents = NtfsAllocation.Query(handle, 0x00560000, 32);
                    if (BitConverter.ToUInt32(extents, 0) != 1 || BitConverter.ToUInt32(extents, 8) != disk ||
                        BitConverter.ToInt64(extents, 16) != partitionOffset || BitConverter.ToInt64(extents, 24) != partitionLength)
                        throw new InvalidDataException("Source volume extent changed before lock.");
                    uint bytes;
                    if (!LockVolume(handle, 0x00090018, IntPtr.Zero, 0, IntPtr.Zero, 0, out bytes, IntPtr.Zero))
                        throw new Win32Exception(Marshal.GetLastWin32Error(), "Source volume lock failed before offline capture.");
                }
                diskNumber=disk; offset=partitionOffset; length=partitionLength; sector=logicalSector;
            } catch { Dispose(); throw; }
        }
        [DllImport("kernel32.dll", EntryPoint="DeviceIoControl", SetLastError=true)]
        private static extern bool LockVolume(SafeFileHandle device, uint code, IntPtr input, uint inputBytes,
            IntPtr output, uint outputBytes, out uint returned, IntPtr overlapped);
        public NtfsAllocationMap ReadMap() {
            if (handle == null || handle.IsInvalid || handle.IsClosed) throw new InvalidOperationException("Source volume is not locked.");
            using (var privilege = new VolumePrivilege())
            using (FileStream disk=Native.ReadDisk(@"\\.\PhysicalDrive"+diskNumber))
                return RawNtfsAllocation.ReadMap(disk, offset, length, sector);
        }
        public void Dispose() { if (handle != null) { handle.Dispose(); handle=null; } }
    }

    // NTFS filesystem IOCTLs can fail once FSCTL_LOCK_VOLUME has dismounted
    // the volume. Read only boot/MFT/$Bitmap metadata through the disk instead.
    // The caller holds the bound volume lock; the result must also match the
    // independently obtained, reviewed online allocation-map fingerprint.
    public static class RawNtfsAllocation {
        private sealed class Run { public long FileOffset, DiskOffset, Length; }
        private sealed class Data { public long Size, Initialized; public List<Run> Runs; }
        private static InvalidDataException Invalid(string message) {
            return new InvalidDataException("Raw NTFS allocation: "+message);
        }
        private static byte[] Read(Stream disk, long offset, int count, long end) {
            if (offset<0 || count<0 || offset>end || count>end-offset) throw Invalid("metadata read exceeds volume bounds.");
            // Raw disk I/O requires sector-aligned offsets and lengths even
            // when the final bitmap byte count is not a multiple of a sector.
            long aligned=offset-offset%512;
            int prefix=(int)(offset-aligned);
            int length=checked((prefix+count+511)/512*512);
            if(aligned>end || length>end-aligned) throw Invalid("aligned metadata read exceeds volume bounds.");
            disk.Position=aligned;
            byte[] sectorBytes=new byte[length];
            SparseWriter.ReadExact(disk,sectorBytes,0,length);
            if(prefix==0 && length==count) return sectorBytes;
            byte[] bytes=new byte[count];
            Buffer.BlockCopy(sectorBytes,prefix,bytes,0,count);
            return bytes;
        }
        private static byte[] FixRecord(byte[] record) {
            if (record.Length<512 || record[0]!='F' || record[1]!='I' || record[2]!='L' || record[3]!='E')
                throw Invalid("MFT FILE signature is missing.");
            int usa=BitConverter.ToUInt16(record,4), count=BitConverter.ToUInt16(record,6);
            if (count!=record.Length/512+1 || usa<42 || usa%2!=0 || usa+2*count>510)
                throw Invalid("invalid MFT update-sequence bounds.");
            for (int i=1;i<count;i++) {
                int tail=i*512-2;
                if (record[tail]!=record[usa] || record[tail+1]!=record[usa+1])
                    throw Invalid("MFT update-sequence mismatch (torn record).");
                record[tail]=record[usa+i*2]; record[tail+1]=record[usa+i*2+1];
            }
            if ((BitConverter.ToUInt16(record,22)&3)!=1 || BitConverter.ToUInt64(record,32)!=0)
                throw Invalid("MFT record is unused or is an extension record.");
            return record;
        }
        private static List<int> Attributes(byte[] record) {
            int used=BitConverter.ToInt32(record,24), offset=BitConverter.ToUInt16(record,20);
            int usaEnd=BitConverter.ToUInt16(record,4)+2*BitConverter.ToUInt16(record,6);
            if (used<offset+4 || used>record.Length || offset<Math.Max(42,usaEnd) || offset%8!=0)
                throw Invalid("MFT attribute bounds are invalid.");
            var result=new List<int>();
            while (offset<=used-4) {
                if (BitConverter.ToUInt32(record,offset)==uint.MaxValue) return result;
                if (offset>used-16) throw Invalid("truncated attribute header.");
                int length=BitConverter.ToInt32(record,offset+4);
                if (length<24 || length%8!=0 || length>used-offset) throw Invalid("invalid attribute length.");
                result.Add(offset); offset+=length;
            }
            throw Invalid("MFT attribute terminator is missing.");
        }
        private static long Unsigned(byte[] bytes,int offset,int length) {
            if (length<1 || length>8 || offset<0 || offset>bytes.Length-length) throw Invalid("invalid mapping-pairs integer.");
            ulong value=0;
            for(int i=0;i<length;i++) value|=(ulong)bytes[offset+i]<<(i*8);
            if(value>long.MaxValue) throw Invalid("mapping-pairs integer overflow.");
            return (long)value;
        }
        private static long Signed(byte[] bytes,int offset,int length) {
            if(length<1 || length>8 || offset<0 || offset>bytes.Length-length) throw Invalid("invalid signed mapping pair.");
            ulong value=0;
            for(int i=0;i<length;i++) value|=(ulong)bytes[offset+i]<<(i*8);
            if(length<8 && (bytes[offset+length-1]&128)!=0) value|=ulong.MaxValue<<(length*8);
            return unchecked((long)value);
        }
        private static Data ReadData(byte[] record,long volume,long clusters,int clusterBytes,bool complete) {
            Data data=null;
            foreach(int a in Attributes(record)) {
                uint type=BitConverter.ToUInt32(record,a);
                if(type==0x20 && complete) throw Invalid("$Bitmap attribute-list extensions are unsupported.");
                if(type!=0x80 || record[a+9]!=0) continue;
                int length=BitConverter.ToInt32(record,a+4);
                if(data!=null || record[a+8]!=1 || length<64 || BitConverter.ToUInt16(record,a+12)!=0 ||
                    BitConverter.ToInt64(record,a+16)!=0 || BitConverter.ToUInt16(record,a+34)!=0)
                    throw Invalid("unsupported resident, extended, compressed, encrypted or sparse metadata DATA.");
                long high=BitConverter.ToInt64(record,a+24), allocated=BitConverter.ToInt64(record,a+40);
                long size=BitConverter.ToInt64(record,a+48), initialized=BitConverter.ToInt64(record,a+56);
                int pos=a+BitConverter.ToUInt16(record,a+32), end=a+length;
                if(pos<a+64 || pos>=end || high<0 || size<=0 || size>clusters*clusterBytes ||
                    initialized<0 || initialized>size || allocated<size || allocated>clusters*clusterBytes)
                    throw Invalid("invalid nonresident DATA geometry.");
                long vcn=0,lcn=0;
                var runs=new List<Run>();
                while(pos<end && record[pos]!=0) {
                    byte h=record[pos++]; int n=h&15,d=h>>4;
                    if(n<1 || n>8 || d<1 || d>8 || pos>end-n-d) throw Invalid("invalid or sparse mapping pair.");
                    long count=Unsigned(record,pos,n); pos+=n;
                    long delta=Signed(record,pos,d); pos+=d;
                    try { lcn=checked(lcn+delta); } catch(OverflowException) { throw Invalid("LCN overflow."); }
                    if(count<=0 || lcn<0 || lcn>=clusters || count>clusters-lcn || count>clusters-vcn)
                        throw Invalid("metadata data run exceeds NTFS cluster bounds.");
                    runs.Add(new Run {FileOffset=vcn*clusterBytes,DiskOffset=volume+lcn*clusterBytes,Length=count*clusterBytes});
                    vcn+=count;
                }
                if(pos>=end || vcn==0 || vcn-1!=high || (complete && vcn*clusterBytes<size))
                    throw Invalid("incomplete metadata data runs.");
                data=new Data {Size=size,Initialized=initialized,Runs=runs};
            }
            if(data==null) throw Invalid("unnamed metadata DATA attribute is missing.");
            return data;
        }
        private static byte[] ReadDataBytes(Stream disk,Data data,long offset,int count,long end) {
            if(offset<0 || count<0 || offset>data.Size || count>data.Size-offset ||
                offset>data.Initialized || count>data.Initialized-offset) throw Invalid("metadata DATA is truncated or uninitialized.");
            var result=new byte[count]; int copied=0;
            foreach(Run run in data.Runs) {
                if(offset>=run.FileOffset+run.Length) continue;
                if(offset<run.FileOffset) throw Invalid("unmapped metadata DATA gap.");
                int chunk=(int)Math.Min(count-copied,run.FileOffset+run.Length-offset);
                byte[] bytes=Read(disk,run.DiskOffset+offset-run.FileOffset,chunk,end);
                Buffer.BlockCopy(bytes,0,result,copied,chunk); copied+=chunk; offset+=chunk;
                if(copied==count) return result;
            }
            throw Invalid("metadata DATA needs an unsupported MFT extension.");
        }
        public static NtfsAllocationMap ReadMap(Stream disk,long volume,long partitionLength,uint sector) {
            if(disk==null || !disk.CanRead || !disk.CanSeek || sector!=512 || volume<0 || partitionLength<3*1024*1024 ||
                partitionLength>(64L<<40) || volume>long.MaxValue-partitionLength || volume%sector!=0 || partitionLength%sector!=0)
                throw Invalid("offline metadata reader requires a bounded volume with 512-byte logical sectors.");
            long end=volume+partitionLength;
            byte[] boot=Read(disk,volume,512,end);
            if(!Probe.IsPlainNtfsHeader(boot,sector) || boot[13]==0 || (boot[13]&(boot[13]-1))!=0)
                throw Invalid("invalid NTFS boot sector.");
            long sectors=BitConverter.ToInt64(boot,40),mftCluster=BitConverter.ToInt64(boot,48);
            int clusterBytes=boot[13]*512;
            long clusters=sectors/boot[13];
            int recordEncoding=unchecked((sbyte)boot[64]);
            int recordBytes=recordEncoding<0 && recordEncoding>=-16 ? 1<<(-recordEncoding) :
                (recordEncoding>0 ? recordEncoding*clusterBytes : 0);
            if(sectors<=0 || sectors>partitionLength/512 || clusters<1 || mftCluster<0 || mftCluster>=clusters ||
                recordBytes<512 || recordBytes>65536 || recordBytes%512!=0)
                throw Invalid("invalid NTFS volume/MFT geometry.");
            byte[] first=FixRecord(Read(disk,volume+mftCluster*clusterBytes,recordBytes,end));
            Data mft=ReadData(first,volume,clusters,clusterBytes,false);
            if(mft.Runs[0].DiskOffset!=volume+mftCluster*clusterBytes) throw Invalid("MFT DATA origin differs from the boot sector.");
            byte[] version=FixRecord(ReadDataBytes(disk,mft,3L*recordBytes,recordBytes,end));
            bool supported=false;
            foreach(int a in Attributes(version)) {
                if(BitConverter.ToUInt32(version,a)!=0x70) continue;
                int length=BitConverter.ToInt32(version,a+4), value=BitConverter.ToUInt16(version,a+20);
                if(version[a+8]!=0 || BitConverter.ToInt32(version,a+16)<12 || value<24 || value>length-12)
                    throw Invalid("invalid NTFS volume-version attribute.");
                supported=version[a+value+8]==3 && version[a+value+9]<=1;
            }
            if(!supported) throw Invalid("only NTFS 3.0/3.1 metadata is supported.");
            byte[] bitmapRecord=FixRecord(ReadDataBytes(disk,mft,6L*recordBytes,recordBytes,end));
            Data bitmap=ReadData(bitmapRecord,volume,clusters,clusterBytes,true);
            long required=(clusters+7)/8;
            if(bitmap.Size<required || bitmap.Initialized<required) throw Invalid("allocation bitmap is truncated or uninitialized.");
            var reader=new NtfsBitmapReader(volume,clusters,clusterBytes);
            for(long position=0;position<required;) {
                int count=(int)Math.Min(128*1024,required-position);
                byte[] page=new byte[16+count];
                Buffer.BlockCopy(BitConverter.GetBytes(position*8),0,page,0,8);
                Buffer.BlockCopy(BitConverter.GetBytes(clusters-position*8),0,page,8,8);
                Buffer.BlockCopy(ReadDataBytes(disk,bitmap,position,count,end),0,page,16,count);
                position+=count;
                reader.AddPage(page,page.Length,position<required);
            }
            return reader.GetMap();
        }
    }

}
