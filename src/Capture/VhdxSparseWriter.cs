// Copyright contributors. SPDX-License-Identifier: GPL-3.0-or-later
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Threading;
using Microsoft.Win32.SafeHandles;

namespace Recovery.Vhdx {
    // Populate a new Windows-created dynamic VHDX while it is closed and
    // unpublished. No writable virtual disk attachment is needed.
    public static class SparseWriter {
        public const int BlockBytes = 2 * 1024 * 1024;
        private const int MiB = 1024 * 1024;
        private static readonly Guid BatRegion = new Guid("2DC27766-F623-4200-9D64-115E9BFD4A08");
        private static readonly Guid MetadataRegion = new Guid("8B7CA206-4790-4B9A-B8FE-575F050F886E");
        private static readonly Guid FileParameters = new Guid("CAA16737-FA36-4D43-B3B6-33F0AA44E76B");

        public static AllocatedRange[] PreserveDisk(long capacity, uint sector, NtfsAllocationMap[] maps) {
            if ((sector != 512 && sector != 4096) || capacity < 3 * MiB ||
                capacity > (64L << 40) || capacity % sector != 0 || maps == null || maps.Length == 0)
                throw new ArgumentException("Valid disk geometry and at least one NTFS map are required.");
            var preserved = new List<AllocatedRange>();
            long position = 0;
            foreach (NtfsAllocationMap map in maps) {
                if (map == null || map.Offset < position || map.Offset > capacity ||
                    map.Length <= 0 || map.Length > capacity - map.Offset ||
                    map.Offset % sector != 0 || map.Length % sector != 0)
                    throw new ArgumentException("NTFS maps overlap, exceed the disk or are not sector aligned.");
                long end = map.Offset + map.Length;
                // Retain all sectors outside validated NTFS areas and keep
                // both ends of each area for boot and boundary metadata.
                long interiorStart = map.Offset + Math.Min((long)MiB, map.Length);
                long interiorEnd = Math.Max(interiorStart, end - MiB);
                AddRange(preserved, position, interiorStart);
                foreach (AllocatedRange range in map.Ranges) {
                    long start = Math.Max(interiorStart, range.Offset);
                    long stop = Math.Min(interiorEnd, range.Offset + range.Length);
                    if (start < stop) AddRange(preserved, start, stop);
                }
                AddRange(preserved, interiorEnd, end);
                position = end;
            }
            AddRange(preserved, position, capacity);
            return preserved.ToArray();
        }

        private static void AddRange(List<AllocatedRange> ranges, long start, long end) {
            if (start == end) return;
            if (ranges.Count > 0) {
                int index = ranges.Count - 1;
                AllocatedRange last = ranges[index];
                long lastEnd = last.Offset + last.Length;
                if (start <= lastEnd) {
                    if (end > lastEnd) ranges[index] = new AllocatedRange(last.Offset, end - last.Offset);
                    return;
                }
            }
            ranges.Add(new AllocatedRange(start, end - start));
        }

        public static long PayloadBytes(long capacity, uint sector, AllocatedRange[] ranges) {
            Validate(capacity, sector, ranges);
            long lastBlock = -1, blocks = 0;
            foreach (AllocatedRange range in ranges) {
                long first = range.Offset / BlockBytes;
                long last = (range.Offset + range.Length - 1) / BlockBytes;
                blocks += last - Math.Max(first, lastBlock + 1) + 1;
                lastBlock = last;
            }
            return checked(blocks * BlockBytes);
        }

        public static string MapSha256(AllocatedRange[] ranges) {
            using (SHA256 hash = SHA256.Create()) {
                var pair = new byte[16];
                foreach (AllocatedRange range in ranges) {
                    Buffer.BlockCopy(BitConverter.GetBytes(range.Offset), 0, pair, 0, 8);
                    Buffer.BlockCopy(BitConverter.GetBytes(range.Length), 0, pair, 8, 8);
                    hash.TransformBlock(pair, 0, pair.Length, pair, 0);
                }
                hash.TransformFinalBlock(new byte[0], 0, 0);
                return Native.Hex(hash.Hash);
            }
        }

        private static void Validate(long capacity, uint sector, AllocatedRange[] ranges) {
            if ((sector != 512 && sector != 4096) || capacity < 3 * MiB ||
                capacity > (64L << 40) || capacity % sector != 0 || ranges == null || ranges.Length == 0)
                throw new ArgumentException("Invalid sparse VHDX geometry or empty preservation map.");
            long end = 0;
            foreach (AllocatedRange range in ranges) {
                if (range == null || range.Offset < end || range.Length <= 0 ||
                    range.Offset % sector != 0 || range.Length % sector != 0 ||
                    range.Offset > capacity || range.Length > capacity - range.Offset)
                    throw new ArgumentException("Preservation ranges overlap, exceed the disk or are not sector aligned.");
                end = range.Offset + range.Length;
            }
        }

        private static void CreateEmpty(string path, long capacity, uint logical, uint physical) {
            var parameters = new Native.CreateParameters {
                Version = 2, UniqueId = Guid.NewGuid(), MaximumSize = (ulong)capacity,
                BlockSize = BlockBytes, LogicalSector = logical, PhysicalSector = physical
            };
            IntPtr buffer = Marshal.AllocHGlobal(128);
            try {
                Marshal.StructureToPtr(parameters, buffer, false);
                Native.StorageType type = Native.VhdxType;
                SafeFileHandle handle;
                uint result = Native.CreateVirtualDisk(ref type, path, 0, IntPtr.Zero, 0, 0,
                                                       buffer, IntPtr.Zero, out handle);
                using (handle) Native.Check(result);
            } finally { Marshal.FreeHGlobal(buffer); }
        }

        public static void Create(string path, Stream source, long capacity, uint logical, uint physical,
                                  AllocatedRange[] ranges) {
            Write(path, source, capacity, logical, physical, ranges, null);
        }

        internal static void Write(string path, Stream source, long capacity, uint logical, uint physical,
                                   AllocatedRange[] ranges, Action checkpoint, Action<long> progress = null) {
            Validate(capacity, logical, ranges);
            if (source == null || !source.CanRead || !source.CanSeek || (physical != 512 && physical != 4096))
                throw new ArgumentException("A seekable source and valid physical sector size are required.");
            CreateEmpty(path, capacity, logical, physical);
            using (var image = new FileStream(path, FileMode.Open, FileAccess.ReadWrite, FileShare.None)) {
                long bat = FindEmptyBat(image, capacity, logical);
                RefreshWriteIdentifiers(image);
                long fileOffsetBase = image.Length;
                long ratio = (1L << 23) * logical / BlockBytes;
                var payload = new byte[BlockBytes];
                int rangeIndex = 0;
                long position = ranges[0].Offset;
                while (rangeIndex < ranges.Length) {
                    if (checkpoint != null) checkpoint();
                    long block = position / BlockBytes;
                    long start = block * BlockBytes;
                    long end = start + BlockBytes;
                    Array.Clear(payload, 0, payload.Length);
                    while (rangeIndex < ranges.Length && position < end) {
                        AllocatedRange range = ranges[rangeIndex];
                        long rangeEnd = range.Offset + range.Length;
                        int count = (int)(Math.Min(end, rangeEnd) - position);
                        source.Position = position;
                        try { ReadExact(source, payload, (int)(position - start), count); }
                        catch (IOException ex) {
                            throw new IOException("Source read failed at disk byte " + position + " (" + count + " bytes).", ex);
                        }
                        position += count;
                        if (position == rangeEnd && ++rangeIndex < ranges.Length)
                            position = ranges[rangeIndex].Offset;
                    }
                    long fileOffset = image.Length;
                    image.Position = fileOffset;
                    image.Write(payload, 0, payload.Length);
                    image.Position = bat + 8 * (block + block / ratio);
                    byte[] entry = BitConverter.GetBytes(fileOffset | 6L);
                    image.Write(entry, 0, entry.Length);
                    if (progress != null) progress(image.Length - fileOffsetBase);
                }
                image.Flush(true);
            }
        }

        private static long FindEmptyBat(FileStream image, long capacity, uint sector) {
            if (image.Length < 4 * MiB || image.Length % MiB != 0)
                throw new InvalidDataException("Unexpected empty VHDX file length.");
            byte[] table = ReadAt(image, 192 * 1024, 64 * 1024);
            byte[] second = ReadAt(image, 256 * 1024, table.Length);
            for (int i = 0; i < table.Length; i++) {
                if (table[i] != second[i]) throw new InvalidDataException("VHDX region tables disagree.");
            }
            if (BitConverter.ToUInt32(table, 0) != 0x69676572 || BitConverter.ToUInt32(table, 8) != 2)
                throw new InvalidDataException("Unexpected VHDX region table.");
            long bat = 0, metadata = 0;
            int batLength = 0, metadataLength = 0;
            for (int i = 16; i < 80; i += 32) {
                Guid id = ReadGuid(table, i);
                long offset = BitConverter.ToInt64(table, i + 16);
                int length = BitConverter.ToInt32(table, i + 24);
                if (offset < MiB || offset % MiB != 0 || length < MiB || length % MiB != 0 ||
                    offset > image.Length || length > image.Length - offset)
                    throw new InvalidDataException("VHDX region lies outside the empty file.");
                if (id == BatRegion) { bat = offset; batLength = length; }
                if (id == MetadataRegion) { metadata = offset; metadataLength = length; }
            }
            if (bat == 0 || metadata == 0 || (bat < metadata + metadataLength && metadata < bat + batLength))
                throw new InvalidDataException("Missing or overlapping VHDX regions.");
            foreach (int headerOffset in new int[] { 64 * 1024, 128 * 1024 }) {
                byte[] header = ReadAt(image, headerOffset, 4096);
                uint expected = BitConverter.ToUInt32(header, 4);
                Array.Clear(header, 4, 4);
                long log = BitConverter.ToInt64(header, 72);
                long logLength = BitConverter.ToUInt32(header, 68);
                if (BitConverter.ToUInt32(header, 0) != 0x64616568 || Crc32C(header) != expected ||
                    ReadGuid(header, 48) != Guid.Empty || BitConverter.ToUInt32(header, 64) != 0x00010000 ||
                    log < MiB || log % MiB != 0 || logLength < MiB || logLength % MiB != 0 ||
                    log > image.Length || logLength > image.Length - log ||
                    (bat < log + logLength && log < bat + batLength) ||
                    (metadata < log + logLength && log < metadata + metadataLength))
                    throw new InvalidDataException("Unexpected VHDX header or log layout.");
            }
            byte[] meta = ReadAt(image, metadata, 64 * 1024);
            int entries = BitConverter.ToUInt16(meta, 10);
            if (BitConverter.ToUInt64(meta, 0) != 0x617461646174656DUL || entries > 2047)
                throw new InvalidDataException("Invalid VHDX metadata table.");
            bool validBlockSize = false;
            for (int i = 32; i < 32 + entries * 32; i += 32) {
                if (ReadGuid(meta, i) != FileParameters) continue;
                int offset = BitConverter.ToInt32(meta, i + 16);
                if (offset < 64 * 1024 || offset > metadataLength - 8 || BitConverter.ToInt32(meta, i + 20) != 8)
                    throw new InvalidDataException("Invalid VHDX file parameters location.");
                byte[] fileParameters = ReadAt(image, metadata + offset, 8);
                validBlockSize = BitConverter.ToInt32(fileParameters, 0) == BlockBytes &&
                                 BitConverter.ToInt32(fileParameters, 4) == 0;
            }
            long lastBlock = (capacity - 1) / BlockBytes;
            long ratio = (1L << 23) * sector / BlockBytes;
            if (!validBlockSize || (lastBlock + lastBlock / ratio + 1) * 8 > batLength)
                throw new InvalidDataException("Unexpected VHDX payload geometry.");
            image.Position = bat;
            var buffer = new byte[MiB];
            for (int remaining = batLength; remaining > 0; remaining -= buffer.Length) {
                ReadExact(image, buffer, 0, buffer.Length);
                foreach (byte value in buffer) {
                    if (value != 0) throw new InvalidDataException("The new VHDX BAT is not empty.");
                }
            }
            return bat;
        }

        private static void RefreshWriteIdentifiers(FileStream image) {
            byte[] fileId = Guid.NewGuid().ToByteArray();
            byte[] dataId = Guid.NewGuid().ToByteArray();
            foreach (int offset in new int[] { 64 * 1024, 128 * 1024 }) {
                byte[] header = ReadAt(image, offset, 4096);
                Array.Clear(header, 4, 4);
                Buffer.BlockCopy(fileId, 0, header, 16, 16);
                Buffer.BlockCopy(dataId, 0, header, 32, 16);
                Buffer.BlockCopy(BitConverter.GetBytes(Crc32C(header)), 0, header, 4, 4);
                image.Position = offset;
                image.Write(header, 0, header.Length);
            }
        }

        private static uint Crc32C(byte[] bytes) {
            uint crc = uint.MaxValue;
            foreach (byte value in bytes) {
                crc ^= value;
                for (int bit = 0; bit < 8; bit++)
                    crc = (crc >> 1) ^ ((crc & 1) == 0 ? 0U : 0x82F63B78U);
            }
            return ~crc;
        }

        private static Guid ReadGuid(byte[] data, int offset) {
            byte[] bytes = new byte[16];
            Buffer.BlockCopy(data, offset, bytes, 0, bytes.Length);
            return new Guid(bytes);
        }

        private static byte[] ReadAt(Stream stream, long position, int count) {
            var buffer = new byte[count];
            stream.Position = position;
            ReadExact(stream, buffer, 0, count);
            return buffer;
        }

        internal static void ReadExact(Stream stream, byte[] bytes, int offset, int count) {
            while (count > 0) {
                int read = stream.Read(bytes, offset, count);
                if (read == 0) throw new EndOfStreamException("Sparse capture read was shorter than expected.");
                count -= read;
                offset += read;
            }
        }
    }

    public sealed class SparseCloneJob : IDisposable {
        private Thread worker;
        private volatile bool cancelled, complete;
        private long written;
        private Exception failure;
        public bool IsComplete { get { return complete; } }
        public long WrittenBytes { get { return Interlocked.Read(ref written); } }

        public void Start(string sourcePath, string outputPath, long capacity, uint logical, uint physical,
                          AllocatedRange[] ranges) {
            if (worker != null) throw new InvalidOperationException("Sparse clone already started.");
            var snapshot = (AllocatedRange[])ranges.Clone();
            worker = new Thread(() => {
                try {
                    using (FileStream source = Native.ReadDisk(sourcePath))
                        SparseWriter.Write(outputPath, source, capacity, logical, physical, snapshot,
                            () => { if (cancelled) throw new OperationCanceledException(); },
                            bytes => Interlocked.Exchange(ref written, bytes));
                } catch (Exception ex) { failure = ex; }
                finally { complete = true; }
            });
            worker.IsBackground = true;
            worker.Start();
        }

        public void CheckResult() {
            if (!complete) throw new InvalidOperationException("Sparse clone is incomplete.");
            if (failure != null) throw new IOException("Sparse VHDX clone failed: " + failure.Message, failure);
        }

        public void Dispose() {
            cancelled = true;
            if (worker != null && (worker.ThreadState & ThreadState.Unstarted) == 0) worker.Join();
        }
    }
}
