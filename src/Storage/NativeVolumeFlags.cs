// Copyright contributors. SPDX-License-Identifier: GPL-3.0-or-later
using System;
using System.Runtime.InteropServices;
namespace Prime {
    public static class NativeVolumeFlags {
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        public static extern bool GetVolumeInformationW(string root,
            IntPtr volumeName, uint volumeNameSize, out uint serial,
            out uint maximumComponent, out uint flags,
            IntPtr fileSystemName, uint fileSystemNameSize);
    }
}
