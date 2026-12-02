// Copyright contributors. SPDX-License-Identifier: GPL-3.0-or-later
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
namespace Evac.HostBroker {
    // Pin the actual entry without traversing a link; do not grant delete sharing.
    public sealed class EntryGuard : IDisposable {
        [StructLayout(LayoutKind.Sequential)] private struct Information {
            public uint Attributes;
            public System.Runtime.InteropServices.ComTypes.FILETIME Creation,Access,Write;
            public uint Volume,SizeHigh,SizeLow,Links,IndexHigh,IndexLow;
        }
        [DllImport("kernel32.dll",CharSet=CharSet.Unicode,SetLastError=true)] private static extern SafeFileHandle CreateFile(string path,uint access,uint share,IntPtr security,uint creation,uint flags,IntPtr template);
        [DllImport("kernel32.dll",SetLastError=true)] private static extern bool GetFileInformationByHandle(SafeFileHandle handle,out Information info);
        private SafeFileHandle handle;
        public EntryGuard(string path,bool directory) {
            handle=CreateFile(path,0x80000000,3,IntPtr.Zero,3,0x02200000,IntPtr.Zero);
            try {
                if(handle.IsInvalid)throw new Win32Exception(Marshal.GetLastWin32Error());
                Information info;
                if(!GetFileInformationByHandle(handle,out info))throw new Win32Exception(Marshal.GetLastWin32Error());
                if((info.Attributes&0x400)!=0)throw new InvalidOperationException("Broker paths cannot be reparse points.");
                if(((info.Attributes&0x10)!=0)!=directory)throw new InvalidOperationException("Broker entry type changed.");
                if(!directory && info.Links!=1)throw new InvalidOperationException("Broker files cannot have additional hard links.");
            } catch {Dispose();throw;}
        }
        public void Dispose(){if(handle!=null){handle.Dispose();handle=null;}}
    }
}
