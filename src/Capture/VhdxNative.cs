// Copyright contributors. SPDX-License-Identifier: GPL-3.0-or-later
// Windows inbox VirtDisk API only; no Hyper-V PowerShell or redistributable DLL.
using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using Microsoft.Win32.SafeHandles;

namespace Prime.Vhdx {
    public static class Probe {
        public static bool IsPlainNtfsHeader(byte[] header, uint sector) {
            return header!=null && header.Length>=512 &&
                Encoding.ASCII.GetString(header,3,8)=="NTFS    " &&
                header[510]==0x55 && header[511]==0xAA &&
                (uint)(header[11] | (header[12]<<8))==sector;
        }
        public static bool ReadPlainNtfsHeader(string path, long offset, uint sector) {
            if ((sector!=512 && sector!=4096) || offset<0 || offset%sector!=0) throw new ArgumentException("Invalid partition geometry.");
            using (FileStream stream=Native.ReadDisk(path)) {
                stream.Seek(offset,SeekOrigin.Begin);
                byte[] header=new byte[sector]; int read=0;
                while(read<header.Length) { int n=stream.Read(header,read,header.Length-read); if(n==0) throw new EndOfStreamException(); read+=n; }
                return IsPlainNtfsHeader(header,sector);
            }
        }
    }
    // Enable the required privilege on this thread only, restoring its token
    // afterward. Never change the process token used by other capabilities.
    internal sealed class VolumePrivilege : IDisposable {
        [StructLayout(LayoutKind.Sequential)] private struct Privileges { public uint Count, Low; public int High; public uint Attributes; }
        [DllImport("kernel32.dll")] private static extern IntPtr GetCurrentThread();
        [DllImport("advapi32.dll", SetLastError=true)] private static extern bool OpenThreadToken(IntPtr thread, uint access, bool openAsSelf, out SafeFileHandle token);
        [DllImport("advapi32.dll", SetLastError=true)] private static extern bool ImpersonateSelf(int level);
        [DllImport("advapi32.dll", SetLastError=true)] private static extern bool RevertToSelf();
        [DllImport("advapi32.dll", CharSet=CharSet.Unicode, SetLastError=true)] private static extern bool LookupPrivilegeValue(string system, string name, out long luid);
        [DllImport("advapi32.dll", SetLastError=true)] private static extern bool AdjustTokenPrivileges(SafeFileHandle token, bool disableAll, ref Privileges privileges, uint bufferSize, out Privileges previous, out uint required);
        private SafeFileHandle token;
        private bool impersonated, adjusted;
        private Privileges previous;
        public VolumePrivilege() {
            try {
                if (!OpenThreadToken(GetCurrentThread(), 0x28, true, out token)) {
                    int error=Marshal.GetLastWin32Error(); if (error!=1008) throw new Win32Exception(error);
                    if (!ImpersonateSelf(2)) throw new Win32Exception(Marshal.GetLastWin32Error());
                    impersonated=true;
                    if (!OpenThreadToken(GetCurrentThread(), 0x28, true, out token)) throw new Win32Exception(Marshal.GetLastWin32Error());
                }
                long luid;
                if (!LookupPrivilegeValue(null, "SeManageVolumePrivilege", out luid)) throw new Win32Exception(Marshal.GetLastWin32Error());
                Privileges requested=new Privileges { Count=1, Low=(uint)luid, High=(int)(luid>>32), Attributes=2 };
                uint required;
                if (!AdjustTokenPrivileges(token, false, ref requested, 16, out previous, out required)) throw new Win32Exception(Marshal.GetLastWin32Error());
                int status=Marshal.GetLastWin32Error(); if (status!=0) throw new Win32Exception(status);
                adjusted=true;
            } catch { Dispose(); throw; }
        }
        public void Dispose() {
            if (adjusted && token!=null && !token.IsClosed) { Privileges ignored; uint size; AdjustTokenPrivileges(token, false, ref previous, 16, out ignored, out size); adjusted=false; }
            if (token!=null) token.Dispose();
            if (impersonated) { RevertToSelf(); impersonated=false; }
        }
    }
    internal static class Native {
        [StructLayout(LayoutKind.Sequential)] internal struct StorageType { public uint DeviceId; public Guid Vendor; }
        // x64 CREATE_VIRTUAL_DISK_PARAMETERS.Version2, verified against the Windows SDK.
        [StructLayout(LayoutKind.Explicit, Size=128)] internal struct CreateParameters {
            [FieldOffset(0)] public uint Version;
            [FieldOffset(8)] public Guid UniqueId;
            [FieldOffset(24)] public ulong MaximumSize;
            [FieldOffset(32)] public uint BlockSize;
            [FieldOffset(36)] public uint LogicalSector;
            [FieldOffset(40)] public uint PhysicalSector;
            [FieldOffset(48)] public IntPtr ParentPath;
            [FieldOffset(56)] public IntPtr SourcePath;
            [FieldOffset(64)] public uint OpenFlags;
            [FieldOffset(68)] public StorageType ParentType;
            [FieldOffset(88)] public StorageType SourceType;
            [FieldOffset(108)] public Guid ResiliencyGuid;
        }
        [StructLayout(LayoutKind.Sequential)] internal struct Progress { public uint Status; public ulong Current; public ulong Total; }
        [StructLayout(LayoutKind.Sequential)] internal struct OpenParameters { public uint Version; public uint ReadWriteDepth; }
        [StructLayout(LayoutKind.Sequential)] internal struct AttachParameters { public uint Version; public uint Reserved; }
        internal static StorageType VhdxType { get { return new StorageType { DeviceId=3, Vendor=new Guid("EC984AEC-A0F9-47e9-901F-71415A66345B") }; } }
        internal static void Check(uint code) { if (code != 0) throw new Win32Exception((int)code); }
        [DllImport("virtdisk.dll", CharSet=CharSet.Unicode)] internal static extern uint CreateVirtualDisk(ref StorageType type, string path, uint access, IntPtr security, uint flags, uint providerFlags, IntPtr parameters, IntPtr overlapped, out SafeFileHandle handle);
        [DllImport("virtdisk.dll")] internal static extern uint GetVirtualDiskOperationProgress(SafeFileHandle handle, IntPtr overlapped, out Progress progress);
        [DllImport("virtdisk.dll", CharSet=CharSet.Unicode)] internal static extern uint OpenVirtualDisk(ref StorageType type, string path, uint access, uint flags, ref OpenParameters parameters, out SafeFileHandle handle);
        [DllImport("virtdisk.dll")] internal static extern uint AttachVirtualDisk(SafeFileHandle handle, IntPtr security, uint flags, uint providerFlags, ref AttachParameters parameters, IntPtr overlapped);
        [DllImport("virtdisk.dll")] internal static extern uint DetachVirtualDisk(SafeFileHandle handle, uint flags, uint providerFlags);
        [DllImport("virtdisk.dll", CharSet=CharSet.Unicode)] internal static extern uint GetVirtualDiskPhysicalPath(SafeFileHandle handle, ref uint bytes, StringBuilder path);
        [DllImport("virtdisk.dll")] internal static extern uint GetVirtualDiskInformation(SafeFileHandle handle, ref uint bytes, IntPtr information, out uint used);
        [DllImport("kernel32.dll", SetLastError=true)] internal static extern bool CancelIoEx(SafeFileHandle handle, IntPtr overlapped);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)] internal static extern SafeFileHandle CreateFile(string path, uint access, uint share, IntPtr security, uint disposition, uint flags, IntPtr template);
        internal static FileStream ReadDisk(string path) {
            SafeFileHandle handle=CreateFile(path, 0x80000000, 3, IntPtr.Zero, 3, 0x08000080, IntPtr.Zero);
            if (handle.IsInvalid) { int error=Marshal.GetLastWin32Error(); handle.Dispose(); throw new Win32Exception(error); }
            // Callers already buffer their reads. Managed read-ahead can issue
            // a larger request than the final sector range on a physical disk.
            try { return new FileStream(handle, FileAccess.Read, 1, false); }
            catch { handle.Dispose(); throw; }
        }
        internal static string Hex(byte[] bytes) { return BitConverter.ToString(bytes).Replace("-", "").ToLowerInvariant(); }
    }

    public sealed class CloneJob : IDisposable {
        private SafeFileHandle handle;
        private EventWaitHandle completedEvent;
        private IntPtr overlapped, parameters, source;
        private bool pending;
        public bool IsComplete { get; private set; }
        public int Percent { get; private set; }
        public void Start(string sourcePath, string outputPath, uint logicalSector, uint physicalSector) {
            if (parameters!=IntPtr.Zero || handle!=null) throw new InvalidOperationException("Clone job already started.");
            if (IntPtr.Size != 8) throw new PlatformNotSupportedException("VHDX capture requires amd64 WinPE.");
            try {
                source=Marshal.StringToHGlobalUni(sourcePath);
                parameters=Marshal.AllocHGlobal(128);
                Native.CreateParameters p=new Native.CreateParameters {
                    Version=2, UniqueId=Guid.NewGuid(), SourcePath=source,
                    LogicalSector=logicalSector, PhysicalSector=physicalSector
                };
                Marshal.StructureToPtr(p, parameters, false);
                completedEvent=new EventWaitHandle(false, EventResetMode.ManualReset);
                overlapped=Marshal.AllocHGlobal(32);
                Marshal.Copy(new byte[32], 0, overlapped, 32);
                Marshal.WriteIntPtr(overlapped, 24, completedEvent.SafeWaitHandle.DangerousGetHandle());
                Native.StorageType type=Native.VhdxType;
                // PREVENT_WRITES_TO_SOURCE_DISK takes ownership of the already
                // offline/read-only source for the duration of the native clone.
                uint status;
                using (VolumePrivilege privilege=new VolumePrivilege()) {
                    status=Native.CreateVirtualDisk(ref type, outputPath, 0, IntPtr.Zero, 2, 0, parameters, overlapped, out handle);
                }
                pending=status==997;
                if (status != 997) { Native.Check(status); IsComplete=true; Percent=100; }
            } catch { Dispose(); throw; }
        }
        public void Refresh() {
            if (IsComplete) return;
            Native.Progress p;
            Native.Check(Native.GetVirtualDiskOperationProgress(handle, overlapped, out p));
            Percent=p.Total == 0 ? 0 : (int)Math.Min(100.0, (double)p.Current/p.Total*100.0);
            if (p.Status != 997) { IsComplete=true; Native.Check(p.Status); Percent=100; }
        }
        public void Dispose() {
            if (pending && handle != null && !handle.IsInvalid && !handle.IsClosed && !IsComplete && overlapped != IntPtr.Zero) {
                // Never release native buffers or restore the source while an
                // asynchronous clone can still be reading it, including Ctrl+C.
                Native.CancelIoEx(handle, overlapped);
                completedEvent.WaitOne();
                IsComplete=true;
            }
            if (handle != null) handle.Dispose();
            if (overlapped != IntPtr.Zero) { Marshal.FreeHGlobal(overlapped); overlapped=IntPtr.Zero; }
            if (parameters != IntPtr.Zero) { Marshal.FreeHGlobal(parameters); parameters=IntPtr.Zero; }
            if (source != IntPtr.Zero) { Marshal.FreeHGlobal(source); source=IntPtr.Zero; }
            if (completedEvent != null) completedEvent.Dispose();
        }
    }

    public sealed class ReadbackJob : IDisposable {
        private Thread worker;
        private volatile bool cancel, complete;
        private long verifiedBytes;
        private Exception failure;
        private string sourcePath, imagePath;
        private long length;
        private uint sector;
        private AllocatedRange[] preservation;
        public bool IsComplete { get { return complete; } }
        public long VerifiedBytes { get { return Interlocked.Read(ref verifiedBytes); } }
        public string SourceSha256 { get; private set; }
        public string ImageSha256 { get; private set; }
        public void Start(string source, string image, long size, uint logicalSector) {
            StartReadback(source, image, size, logicalSector, null);
        }
        public void StartSparse(string source, string image, long size, uint logicalSector, AllocatedRange[] ranges) {
            SparseWriter.PayloadBytes(size, logicalSector, ranges);
            StartReadback(source, image, size, logicalSector, (AllocatedRange[])ranges.Clone());
        }
        private void StartReadback(string source, string image, long size, uint logicalSector, AllocatedRange[] ranges) {
            if (worker!=null) throw new InvalidOperationException("Read-back job already started.");
            sourcePath=source; imagePath=image; length=size; sector=logicalSector;
            preservation=ranges;
            worker=new Thread(Run); worker.IsBackground=true; worker.Start();
        }
        public void CheckResult() {
            if (!complete) throw new InvalidOperationException("Read-back is incomplete.");
            if (failure != null) throw new IOException("VHDX read-back failed: "+failure.Message, failure);
        }
        private static void ReadExact(Stream stream, byte[] bytes, int count) {
            int offset=0;
            while (offset<count) { int n=stream.Read(bytes, offset, count-offset); if (n==0) throw new EndOfStreamException("Disk read was shorter than the reviewed disk size."); offset+=n; }
        }
        private void Run() {
            SafeFileHandle handle=null;
            bool attached=false;
            try {
                Native.StorageType type=Native.VhdxType;
                Native.OpenParameters open=new Native.OpenParameters { Version=1, ReadWriteDepth=0 };
                // GET_INFO | ATTACH_RO | DETACH; no write access is requested.
                Native.Check(Native.OpenVirtualDisk(ref type, imagePath, 0xD0000, 0, ref open, out handle));
                IntPtr info=Marshal.AllocHGlobal(32);
                try {
                    Marshal.Copy(new byte[32], 0, info, 32); Marshal.WriteInt32(info, 1);
                    uint size=32, used;
                    Native.Check(Native.GetVirtualDiskInformation(handle, ref size, info, out used));
                    if (Marshal.ReadInt64(info, 8)!=length || (uint)Marshal.ReadInt32(info, 28)!=sector)
                        throw new IOException("VHDX logical size/sector geometry differs from the selected source.");
                } finally { Marshal.FreeHGlobal(info); }
                Native.AttachParameters attach=new Native.AttachParameters { Version=1 };
                using (VolumePrivilege privilege=new VolumePrivilege()) {
                    Native.Check(Native.AttachVirtualDisk(handle, IntPtr.Zero, 3, 0, ref attach, IntPtr.Zero));
                }
                attached=true; // READ_ONLY | NO_DRIVE_LETTER, never a writable mount.
                StringBuilder path=new StringBuilder(1024); uint pathBytes=2048;
                Native.Check(Native.GetVirtualDiskPhysicalPath(handle, ref pathBytes, path));
                using (FileStream a=Native.ReadDisk(sourcePath))
                using (FileStream b=Native.ReadDisk(path.ToString()))
                using (SHA256 sourceHash=SHA256.Create())
                using (SHA256 imageHash=SHA256.Create()) {
                    byte[] left=new byte[4*1024*1024], right=new byte[left.Length];
                    long position=0;
                    int rangeIndex=0;
                    while (position<length) {
                        if (cancel) throw new OperationCanceledException("Read-back cancelled.");
                        int count=(int)Math.Min(left.Length, length-position);
                        if (preservation == null) ReadExact(a, left, count);
                        else {
                            Array.Clear(left, 0, count);
                            long end = position + count;
                            while (rangeIndex < preservation.Length && preservation[rangeIndex].Offset < end) {
                                AllocatedRange range = preservation[rangeIndex];
                                long start = Math.Max(position, range.Offset);
                                long rangeEnd = range.Offset + range.Length;
                                a.Position = start;
                                SparseWriter.ReadExact(a, left, (int)(start - position), (int)(Math.Min(end, rangeEnd) - start));
                                if (rangeEnd > end) break;
                                rangeIndex++;
                            }
                        }
                        ReadExact(b, right, count);
                        // Compare eight bytes at a time; fall back to the byte loop
                        // only to locate the first differing byte for the error.
                        int words=count&~7, mismatch=-1;
                        for (int i=0;i<words;i+=8) if (BitConverter.ToInt64(left,i)!=BitConverter.ToInt64(right,i)) { mismatch=i; break; }
                        if (mismatch<0) mismatch=words;
                        for (int i=mismatch;i<count;i++) if (left[i]!=right[i]) throw new IOException("Logical disk mismatch at byte "+(position+i)+".");
                        sourceHash.TransformBlock(left, 0, count, left, 0);
                        imageHash.TransformBlock(right, 0, count, right, 0);
                        position+=count; Interlocked.Exchange(ref verifiedBytes, position);
                    }
                    sourceHash.TransformFinalBlock(new byte[0], 0, 0); imageHash.TransformFinalBlock(new byte[0], 0, 0);
                    SourceSha256=Native.Hex(sourceHash.Hash); ImageSha256=Native.Hex(imageHash.Hash);
                }
            } catch (Exception ex) { failure=ex; }
            finally {
                try {
                    if (attached) using (VolumePrivilege privilege=new VolumePrivilege()) {
                        uint status=Native.DetachVirtualDisk(handle, 0, 0);
                        if (status!=0) failure=new Win32Exception((int)status, "Read-only VHDX detach failed.");
                    }
                } catch (Exception ex) { failure=ex; }
                finally { if (handle!=null) handle.Dispose(); complete=true; }
            }
        }
        public void Dispose() { cancel=true; if (worker!=null) worker.Join(); }
    }
}
