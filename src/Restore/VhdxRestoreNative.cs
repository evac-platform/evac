// Copyright contributors. SPDX-License-Identifier: GPL-3.0-or-later
using System;
using System.IO;
using System.Collections.Concurrent;
using System.Text;
using System.Threading;
using System.Security.Cryptography;
using System.Runtime.InteropServices;
using System.ComponentModel;
using Microsoft.Win32.SafeHandles;
namespace Prime.VhdxRestore {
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
    public static class Device {
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)] private static extern SafeFileHandle CreateFile(string path,uint access,uint share,IntPtr security,uint creation,uint flags,IntPtr template);
        [DllImport("kernel32.dll", SetLastError=true)] private static extern bool DeviceIoControl(SafeFileHandle h,uint code,IntPtr input,int inputLength,byte[] output,int outputLength,out int returned,IntPtr overlapped);
        private static byte[] Query(FileStream stream,uint code,int length) {
            byte[] result=new byte[length]; int returned;
            if(!DeviceIoControl(stream.SafeFileHandle,code,IntPtr.Zero,0,result,length,out returned,IntPtr.Zero) || returned<length) throw new Win32Exception(Marshal.GetLastWin32Error(),"Disk geometry or state could not be established.");
            return result;
        }
        public static long Length(FileStream stream) {return BitConverter.ToInt64(Query(stream,0x7405c,8),0);}
        public static int Sector(FileStream stream) {return BitConverter.ToInt32(Query(stream,0x700a0,32),20);}
        public static int Number(FileStream stream) {return checked((int)BitConverter.ToUInt32(Query(stream,0x2d1080,12),4));}
        public static FileStream OpenTarget(int number,long length,int sector) {
            if(number<0 || length<3145728 || (sector!=512 && sector!=4096) || length%sector!=0) throw new ArgumentException("Invalid reviewed geometry.");
            SafeFileHandle h=CreateFile(@"\\.\PhysicalDrive"+number,0xc0000000,3,IntPtr.Zero,3,0x80000080,IntPtr.Zero);
            if(h.IsInvalid){int error=Marshal.GetLastWin32Error();h.Dispose();throw new Win32Exception(error);}
            FileStream result=null;
            try {
                result=new FileStream(h,FileAccess.ReadWrite,1,false);
                ulong attributes=BitConverter.ToUInt64(Query(result,0x700f0,16),8);
                if((attributes&1)==0 || (attributes&2)!=0 || Length(result)!=length || Sector(result)!=sector || Number(result)!=number) throw new IOException("Opened target is not the reviewed offline writable disk.");
                return result;
            } catch {if(result!=null)result.Dispose();else h.Dispose();throw;}
        }
        internal static FileStream Read(string path) {
            SafeFileHandle h=CreateFile(path,0x80000000,3,IntPtr.Zero,3,0x80,IntPtr.Zero);
            if(h.IsInvalid){int error=Marshal.GetLastWin32Error();h.Dispose();throw new Win32Exception(error);}
            try{return new FileStream(h,FileAccess.Read,1,false);}catch{h.Dispose();throw;}
        }
    }
    public sealed class Image : IDisposable {
        [StructLayout(LayoutKind.Sequential)] private struct StorageType {public uint Device;public Guid Vendor;}
        [StructLayout(LayoutKind.Sequential)] private struct OpenParameters {public uint Version,Depth;}
        [StructLayout(LayoutKind.Sequential)] private struct AttachParameters {public uint Version,Reserved;}
        [DllImport("virtdisk.dll",CharSet=CharSet.Unicode)] private static extern uint OpenVirtualDisk(ref StorageType type,string path,uint access,uint flags,ref OpenParameters parameters,out SafeFileHandle handle);
        [DllImport("virtdisk.dll")] private static extern uint GetVirtualDiskInformation(SafeFileHandle handle,ref uint bytes,IntPtr info,out uint used);
        [DllImport("virtdisk.dll")] private static extern uint AttachVirtualDisk(SafeFileHandle handle,IntPtr security,uint flags,uint providerFlags,ref AttachParameters parameters,IntPtr overlapped);
        [DllImport("virtdisk.dll")] private static extern uint DetachVirtualDisk(SafeFileHandle handle,uint flags,uint providerFlags);
        [DllImport("virtdisk.dll",CharSet=CharSet.Unicode)] private static extern uint GetVirtualDiskPhysicalPath(SafeFileHandle handle,ref uint size,StringBuilder path);
        private SafeFileHandle handle;
        private bool attached;
        private FileStream custody;
        public FileStream Data {get; private set;}
        public long SizeBytes {get; private set;}
        public int LogicalSectorSize {get; private set;}
        public int DiskNumber {get; private set;}
        public string PartitionStyle {get; private set;}
        public string DiskGuid {get; private set;}
        private static void Check(uint error){if(error!=0)throw new Win32Exception((int)error);}
        private byte[] Info(int version) {
            IntPtr memory=Marshal.AllocHGlobal(32);
            try {Marshal.Copy(new byte[32],0,memory,32);Marshal.WriteInt32(memory,version);uint length=32,used;Check(GetVirtualDiskInformation(handle,ref length,memory,out used));byte[] bytes=new byte[32];Marshal.Copy(memory,bytes,0,32);return bytes;}
            finally{Marshal.FreeHGlobal(memory);}
        }
        public Image(string path) {
            try {
                custody=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.Read);
                StorageType type=new StorageType{Device=3,Vendor=new Guid("EC984AEC-A0F9-47e9-901F-71415A66345B")};
                OpenParameters open=new OpenParameters{Version=1,Depth=0};
                Check(OpenVirtualDisk(ref type,path,0xd0000,0,ref open,out handle));
                uint subtype=BitConverter.ToUInt32(Info(7),8);
                if(subtype!=2 && subtype!=3)throw new IOException("Only standalone fixed or dynamic VHDX images are supported; differencing images are refused.");
                byte[] size=Info(1);SizeBytes=checked((long)BitConverter.ToUInt64(size,8));LogicalSectorSize=checked((int)BitConverter.ToUInt32(size,28));
                if(SizeBytes<3145728 || (LogicalSectorSize!=512 && LogicalSectorSize!=4096) || SizeBytes%LogicalSectorSize!=0)throw new IOException("Unsupported source geometry.");
                AttachParameters attach=new AttachParameters{Version=1};
                // READ_ONLY | NO_DRIVE_LETTER. The WinPE process must hold the
                // volume-management privilege; failure is fatal, never a RW retry.
                using(VolumePrivilege privilege=new VolumePrivilege()){Check(AttachVirtualDisk(handle,IntPtr.Zero,3,0,ref attach,IntPtr.Zero));}attached=true;
                uint pathBytes=2048;StringBuilder physical=new StringBuilder(1024);Check(GetVirtualDiskPhysicalPath(handle,ref pathBytes,physical));
                Data=Device.Read(physical.ToString());DiskNumber=Device.Number(Data);
                if(Device.Length(Data)!=SizeBytes || Device.Sector(Data)!=LogicalSectorSize)throw new IOException("Attached source geometry mismatch.");
                byte[] first=new byte[LogicalSectorSize*2];CopyJob.ReadExact(Data,first,first.Length);
                if(first[510]!=0x55 || first[511]!=0xaa)throw new IOException("Source has no supported partition table.");
                if(Encoding.ASCII.GetString(first,LogicalSectorSize,8)=="EFI PART"){
                    PartitionStyle="GPT";byte[] id=new byte[16];Array.Copy(first,LogicalSectorSize+56,id,0,16);DiskGuid=new Guid(id).ToString();
                }else{PartitionStyle="MBR";DiskGuid="";}
                Data.Position=0;
            }catch{Dispose();throw;}
        }
        public void Dispose(){if(Data!=null){Data.Dispose();Data=null;}if(attached && handle!=null){CheckDetach();}if(handle!=null){handle.Dispose();handle=null;}if(custody!=null){custody.Dispose();custody=null;}}
        private void CheckDetach(){uint result=DetachVirtualDisk(handle,0,0);attached=false;if(result!=0){if(handle!=null){handle.Dispose();handle=null;}if(custody!=null){custody.Dispose();custody=null;}throw new Win32Exception((int)result,"The read-only source attachment could not be detached.");}}
    }
    // Stream-based copy core: tests exercise real bytes without opening disks.
    public sealed class CopyJob : IDisposable {
        private Thread worker;
        private volatile bool cancel,complete;
        private volatile string stage="Pending";
        private long bytes,total;
        private Exception failure;
        private Stream source,target;
        private string expected;
        // Explicit per-job sizing; parameterless callers retain 1 MiB requests.
        public int WriteRequestMiB {get; private set;}
        public int VerificationRequestMiB {get; private set;}
        public CopyJob() : this(1,1) {}
        public CopyJob(int writeRequestMiB,int verificationRequestMiB) {
            ValidateRequestSize(writeRequestMiB);ValidateRequestSize(verificationRequestMiB);
            WriteRequestMiB=writeRequestMiB;VerificationRequestMiB=verificationRequestMiB;
        }
        private static void ValidateRequestSize(int size) {
            if(size!=1 && size!=4 && size!=8)throw new ArgumentOutOfRangeException("size","Request size must be 1, 4 or 8 MiB.");
        }
        public bool Complete {get{return complete;}}
        public string Stage {get{return stage;}}
        public long CompletedBytes {get{return Interlocked.Read(ref bytes);}}
        public long TotalBytes {get{return Interlocked.Read(ref total);}}
        public string VerifiedSha256 {get;private set;}
        public void Start(Stream input,Stream output,long length,string expectedSha256){
            if(worker!=null || object.ReferenceEquals(input,output) || input==null || output==null || !input.CanRead || !input.CanSeek || !output.CanRead || !output.CanWrite || !output.CanSeek || length<3145728 || length%512!=0 || expectedSha256==null || !System.Text.RegularExpressions.Regex.IsMatch(expectedSha256,"^[a-f0-9]{64}$"))throw new ArgumentException("Invalid restore stream contract.");
            source=input;target=output;total=length;expected=expectedSha256;
            worker=new Thread(Run);worker.IsBackground=true;worker.Start();
        }
        internal static void ReadExact(Stream stream,byte[] buffer,int count){int offset=0;while(offset<count){int read=stream.Read(buffer,offset,count-offset);if(read==0)throw new EndOfStreamException("Short logical disk read.");offset+=read;}}
        private void CheckCancel(){if(cancel)throw new OperationCanceledException("Restore cancelled; destination is incomplete and must remain offline.");}
        private void FlushTarget(){FileStream disk=target as FileStream;if(disk!=null)disk.Flush(true);else target.Flush();}
        private static string Hex(byte[] bytes){return BitConverter.ToString(bytes).Replace("-","").ToLowerInvariant();}
        private const int BootPrefixSize=1024*1024,PipelineByteBudget=16*1024*1024;
        // At most five buffers (the original default), including producer and
        // consumer ownership, within 16 MiB per phase. Prefix + invalidation
        // buffers add a fixed 2 MiB; phases never allocate pools concurrently.
        private sealed class Block{public byte[] Data;public int Count;public long Position;}
        // Only the producer reads the input and only the consumer uses blocks
        // after enqueue. The write phase hashes on the producer; read-back hashes
        // on the consumer so SHA-256 can overlap the next destination read.
        private void Pump(Stream input,int requestMiB,HashAlgorithm producerHash,Action<byte[],int,long> consume){
            int blockSize=requestMiB*1024*1024;
            int bufferCount=Math.Min(5,PipelineByteBudget/blockSize);
            Exception readFailure=null;
            using(BlockingCollection<Block> full=new BlockingCollection<Block>(bufferCount-1))
            using(BlockingCollection<byte[]> free=new BlockingCollection<byte[]>())
            using(CancellationTokenSource stop=new CancellationTokenSource()){
                for(int i=0;i<bufferCount;i++)free.Add(new byte[blockSize]);
                Thread reader=new Thread(delegate(){
                    try{
                        long position=0;
                        while(position<total){
                            CheckCancel();
                            byte[] buffer=free.Take(stop.Token);
                            int count=(int)Math.Min(blockSize,total-position);
                            ReadExact(input,buffer,count);
                            if(producerHash!=null)producerHash.TransformBlock(buffer,0,count,buffer,0);
                            Block block=new Block();block.Data=buffer;block.Count=count;block.Position=position;
                            full.Add(block,stop.Token);
                            position+=count;
                        }
                    }catch(OperationCanceledException error){if(!stop.IsCancellationRequested)readFailure=error;}
                    catch(Exception error){readFailure=error;}
                    finally{full.CompleteAdding();}
                });
                reader.IsBackground=true;reader.Start();
                try{
                    foreach(Block block in full.GetConsumingEnumerable()){
                        CheckCancel();
                        consume(block.Data,block.Count,block.Position);
                        free.Add(block.Data);
                    }
                    reader.Join();
                    if(readFailure!=null)throw readFailure;
                }catch{stop.Cancel();reader.Join();throw;}
            }
        }
        private void Run(){try{
            byte[] prefix=new byte[BootPrefixSize];
            source.Position=0;target.Position=0;stage="Writing";CheckCancel();
            // Invalidate primary boot/table metadata first. Commit the original
            // prefix only after the entire held source logical digest matches.
            target.Write(new byte[prefix.Length],0,prefix.Length);FlushTarget();
            using(SHA256 hash=SHA256.Create()){
                Pump(source,WriteRequestMiB,hash,delegate(byte[] data,int count,long position){
                    int held=position==0?BootPrefixSize:0;
                    if(held!=0)Array.Copy(data,prefix,held);
                    if(count>held){target.Position=position+held;target.Write(data,held,count-held);}
                    Interlocked.Exchange(ref bytes,position+count);
                });
                hash.TransformFinalBlock(new byte[0],0,0);
                if(Hex(hash.Hash)!=expected)throw new IOException("Source logical digest differs from the verified capture manifest; boot metadata was not committed.");
            }
            CheckCancel();FlushTarget();target.Position=0;target.Write(prefix,0,prefix.Length);FlushTarget();
            stage="Verifying";Interlocked.Exchange(ref bytes,0);target.Position=0;
            using(SHA256 hash=SHA256.Create()){
                Pump(target,VerificationRequestMiB,null,delegate(byte[] data,int count,long position){
                    hash.TransformBlock(data,0,count,data,0);
                    Interlocked.Exchange(ref bytes,position+count);
                });
                CheckCancel();
                hash.TransformFinalBlock(new byte[0],0,0);VerifiedSha256=Hex(hash.Hash);
                if(VerifiedSha256!=expected)throw new IOException("Destination logical read-back mismatch; disk must remain offline.");
            }
            stage="Verified";
        }catch(Exception error){failure=error;stage=error is OperationCanceledException?"Cancelled":"Failed";}finally{complete=true;}}
        public void CheckResult(){if(!complete)throw new InvalidOperationException("Restore is not complete.");if(failure!=null)throw new IOException(failure.Message,failure);}
        public void Cancel(){cancel=true;}
        public void Dispose(){cancel=true;if(worker!=null)worker.Join();}
    }
}
