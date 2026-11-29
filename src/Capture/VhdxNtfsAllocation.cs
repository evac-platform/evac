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
            if (!DeviceIoControl(volume, control, null, 0, buffer, buffer.Length, out bytes, IntPtr.Zero))
                throw new Win32Exception(Marshal.GetLastWin32Error(),
                    "Windows volume control 0x" + control.ToString("X8") + " failed.");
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
                return NtfsAllocation.ReadHeldMap(handle, diskNumber, offset, length, sector);
        }
        public void Dispose() { if (handle != null) { handle.Dispose(); handle=null; } }
    }

}
