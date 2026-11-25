// Copyright contributors. SPDX-License-Identifier: Apache-2.0
//
// Read-only reader and disk restore engine for Macrium Reflect 8 full image
// files (.mrimg). Supplied by the CraftAnything handoff, which reports deriving
// the layout independently from operator-owned image bytes without Macrium
// software, libraries or SDKs. This integration does not certify that provenance.
// See
// docs/macrium-reflect-image.md for the format notes and their evidence.
//
// C# 5 / .NET Framework 4.x only, so Windows PowerShell 5.1 can compile it in
// memory with Add-Type. The image file is only ever opened for reading.
using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace Recovery.Macrium {
    public sealed class MrimgFormatException : Exception {
        public MrimgFormatException(string message) : base(message) { }
    }

    // Block codec used for image data. Each stored block starts with a 9-byte
    // header: flags (bit0 = compressed, bit1 = 32-bit sizes), stored size and
    // original size. Compressed data is a stream of 32-bit control words
    // (bit set = match/run, clear = literal; bit 31 is the sentinel) followed
    // by literals, back-references and byte runs.
    public static class BlockCodec {
        public static int Decode(byte[] src, int srcCount, byte[] dst) {
            if (src == null || dst == null || srcCount < 9 || srcCount > src.Length) throw new MrimgFormatException("A stored block is shorter than its header.");
            byte flags = src[0];
            if ((flags & 2) == 0 || (flags & 0xFC) != 0) throw new MrimgFormatException("A stored block has an unsupported header (flags 0x" + flags.ToString("X2") + ").");
            int stored = BitConverter.ToInt32(src, 1);
            int size = BitConverter.ToInt32(src, 5);
            if (stored != srcCount) throw new MrimgFormatException("A stored block's length does not match the index.");
            if (size < 0 || size > dst.Length) throw new MrimgFormatException("A stored block is larger than the image block size.");
            if ((flags & 1) == 0) {
                if (stored - 9 != size) throw new MrimgFormatException("An uncompressed block has an inconsistent length.");
                Buffer.BlockCopy(src, 9, dst, 0, size);
                return size;
            }
            int p = 9, o = 0;
            uint cw = 1;
            while (o < size) {
                if (cw == 1) {
                    if (p + 4 > srcCount) throw Truncated();
                    cw = BitConverter.ToUInt32(src, p); p += 4;
                    if (cw == 0) throw new MrimgFormatException("A compressed block has an empty control word.");
                    continue;
                }
                if ((cw & 1) == 0) {
                    cw >>= 1;
                    if (p >= srcCount) throw Truncated();
                    dst[o++] = src[p++];
                    continue;
                }
                cw >>= 1;
                uint f = Fetch(src, p, srcCount);
                int offset, length;
                if ((f & 3) == 0) { offset = (int)((f & 0xFF) >> 2); length = 3; p += 1; }
                else if ((f & 2) == 0) { offset = (int)((f & 0xFFFF) >> 2); length = 3; p += 2; }
                else if ((f & 1) == 0) { offset = (int)((f & 0xFFFF) >> 6); length = (int)((f >> 2) & 15) + 3; p += 2; }
                else if ((f & 4) == 0) { offset = (int)((f & 0xFFFFFF) >> 8); length = (int)((f >> 3) & 31) + 3; p += 3; }
                else if ((f & 8) == 0) {
                    int shortLength = (int)((f >> 4) & 0x7FF);
                    if (shortLength != 0) { offset = (int)(f >> 15); length = shortLength + 3; p += 4; }
                    else {
                        if (p + 12 > srcCount) throw Truncated();
                        length = BitConverter.ToInt32(src, p + 4); offset = BitConverter.ToInt32(src, p + 8); p += 12;
                    }
                }
                else {
                    byte value = (byte)(f >> 16);
                    length = (int)((f >> 4) & 0xFFF);
                    if (length != 0) { if (p + 3 > srcCount) throw Truncated(); p += 3; }
                    else {
                        if (p + 7 > srcCount) throw Truncated();
                        length = BitConverter.ToInt32(src, p + 3); p += 7;
                    }
                    if (length <= 0 || length > size - o) throw new MrimgFormatException("A run extends past the end of its block.");
                    if (value == 0) Array.Clear(dst, o, length);
                    else for (int i = 0; i < length; i++) dst[o + i] = value;
                    o += length;
                    continue;
                }
                if (p > srcCount) throw Truncated();
                if (offset <= 0 || offset > o) throw new MrimgFormatException("A back-reference points before the start of its block.");
                if (length <= 0 || length > size - o) throw new MrimgFormatException("A back-reference extends past the end of its block.");
                if (offset >= length) { Buffer.BlockCopy(dst, o - offset, dst, o, length); o += length; }
                else { for (int i = 0; i < length; i++, o++) dst[o] = dst[o - offset]; }
            }
            return size;
        }
        private static uint Fetch(byte[] src, int p, int count) {
            uint v = 0;
            for (int i = 0; i < 4 && p + i < count; i++) v |= (uint)src[p + i] << (8 * i);
            return v;
        }
        private static MrimgFormatException Truncated() { return new MrimgFormatException("A compressed block ends unexpectedly."); }
    }

    public sealed class MrimgBlockRecord {
        public long FileOffset; public int StoredLength; public byte Flags; public ushort FileNumber; public byte[] Md5;
        public bool IsStored { get { return StoredLength != 0; } }
    }

    public sealed class MrimgPartition {
        public int Index { get; internal set; }
        public long StartOffset { get; internal set; }
        public long Length { get; internal set; }
        public long EndOffset { get { return StartOffset + Length; } }
        public uint MbrType { get; internal set; }
        public uint StartLba { get; internal set; }
        public uint SectorCount { get; internal set; }
        public char DriveLetter { get; internal set; }
        public string VolumeName { get; internal set; }
        public string Label { get; internal set; }
        public int BlockSize { get; internal set; }
        public long HeaderFileOffset { get; internal set; }
        public int HeaderLength { get; internal set; }
        public byte[] HeaderMd5 { get; internal set; }
        public int BlockCount { get; internal set; }
        public long IndexFileOffset { get; internal set; }
        public int StoredBlockCount { get; internal set; }
        public long StoredBytes { get; internal set; }
        public long DataBytes { get; internal set; }
        public string FileSystem { get; internal set; }
        public Guid GptType { get; internal set; }
        public Guid GptId { get; internal set; }
        public string GptName { get; internal set; }
    }

    public sealed class MrimgImage : IDisposable {
        public const string FooterMagic = "__79241006_2651_11D4_";
        private const int RecordSize = 30;
        private FileStream data;
        private FileStream index;
        private readonly List<MrimgPartition> partitions = new List<MrimgPartition>();
        private readonly List<string> unsupported = new List<string>();

        public string Path { get; private set; }
        public long FileLength { get; private set; }
        public long MetadataOffset { get; private set; }
        public string MetadataMd5 { get; private set; }
        public ushort FormatVersion { get; private set; }
        public string ImageId { get; private set; }
        public string OriginalFileName { get; private set; }
        public string DefinitionXml { get; private set; }
        public string ReflectVersion { get; private set; }
        public string BackupGuid { get; private set; }
        public string ComputerName { get; private set; }
        public DateTime CreatedUtc { get; private set; }
        public string DiskSerial { get; private set; }
        public string DiskModel { get; private set; }
        public string DiskDescription { get; private set; }
        public long Cylinders { get; private set; }
        public int TracksPerCylinder { get; private set; }
        public int SectorsPerTrack { get; private set; }
        public int BytesPerSector { get; private set; }
        public byte[] Track0 { get; private set; }
        public string PartitionStyle { get; private set; }
        public long OriginalDiskBytes { get; private set; }
        public Guid DiskGuid { get; private set; }
        public uint MbrSignature { get; private set; }
        public IList<MrimgPartition> Partitions { get { return partitions.AsReadOnly(); } }
        public IList<string> UnsupportedReasons { get { return unsupported.AsReadOnly(); } }
        public bool IsSupported { get { return unsupported.Count == 0; } }
        public long StoredBlockCount { get; private set; }
        public long StoredBytes { get; private set; }
        public long RestoreBytes { get; private set; }
        public long RequiredDiskBytes { get; private set; }

        private MrimgImage() { }

        public static MrimgImage Open(string path) {
            if (string.IsNullOrEmpty(path)) throw new ArgumentException("An image path is required.");
            MrimgImage image = new MrimgImage();
            try { image.Load(System.IO.Path.GetFullPath(path)); }
            catch { image.Dispose(); throw; }
            return image;
        }

        private void Load(string path) {
            Path = path;
            data = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 20, FileOptions.SequentialScan);
            index = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 1 << 16, FileOptions.SequentialScan);
            FileLength = data.Length;
            if (FileLength < 4096) throw new MrimgFormatException("The file is too small to be a Macrium Reflect image.");
            byte[] tail = ReadAt(data, FileLength - 48, 48);
            if (Encoding.ASCII.GetString(tail, 8, 21) != FooterMagic) throw new MrimgFormatException("The file does not end with a Macrium Reflect image footer.");
            MetadataOffset = BitConverter.ToInt64(tail, 0);
            if (MetadataOffset <= 0 || MetadataOffset >= FileLength - 48) throw new MrimgFormatException("The image footer points outside the file.");
            FormatVersion = BitConverter.ToUInt16(tail, 30);
            if (FormatVersion != 7) throw new MrimgFormatException("Only the inspected Reflect 8 format version 7 is supported.");
            if (FileLength - MetadataOffset > (512L << 20)) throw new MrimgFormatException("The image index exceeds the supported size limit.");
            byte[] storedMd5 = new byte[16]; Buffer.BlockCopy(tail, 32, storedMd5, 0, 16);
            using (MD5 md5 = MD5.Create()) {
                byte[] buffer = new byte[1 << 20];
                data.Position = MetadataOffset;
                long remaining = FileLength - 16 - MetadataOffset;
                while (remaining > 0) {
                    int n = data.Read(buffer, 0, (int)Math.Min(buffer.Length, remaining));
                    if (n <= 0) throw new EndOfStreamException();
                    md5.TransformBlock(buffer, 0, n, null, 0);
                    remaining -= n;
                }
                md5.TransformFinalBlock(buffer, 0, 0);
                if (!Same(md5.Hash, storedMd5)) throw new MrimgFormatException("The image index checksum does not match. The file is damaged or incomplete.");
                MetadataMd5 = Hex(storedMd5);
            }
            Reader r = new Reader(index, MetadataOffset, FileLength - 48);
            ImageId = BitConverter.ToUInt64(Reverse(r.Bytes(8)), 0).ToString("X16");
            uint split = r.U32();
            OriginalFileName = r.Str();
            if (split != 0) unsupported.Add("This file is a later part of a split image. Open the first file of the set.");
            string originalBase = OriginalFileName.Replace('\\', '/');
            originalBase = originalBase.Substring(originalBase.LastIndexOf('/') + 1);
            if (!originalBase.Equals(ImageId + "-00-00.mrimg", StringComparison.OrdinalIgnoreCase))
                unsupported.Add("This preview requires the known first-full-file naming convention (image ID followed by -00-00.mrimg); other backup-chain variants are unqualified.");
            // Fixed block before the definition XML; located by the XML itself.
            r.Bytes(32);
            DefinitionXml = r.Str();
            if (!DefinitionXml.StartsWith("<?xml", StringComparison.Ordinal)) throw new MrimgFormatException("The image does not contain its backup definition.");
            ReadDefinition();
            long created = (long)r.U64();
            CreatedUtc = new DateTime(1970, 1, 1, 0, 0, 0, DateTimeKind.Utc).AddSeconds(created);
            r.Bytes(12);
            r.U8();
            uint diskCount = r.U32();
            if (diskCount != 1) throw new MrimgFormatException("The image holds " + diskCount + " disks; only single-disk images are supported.");
            r.Bytes(8);
            DiskSerial = r.Str().Trim();
            r.Str();
            DiskModel = r.Str().Trim();
            r.Str();
            DiskDescription = r.Str().Trim();
            Cylinders = (long)r.U64();
            r.U32();
            TracksPerCylinder = (int)r.U32();
            SectorsPerTrack = (int)r.U32();
            BytesPerSector = (int)r.U32();
            if (BytesPerSector != 512 && BytesPerSector != 4096) throw new MrimgFormatException("The image records an unsupported sector size (" + BytesPerSector + ").");
            if (BytesPerSector != 512) unsupported.Add("4Kn image restore is not qualified in this preview; only 512-byte-sector GPT images can be restored.");
            if (SectorsPerTrack < 34 || SectorsPerTrack > 255) throw new MrimgFormatException("The image records an unexpected disk track size.");
            Track0 = r.Bytes(SectorsPerTrack * BytesPerSector);
            if (Track0[510] != 0x55 || Track0[511] != 0xAA) throw new MrimgFormatException("The image's copy of the partition table has no boot signature.");
            ReadPartitionTable();
            r.U64();
            uint count = r.U32();
            if (count == 0 || count > 128) throw new MrimgFormatException("The image records an implausible partition count.");
            for (int i = 0; i < count; i++) partitions.Add(ReadPartition(r, i));
            ValidatePartitionCoverage();
            if (r.Position != r.Limit) throw new MrimgFormatException("The image index has unexpected trailing data.");
            long required = 0, restore = 0;
            foreach (MrimgPartition p in partitions) {
                if (p.EndOffset > required) required = p.EndOffset;
                restore += p.DataBytes;
                StoredBlockCount += p.StoredBlockCount; StoredBytes += p.StoredBytes;
            }
            if (PartitionStyle == "GPT") {
                long entryBytes = (long)BitConverter.ToUInt32(Track0, BytesPerSector + 80) * 128;
                required = checked(required + ((entryBytes + BytesPerSector - 1) / BytesPerSector + 1) * BytesPerSector);
            }
            RequiredDiskBytes = Math.Max(required, OriginalDiskBytes);
            RestoreBytes = restore;
            ScanIndex();
            DetectFileSystems();
        }

        private void ReadDefinition() {
            System.Xml.XmlDocument doc = new System.Xml.XmlDocument();
            doc.XmlResolver = null;
            System.Xml.XmlReaderSettings settings = new System.Xml.XmlReaderSettings();
            settings.DtdProcessing = System.Xml.DtdProcessing.Prohibit;
            settings.XmlResolver = null;
            settings.MaxCharactersInDocument = 4 << 20;
            using (System.Xml.XmlReader reader = System.Xml.XmlReader.Create(new StringReader(DefinitionXml), settings)) doc.Load(reader);
            System.Xml.XmlElement root = doc.DocumentElement;
            if (root == null || root.Name != "backup_definition") throw new MrimgFormatException("The backup definition is not recognised.");
            ReflectVersion = root.GetAttribute("reflect");
            BackupGuid = Text(root, "backup_uuid");
            ComputerName = Text(root, "netbios");
            if (Text(root, "properties/backup_type") != "0") unsupported.Add("The image is a file and folder backup, not a disk image.");
            string aes = Text(root, "properties/aes");
            if (!string.IsNullOrEmpty(aes) && aes != "0") unsupported.Add("The image is encrypted. Encrypted images are not supported.");
            System.Xml.XmlElement password = root.SelectSingleNode("properties/password") as System.Xml.XmlElement;
            if (password != null && password.InnerText.Length > 0) unsupported.Add("The image is password protected. Protected images are not supported.");
            if (!ReflectVersion.StartsWith("v8.", StringComparison.Ordinal)) unsupported.Add("The image was written by Reflect " + ReflectVersion + "; only Reflect 8 images have been checked.");
        }

        private static string Text(System.Xml.XmlNode root, string xpath) {
            System.Xml.XmlNode node = root.SelectSingleNode(xpath);
            return node == null ? "" : node.InnerText.Trim();
        }

        private void ReadPartitionTable() {
            MbrSignature = BitConverter.ToUInt32(Track0, 440);
            bool protective = false;
            for (int i = 0; i < 4; i++) if (Track0[446 + i * 16 + 4] == 0xEE) protective = true;
            if (protective) {
                int h = BytesPerSector;
                if (Encoding.ASCII.GetString(Track0, h, 8) != "EFI PART") throw new MrimgFormatException("The image has a protective MBR but no GPT header.");
                PartitionStyle = "GPT";
                ulong alternate = BitConverter.ToUInt64(Track0, h + 32);
                OriginalDiskBytes = checked((checked((long)alternate) + 1) * BytesPerSector);
                byte[] guid = new byte[16]; Buffer.BlockCopy(Track0, h + 56, guid, 0, 16);
                DiskGuid = new Guid(guid);
                long entries = (long)BitConverter.ToUInt64(Track0, h + 72);
                uint entryCount = BitConverter.ToUInt32(Track0, h + 80);
                uint entrySize = BitConverter.ToUInt32(Track0, h + 84);
                if (entries != 2 || entrySize != 128 || entryCount == 0 || entryCount > 1024 ||
                    (entries * BytesPerSector + entryCount * entrySize) > Track0.Length)
                    throw new MrimgFormatException("The image's GPT layout is not supported.");
                int headerSize = (int)BitConverter.ToUInt32(Track0, h + 12);
                if (headerSize < 92 || headerSize > BytesPerSector) throw new MrimgFormatException("The image's GPT header size is not supported.");
                if (Gpt.Crc32(Track0, h + 0, headerSize, 16) != BitConverter.ToUInt32(Track0, h + 16)) throw new MrimgFormatException("The image's GPT header checksum is wrong.");
                if (Gpt.Crc32(Track0, (int)(entries * BytesPerSector), (int)(entryCount * entrySize), -1) != BitConverter.ToUInt32(Track0, h + 88))
                    throw new MrimgFormatException("The image's GPT partition entries checksum is wrong.");
            }
            else {
                PartitionStyle = "MBR";
                unsupported.Add("MBR image restore is not qualified in this preview; only complete GPT images can be restored.");
                for (int i = 0; i < 4; i++) {
                    byte t = Track0[446 + i * 16 + 4];
                    if (t == 0x05 || t == 0x0F || t == 0x85) unsupported.Add("The image's MBR disk has an extended partition; only primary partitions are supported.");
                }
            }
        }

        // Never publish table entries for partitions whose content is absent,
        // or let metadata extents disagree with the captured partition table.
        private void ValidatePartitionCoverage() {
            List<MrimgPartition> ordered = new List<MrimgPartition>(partitions);
            ordered.Sort(delegate(MrimgPartition a, MrimgPartition b) { return a.StartOffset.CompareTo(b.StartOffset); });
            long end = Track0.Length;
            foreach (MrimgPartition p in ordered) {
                if (p.StartOffset < end) throw new MrimgFormatException("Image partitions overlap.");
                end = checked(p.StartOffset + p.Length);
            }
            int active = 0;
            HashSet<Guid> ids = new HashSet<Guid>();
            if (PartitionStyle == "GPT") {
                int h = BytesPerSector;
                long first = checked((long)BitConverter.ToUInt64(Track0, h + 40));
                long last = checked((long)BitConverter.ToUInt64(Track0, h + 48));
                int count = (int)BitConverter.ToUInt32(Track0, h + 80);
                long tableSectors = ((long)count * 128 + BytesPerSector - 1) / BytesPerSector;
                if (BitConverter.ToUInt32(Track0, h + 8) != 0x10000 || BitConverter.ToUInt64(Track0, h + 24) != 1 ||
                    DiskGuid == Guid.Empty || first < 2 + tableSectors || last < first || last >= OriginalDiskBytes / BytesPerSector - 1 - tableSectors)
                    throw new MrimgFormatException("The GPT usable range or identity is invalid.");
                for (int i = 0; i < 4; i++) if (Track0[450 + i * 16] != 0 && Track0[450 + i * 16] != 0xEE)
                    throw new MrimgFormatException("Hybrid MBR/GPT disks are not supported.");
                for (int i = 0; i < count; i++) {
                    int at = 2 * BytesPerSector + i * 128;
                    byte[] type = new byte[16]; Buffer.BlockCopy(Track0, at, type, 0, 16);
                    if (new Guid(type) == Guid.Empty) continue;
                    byte[] id = new byte[16]; Buffer.BlockCopy(Track0, at + 16, id, 0, 16);
                    Guid guid = new Guid(id);
                    if (guid == Guid.Empty || !ids.Add(guid)) throw new MrimgFormatException("GPT partition identities are empty or duplicated.");
                    long a = checked((long)BitConverter.ToUInt64(Track0, at + 32));
                    long b = checked((long)BitConverter.ToUInt64(Track0, at + 40));
                    if (a < first || b < a || b > last) throw new MrimgFormatException("A GPT partition is outside the usable range.");
                    RequireCapturedExtent(checked(a * BytesPerSector), checked((b - a + 1) * BytesPerSector));
                    active++;
                }
            } else {
                for (int i = 0; i < 4; i++) {
                    int at = 446 + i * 16;
                    if (Track0[at + 4] == 0) continue;
                    long a = BitConverter.ToUInt32(Track0, at + 8), n = BitConverter.ToUInt32(Track0, at + 12);
                    if (n == 0) throw new MrimgFormatException("An MBR partition has zero length.");
                    RequireCapturedExtent(checked(a * BytesPerSector), checked(n * BytesPerSector));
                    active++;
                }
            }
            if (active != partitions.Count) throw new MrimgFormatException("The partition table and captured partition set differ; partial-disk images are unsupported.");
        }

        private void RequireCapturedExtent(long start, long length) {
            int matches = 0;
            foreach (MrimgPartition p in partitions) if (p.StartOffset == start && p.Length == length) matches++;
            if (matches != 1) throw new MrimgFormatException("A partition table entry has no matching captured content; partial-disk images are unsupported.");
        }

        private MrimgPartition ReadPartition(Reader r, int ordinal) {
            MrimgPartition p = new MrimgPartition();
            long start = (long)r.U64();
            long endInclusive = (long)r.U64();
            r.Bytes(12);
            p.MbrType = r.U32();
            p.StartLba = r.U32();
            p.SectorCount = r.U32();
            r.Bytes(12);
            byte letter = r.U8();
            p.DriveLetter = letter == 0 ? '\0' : (char)letter;
            p.VolumeName = r.Str();
            p.Label = r.Str();
            byte[] mid = r.Bytes(15);
            p.Index = mid[0];
            byte[] tail = r.Bytes(0x5B);
            long tailStart = BitConverter.ToInt64(tail, 5);
            long tailLength = BitConverter.ToInt64(tail, 13);
            p.BlockSize = BitConverter.ToInt32(tail, 0x51);
            string fileName = r.Str();
            if (fileName != OriginalFileName) unsupported.Add("Partition " + (ordinal + 1) + " refers to another image file (" + fileName + ").");
            uint a = r.U32(), b = r.U32();
            p.HeaderFileOffset = (long)r.U64();
            ushort headerFile = r.U16();
            p.HeaderLength = (int)r.U32();
            p.HeaderMd5 = r.Bytes(16);
            uint blocks = r.U32();
            p.IndexFileOffset = r.Position;
            r.Skip((long)blocks * RecordSize);
            if (start < 0 || endInclusive < start || endInclusive == long.MaxValue || tailLength <= 0 || tailStart != start || tailLength != endInclusive - start + 1)
                throw new MrimgFormatException("Partition " + (ordinal + 1) + " has inconsistent extents.");
            if (a != 2 || b != 1) throw new MrimgFormatException("Partition " + (ordinal + 1) + " has an unrecognised index header.");
            if (headerFile != 0) unsupported.Add("Partition " + (ordinal + 1) + " stores data in another file of the backup set.");
            if (p.BlockSize < 4096 || p.BlockSize > (16 << 20) || p.BlockSize % 512 != 0) throw new MrimgFormatException("Partition " + (ordinal + 1) + " has an unsupported block size.");
            if (p.HeaderLength < 0 || p.HeaderLength > (64 << 20) || p.HeaderLength % BytesPerSector != 0 || p.HeaderLength > tailLength || p.BlockSize % BytesPerSector != 0) throw new MrimgFormatException("Partition " + (ordinal + 1) + " has an invalid file-system header or sector alignment.");
            if (p.HeaderLength > 0 && (p.HeaderFileOffset < 0 || p.HeaderFileOffset + p.HeaderLength > MetadataOffset)) throw new MrimgFormatException("Partition " + (ordinal + 1) + " header lies outside the data area.");
            p.StartOffset = start;
            p.Length = tailLength;
            p.BlockCount = (int)blocks;
            long dataArea = p.Length - p.HeaderLength;
            long needed = (dataArea + p.BlockSize - 1) / p.BlockSize;
            if (blocks < needed) throw new MrimgFormatException("Partition " + (ordinal + 1) + " index does not cover the partition.");
            if (start % BytesPerSector != 0 || p.Length % BytesPerSector != 0) throw new MrimgFormatException("Partition " + (ordinal + 1) + " is not sector aligned.");
            if ((long)p.StartLba * BytesPerSector != start && p.StartLba != 0) throw new MrimgFormatException("Partition " + (ordinal + 1) + " start does not match its table entry.");
            if (start < Track0.Length) throw new MrimgFormatException("Partition " + (ordinal + 1) + " overlaps the partition table.");
            if (PartitionStyle == "GPT") ReadGptEntry(p);
            return p;
        }

        private void ReadGptEntry(MrimgPartition p) {
            int h = BytesPerSector;
            uint count = BitConverter.ToUInt32(Track0, h + 80);
            int entries = 2 * BytesPerSector;
            for (int i = 0; i < count; i++) {
                int e = entries + i * 128;
                long first = (long)BitConverter.ToUInt64(Track0, e + 32);
                if (first * BytesPerSector != p.StartOffset) continue;
                byte[] g = new byte[16];
                Buffer.BlockCopy(Track0, e, g, 0, 16); p.GptType = new Guid(g);
                Buffer.BlockCopy(Track0, e + 16, g, 0, 16); p.GptId = new Guid(g);
                p.GptName = Encoding.Unicode.GetString(Track0, e + 56, 72).TrimEnd('\0');
                return;
            }
            throw new MrimgFormatException("A partition in the image is missing from its GPT.");
        }

        // Reads every index record once: counts stored data, checks offsets
        // and finds references to other files of a backup set.
        private void ScanIndex() {
            StoredBlockCount = 0; StoredBytes = 0;
            bool foreign = false;
            foreach (MrimgPartition p in partitions) {
                int stored = 0; long bytes = 0, restore = (long)p.HeaderLength;
                long dataStart = p.StartOffset + p.HeaderLength;
                ForEachRecord(p, delegate(int i, MrimgBlockRecord rec) {
                    if (rec.FileNumber != 0) { foreign = true; return; }
                    if (!rec.IsStored) return;
                    if (rec.Flags != 1) throw new MrimgFormatException("A block record has unknown flags (0x" + rec.Flags.ToString("X2") + ").");
                    if (rec.FileOffset < 0 || rec.FileOffset + rec.StoredLength > MetadataOffset || rec.StoredLength < 9 || rec.StoredLength > p.BlockSize + 64)
                        throw new MrimgFormatException("A block record points outside the data area.");
                    long at = dataStart + (long)i * p.BlockSize;
                    if (at >= p.EndOffset) throw new MrimgFormatException("A stored block lies outside its partition.");
                    stored++; bytes += rec.StoredLength;
                    restore += Math.Min(p.BlockSize, p.EndOffset - at);
                });
                p.StoredBlockCount = stored; p.StoredBytes = bytes; p.DataBytes = restore;
                StoredBlockCount += stored; StoredBytes += bytes;
            }
            if (foreign) unsupported.Add("The image depends on other files of its backup set (incremental, differential or split). Only a self-contained full image can be restored.");
            long total = 0; foreach (MrimgPartition p in partitions) total += p.DataBytes;
            RestoreBytes = total;
        }

        private void DetectFileSystems() {
            byte[] buffer = new byte[MaxBlockSize()];
            foreach (MrimgPartition p in partitions) {
                byte[] first = null;
                if (p.HeaderLength > 0) first = ReadAt(data, p.HeaderFileOffset, 512);
                else {
                    MrimgBlockRecord rec = ReadRecord(p, 0);
                    if (rec.IsStored && rec.FileNumber == 0) {
                        int n = ReadBlock(p, rec, buffer);
                        if (n >= 512) { first = new byte[512]; Buffer.BlockCopy(buffer, 0, first, 0, 512); }
                    }
                }
                p.FileSystem = FileSystemName(first);
            }
        }

        private static string FileSystemName(byte[] s) {
            if (s == null) return "None";
            string oem = Encoding.ASCII.GetString(s, 3, 8);
            if (oem == "NTFS    ") return "NTFS";
            if (oem == "-FVE-FS-") return "BitLocker";
            if (oem == "EXFAT   ") return "exFAT";
            if (s[510] == 0x55 && s[511] == 0xAA) {
                if (Encoding.ASCII.GetString(s, 82, 8) == "FAT32   ") return "FAT32";
                if (Encoding.ASCII.GetString(s, 54, 5) == "FAT16" || Encoding.ASCII.GetString(s, 54, 5) == "FAT12") return "FAT";
            }
            if (Encoding.ASCII.GetString(s, 3, 4) == "ReFS") return "ReFS";
            return "Unknown";
        }

        public int MaxBlockSize() {
            int max = 0;
            foreach (MrimgPartition p in partitions) if (p.BlockSize > max) max = p.BlockSize;
            return max;
        }

        public void ValidateRestoreGeometry(long targetBytes, int sector) {
            if (!IsSupported) throw new MrimgFormatException("The image format is not supported for restore.");
            if (sector <= 0 || sector != BytesPerSector || targetBytes <= 0 || targetBytes % sector != 0 || targetBytes < RequiredDiskBytes)
                throw new MrimgFormatException("The target size or sector size cannot receive this image.");
            if (PartitionStyle == "GPT") {
                byte[] backup; long lba;
                Gpt.RetargetTrack0(Track0, sector, targetBytes / sector, out backup, out lba);
            }
        }

        public delegate void RecordVisitor(int blockIndex, MrimgBlockRecord record);

        public void ForEachRecord(MrimgPartition p, RecordVisitor visit) {
            const int Chunk = 8192;
            byte[] raw = new byte[Chunk * RecordSize];
            for (int first = 0; first < p.BlockCount; first += Chunk) {
                int n = Math.Min(Chunk, p.BlockCount - first);
                ReadInto(index, p.IndexFileOffset + (long)first * RecordSize, raw, n * RecordSize);
                for (int i = 0; i < n; i++) visit(first + i, Parse(raw, i * RecordSize));
            }
        }

        public MrimgBlockRecord ReadRecord(MrimgPartition p, int blockIndex) {
            if (blockIndex < 0 || blockIndex >= p.BlockCount) throw new ArgumentOutOfRangeException("blockIndex");
            return Parse(ReadAt(index, p.IndexFileOffset + (long)blockIndex * RecordSize, RecordSize), 0);
        }

        private static MrimgBlockRecord Parse(byte[] raw, int o) {
            MrimgBlockRecord rec = new MrimgBlockRecord();
            rec.FileOffset = BitConverter.ToInt64(raw, o);
            rec.Md5 = new byte[16]; Buffer.BlockCopy(raw, o + 8, rec.Md5, 0, 16);
            uint length = BitConverter.ToUInt32(raw, o + 24);
            rec.StoredLength = (int)(length & 0xFFFFFF);
            rec.Flags = (byte)(length >> 24);
            rec.FileNumber = BitConverter.ToUInt16(raw, o + 28);
            return rec;
        }

        private byte[] stored;
        private readonly MD5 blockMd5 = MD5.Create();

        // Decodes one stored block into buffer and checks its MD5. Returns the
        // decoded length (the partition block size).
        public int ReadBlock(MrimgPartition p, MrimgBlockRecord rec, byte[] buffer) {
            if (!rec.IsStored) throw new ArgumentException("The block is not stored in the image.");
            if (rec.FileNumber != 0) throw new MrimgFormatException("The block is stored in another file of the backup set.");
            if (stored == null || stored.Length < rec.StoredLength) stored = new byte[Math.Max(rec.StoredLength, MaxBlockSize() + 64)];
            ReadInto(data, rec.FileOffset, stored, rec.StoredLength);
            int n = BlockCodec.Decode(stored, rec.StoredLength, buffer);
            if (n != p.BlockSize) throw new MrimgFormatException("A block decoded to an unexpected size.");
            if (!Same(blockMd5.ComputeHash(buffer, 0, n), rec.Md5)) throw new MrimgFormatException("A block's checksum does not match. The image is damaged.");
            return n;
        }

        public byte[] ReadHeader(MrimgPartition p) {
            if (p.HeaderLength == 0) return new byte[0];
            byte[] header = ReadAt(data, p.HeaderFileOffset, p.HeaderLength);
            if (!Same(blockMd5.ComputeHash(header), p.HeaderMd5)) throw new MrimgFormatException("A file-system header checksum does not match. The image is damaged.");
            return header;
        }

        internal static byte[] ReadAt(Stream s, long offset, int count) {
            byte[] b = new byte[count]; ReadInto(s, offset, b, count); return b;
        }
        internal static void ReadInto(Stream s, long offset, byte[] b, int count) {
            if (s.Position != offset) s.Position = offset;
            int read = 0;
            while (read < count) {
                int n = s.Read(b, read, count - read);
                if (n <= 0) throw new MrimgFormatException("The image file ends unexpectedly.");
                read += n;
            }
        }
        internal static bool Same(byte[] a, byte[] b) {
            if (a == null || b == null || a.Length != b.Length) return false;
            int d = 0; for (int i = 0; i < a.Length; i++) d |= a[i] ^ b[i];
            return d == 0;
        }
        internal static string Hex(byte[] b) { return BitConverter.ToString(b).Replace("-", "").ToLowerInvariant(); }
        private static byte[] Reverse(byte[] b) { Array.Reverse(b); return b; }

        public void Dispose() {
            if (data != null) { data.Dispose(); data = null; }
            if (index != null) { index.Dispose(); index = null; }
            blockMd5.Dispose();
        }

        // Sequential little-endian reader over the metadata region.
        private sealed class Reader {
            private readonly FileStream s; private readonly long limit; private long pos;
            private readonly byte[] buf = new byte[1 << 16]; private long bufStart = -1; private int bufLen;
            public Reader(FileStream stream, long start, long end) { s = stream; pos = start; limit = end; }
            public long Position { get { return pos; } }
            public long Limit { get { return limit; } }
            public byte[] Bytes(int n) {
                if (n < 0 || n > limit - pos) throw new MrimgFormatException("The image index ends unexpectedly.");
                byte[] b = new byte[n];
                int done = 0;
                while (done < n) {
                    if (bufStart < 0 || pos < bufStart || pos >= bufStart + bufLen) {
                        bufStart = pos; bufLen = (int)Math.Min(buf.Length, limit - pos);
                        ReadInto(s, bufStart, buf, bufLen);
                    }
                    int at = (int)(pos - bufStart);
                    int take = Math.Min(n - done, bufLen - at);
                    Buffer.BlockCopy(buf, at, b, done, take);
                    done += take; pos += take;
                }
                return b;
            }
            public void Skip(long n) { if (n < 0 || n > limit - pos) throw new MrimgFormatException("The image index ends unexpectedly."); pos += n; }
            public byte U8() { return Bytes(1)[0]; }
            public ushort U16() { return BitConverter.ToUInt16(Bytes(2), 0); }
            public uint U32() { return BitConverter.ToUInt32(Bytes(4), 0); }
            public ulong U64() { return BitConverter.ToUInt64(Bytes(8), 0); }
            // Length-prefixed string: one byte, or 0xFF + UInt16, or 0xFFFF + UInt32.
            public string Str() {
                long n = U8();
                if (n == 0xFF) { n = U16(); if (n == 0xFFFF) n = U32(); }
                if (n > (4 << 20)) throw new MrimgFormatException("The image index holds an implausible string.");
                return Encoding.UTF8.GetString(Bytes((int)n));
            }
        }
    }

    public static class Gpt {
        private static uint[] table;
        public static uint Crc32(byte[] b, int offset, int count, int zeroAt) {
            if (table == null) {
                uint[] t = new uint[256];
                for (uint i = 0; i < 256; i++) { uint c = i; for (int k = 0; k < 8; k++) c = (c & 1) != 0 ? 0xEDB88320u ^ (c >> 1) : c >> 1; t[i] = c; }
                table = t;
            }
            uint crc = 0xFFFFFFFF;
            for (int i = 0; i < count; i++) {
                byte v = (zeroAt >= 0 && i >= zeroAt && i < zeroAt + 4) ? (byte)0 : b[offset + i];
                crc = table[(crc ^ v) & 0xFF] ^ (crc >> 8);
            }
            return ~crc;
        }

        // Rewrites the primary GPT (inside a copy of track 0) for a target disk
        // of targetSectors sectors and builds the matching backup area
        // (entries followed by the backup header). Partition entries and the
        // disk GUID are kept exactly as captured.
        public static byte[] RetargetTrack0(byte[] track0, int sector, long targetSectors, out byte[] backup, out long backupLba) {
            byte[] t = (byte[])track0.Clone();
            int h = sector;
            int headerSize = (int)BitConverter.ToUInt32(t, h + 12);
            uint count = BitConverter.ToUInt32(t, h + 80);
            int entryBytes = (int)(count * 128);
            int entrySectors = (entryBytes + sector - 1) / sector;
            long last = targetSectors - 1;
            long lastUsable = last - 1 - entrySectors;
            long maxUsed = 0;
            for (int i = 0; i < count; i++) {
                byte[] type = new byte[16]; Buffer.BlockCopy(t, 2 * sector + i * 128, type, 0, 16);
                if (new Guid(type) == Guid.Empty) continue;
                long end = (long)BitConverter.ToUInt64(t, 2 * sector + i * 128 + 40);
                if (end > maxUsed) maxUsed = end;
            }
            if (maxUsed > lastUsable) throw new MrimgFormatException("The target disk is too small for the image's partitions.");
            Put(t, h + 32, (ulong)last);
            Put(t, h + 48, (ulong)lastUsable);
            Put(t, h + 16, 0u);
            Put(t, h + 16, Crc32(t, h, headerSize, -1));
            // Protective MBR size field.
            for (int i = 0; i < 4; i++) {
                int e = 446 + i * 16;
                if (t[e + 4] == 0xEE) Put(t, e + 12, (uint)Math.Min(0xFFFFFFFFL, last));
            }
            backup = new byte[(entrySectors + 1) * sector];
            Buffer.BlockCopy(t, 2 * sector, backup, 0, entryBytes);
            int bh = entrySectors * sector;
            Buffer.BlockCopy(t, h, backup, bh, headerSize);
            Put(backup, bh + 24, (ulong)last);
            Put(backup, bh + 32, 1UL);
            Put(backup, bh + 72, (ulong)(last - entrySectors));
            Put(backup, bh + 16, 0u);
            Put(backup, bh + 16, Crc32(backup, bh, headerSize, -1));
            backupLba = last - entrySectors;
            return t;
        }
        private static void Put(byte[] b, int o, uint v) { Buffer.BlockCopy(BitConverter.GetBytes(v), 0, b, o, 4); }
        private static void Put(byte[] b, int o, ulong v) { Buffer.BlockCopy(BitConverter.GetBytes(v), 0, b, o, 8); }
    }

    // Reads every stored block and checks it against its MD5, in steps so the
    // caller can show progress and cancel between steps.
    public sealed class MrimgVerifySession {
        private readonly MrimgImage image; private int part; private int block; private readonly byte[] buffer;
        public long TotalBytes { get; private set; }
        public long DoneBytes { get; private set; }
        public long BlocksChecked { get; private set; }
        public bool Completed { get; private set; }
        public MrimgVerifySession(MrimgImage image) {
            this.image = image; buffer = new byte[image.MaxBlockSize()];
            TotalBytes = image.StoredBytes;
            foreach (MrimgPartition p in image.Partitions) TotalBytes += p.HeaderLength;
        }
        public bool Step(long budgetBytes) {
            if (budgetBytes <= 0) throw new ArgumentOutOfRangeException("budgetBytes");
            long spent = 0;
            int batches = 0;
            while (!Completed && spent < budgetBytes && batches++ < 64) {
                if (part >= image.Partitions.Count) { Completed = true; break; }
                MrimgPartition p = image.Partitions[part];
                if (block == 0 && p.HeaderLength > 0) { image.ReadHeader(p); DoneBytes += p.HeaderLength; spent += p.HeaderLength; }
                int end = Math.Min(p.BlockCount, block + 256);
                for (; block < end; block++) {
                    MrimgBlockRecord rec = image.ReadRecord(p, block);
                    if (!rec.IsStored) continue;
                    image.ReadBlock(p, rec, buffer);
                    DoneBytes += rec.StoredLength; spent += rec.StoredLength; BlocksChecked++;
                }
                if (block >= p.BlockCount) { part++; block = 0; }
            }
            return Completed;
        }
    }

    // Writes an image to a disk (or a disk-sized file) in steps: partition
    // data first, then the backup GPT and the primary table after data flush.
    // Interrupted or failed restores still require reinspection; not atomic.
    // An optional read-back pass compares every written block with its MD5.
    public sealed class MrimgRestoreSession : IDisposable {
        private readonly MrimgImage image; private readonly Stream target; private readonly long targetBytes;
        private readonly bool skipZeroBlocks; private readonly bool readBack;
        private readonly byte[] buffer; private readonly byte[] check; private readonly MD5 md5 = MD5.Create();
        private int phase; private int part; private int block;
        private byte[] track0; private byte[] backup; private long backupLba;
        public long TotalBytes { get; private set; }
        public long DoneBytes { get; private set; }
        public long WrittenBytes { get; private set; }
        public long VerifiedBytes { get; private set; }
        public string Stage { get; private set; }
        public bool Completed { get; private set; }
        public int Phase { get { return phase; } }

        public MrimgRestoreSession(MrimgImage image, Stream target, long targetBytes, int targetSectorSize, bool readBack, bool skipZeroBlocks) {
            if (!image.IsSupported) throw new MrimgFormatException("This image cannot be restored: " + string.Join(" ", new List<string>(image.UnsupportedReasons).ToArray()));
            if (targetSectorSize != image.BytesPerSector) throw new MrimgFormatException("The target's sector size (" + targetSectorSize + ") differs from the image's (" + image.BytesPerSector + ").");
            if (targetBytes < image.RequiredDiskBytes) throw new MrimgFormatException("The target disk is smaller than the image needs.");
            image.ValidateRestoreGeometry(targetBytes, targetSectorSize);
            if (!target.CanWrite || !target.CanSeek || (readBack && !target.CanRead)) throw new ArgumentException("The target must be seekable and writable.");
            this.image = image; this.target = target; this.targetBytes = targetBytes;
            this.readBack = readBack; this.skipZeroBlocks = skipZeroBlocks;
            buffer = new byte[image.MaxBlockSize()]; check = new byte[image.MaxBlockSize()];
            long sectors = targetBytes / image.BytesPerSector;
            if (image.PartitionStyle == "GPT") track0 = Gpt.RetargetTrack0(image.Track0, image.BytesPerSector, sectors, out backup, out backupLba);
            else track0 = (byte[])image.Track0.Clone();
            TotalBytes = image.RestoreBytes * (readBack ? 2 : 1);
            Stage = "Writing partitions";
        }

        public bool Step(long budgetBytes) {
            if (budgetBytes <= 0) throw new ArgumentOutOfRangeException("budgetBytes");
            long spent = 0;
            int enteringPhase = phase, batches = 0;
            while (!Completed && spent < budgetBytes && batches++ < 256) {
                if (phase == 0 || phase == 2) spent += DataStep(phase == 2);
                else if (phase == 1) {
                    target.Flush(); FlushDevice();
                    if (backup != null) {
                        WriteAt(backupLba * image.BytesPerSector, backup, backup.Length);
                        target.Flush(); FlushDevice();
                    }
                    WriteAt(0, track0, track0.Length);
                    target.Flush();
                    FlushDevice();
                    phase = readBack ? 2 : 3; part = 0; block = 0;
                    Stage = readBack ? "Checking written data" : "Done";
                }
                else {
                    if (readBack) {
                        byte[] t = ReadTarget(0, track0.Length);
                        if (!MrimgImage.Same(t, track0)) throw new MrimgFormatException("The partition table read back from the target does not match.");
                        if (backup != null && !MrimgImage.Same(ReadTarget(backupLba * image.BytesPerSector, backup.Length), backup))
                            throw new MrimgFormatException("The backup partition table read back from the target does not match.");
                    }
                    Completed = true; Stage = "Done";
                }
                if (phase != enteringPhase) break;
            }
            return Completed;
        }

        private long DataStep(bool verify) {
            if (part >= image.Partitions.Count) { phase++; part = 0; block = 0; if (phase == 1) Stage = "Writing the partition table"; return 0; }
            MrimgPartition p = image.Partitions[part];
            long spent = 0;
            long dataStart = p.StartOffset + p.HeaderLength;
            if (block == 0 && p.HeaderLength > 0) {
                byte[] header = image.ReadHeader(p);
                if (verify) { if (!MrimgImage.Same(ReadTarget(p.StartOffset, header.Length), header)) throw Mismatch(p); VerifiedBytes += header.Length; }
                else { WriteAt(p.StartOffset, header, header.Length); WrittenBytes += header.Length; }
                DoneBytes += header.Length; spent += header.Length;
            }
            int end = Math.Min(p.BlockCount, block + 64);
            for (; block < end; block++) {
                MrimgBlockRecord rec = image.ReadRecord(p, block);
                if (!rec.IsStored) continue;
                long at = dataStart + (long)block * p.BlockSize;
                int n = (int)Math.Min(p.BlockSize, p.EndOffset - at);
                if (verify) {
                    ReadTargetInto(at, check, n);
                    if (n == p.BlockSize) {
                        if (!MrimgImage.Same(md5.ComputeHash(check, 0, n), rec.Md5)) throw Mismatch(p);
                    }
                    else {
                        image.ReadBlock(p, rec, buffer);
                        for (int i = 0; i < n; i++) if (check[i] != buffer[i]) throw Mismatch(p);
                    }
                    VerifiedBytes += n;
                }
                else {
                    image.ReadBlock(p, rec, buffer);
                    if (!(skipZeroBlocks && AllZero(buffer, n))) { WriteAt(at, buffer, n); WrittenBytes += n; }
                }
                DoneBytes += n; spent += n;
            }
            if (block >= p.BlockCount) { part++; block = 0; }
            return spent;
        }

        private static MrimgFormatException Mismatch(MrimgPartition p) {
            return new MrimgFormatException("Data read back from partition " + (p.Index + 1) + " on the target does not match the image.");
        }
        private static bool AllZero(byte[] b, int n) { for (int i = 0; i < n; i++) if (b[i] != 0) return false; return true; }
        private void WriteAt(long offset, byte[] b, int n) {
            if (offset < 0 || offset + n > targetBytes) throw new MrimgFormatException("A write would fall outside the target disk.");
            if (target.Position != offset) target.Position = offset;
            target.Write(b, 0, n);
        }
        private byte[] ReadTarget(long offset, int n) { byte[] b = new byte[n]; ReadTargetInto(offset, b, n); return b; }
        private void ReadTargetInto(long offset, byte[] b, int n) {
            if (target.Position != offset) target.Position = offset;
            int read = 0;
            while (read < n) { int k = target.Read(b, read, n - read); if (k <= 0) throw new MrimgFormatException("The target ended while reading back."); read += k; }
        }
        private void FlushDevice() {
            FileStream fs = target as FileStream;
            if (fs != null) fs.Flush(true);
        }
        public void Dispose() { md5.Dispose(); }
    }

    // Windows physical-disk access for the restore, opened exclusively.
    // The caller is responsible for choosing, clearing and
    // taking the disk offline under the platform's guarded storage APIs.
    public static class DiskDevice {
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern SafeFileHandle CreateFile(string path, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool DeviceIoControl(SafeFileHandle device, uint code, IntPtr input, int inputSize, byte[] output, int outputSize, out int returned, IntPtr overlapped);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool DeviceIoControl(SafeFileHandle device, uint code, IntPtr input, int inputSize, IntPtr output, int outputSize, out int returned, IntPtr overlapped);

        public static FileStream OpenForRestore(string devicePath) {
            if (devicePath == null || !System.Text.RegularExpressions.Regex.IsMatch(devicePath, @"^\\\\\.\\PhysicalDrive[0-9]+$", System.Text.RegularExpressions.RegexOptions.IgnoreCase))
                throw new ArgumentException("A \\\\.\\PhysicalDriveN path is required.");
            if (Environment.OSVersion.Platform != PlatformID.Win32NT) throw new InvalidOperationException("Physical disk restore requires Windows PE.");
            using (Microsoft.Win32.RegistryKey key = Microsoft.Win32.Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Control\MiniNT")) {
                if (key == null) throw new InvalidOperationException("Physical disk restore requires Windows PE.");
            }
            // GENERIC_READ|GENERIC_WRITE, no sharing, OPEN_EXISTING.
            SafeFileHandle h = CreateFile(devicePath, 0xC0000000, 0, IntPtr.Zero, 3, 0, IntPtr.Zero);
            if (h.IsInvalid) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(), "The target disk could not be opened for restore.");
            // Disable managed buffering. Native caching remains OS-managed;
            // Flush(true) requests FlushFileBuffers before read-back verification.
            return new FileStream(h, FileAccess.ReadWrite, 1, false);
        }

        // IOCTL_DISK_GET_LENGTH_INFO and IOCTL_DISK_GET_DRIVE_GEOMETRY_EX.
        public static long GetLength(FileStream disk) {
            byte[] o = new byte[8]; int n;
            if (!DeviceIoControl(disk.SafeFileHandle, 0x7405C, IntPtr.Zero, 0, o, 8, out n, IntPtr.Zero))
                throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(), "The target disk size could not be read.");
            return BitConverter.ToInt64(o, 0);
        }
        public static int GetSectorSize(FileStream disk) {
            byte[] o = new byte[256]; int n;
            if (!DeviceIoControl(disk.SafeFileHandle, 0x700A0, IntPtr.Zero, 0, o, o.Length, out n, IntPtr.Zero))
                throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(), "The target disk geometry could not be read.");
            return BitConverter.ToInt32(o, 20);
        }
        public static int GetDeviceNumber(FileStream disk) {
            byte[] o = new byte[12]; int n;
            if (!DeviceIoControl(disk.SafeFileHandle, 0x2D1080, IntPtr.Zero, 0, o, o.Length, out n, IntPtr.Zero) || n < 12)
                throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(), "The opened target disk identity could not be read.");
            return checked((int)BitConverter.ToUInt32(o, 4));
        }
        // IOCTL_DISK_UPDATE_PROPERTIES: ask Windows to re-read the new table.
        public static void RefreshPartitionTable(FileStream disk) {
            int n;
            if (!DeviceIoControl(disk.SafeFileHandle, 0x70140, IntPtr.Zero, 0, IntPtr.Zero, 0, out n, IntPtr.Zero))
                throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(), "The written partition table could not be refreshed.");
        }
    }
}
