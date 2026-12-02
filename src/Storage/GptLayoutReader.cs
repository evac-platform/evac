// Copyright contributors. SPDX-License-Identifier: GPL-3.0-or-later
// Original interop declarations for the documented Windows API; no SDK code
// or dependency is bundled. See docs/gpt-layout-inspection.md for ABI sources.
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
namespace Prime {
    public static class GptLayoutReaderV1 {
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)]
        private static extern SafeFileHandle CreateFileW(string name, uint access,
            uint sharing, IntPtr security, uint disposition, uint flags, IntPtr template);
        [DllImport("kernel32.dll", ExactSpelling=true, SetLastError=true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool DeviceIoControl(SafeFileHandle handle, uint code,
            IntPtr input, uint inputBytes, [Out] byte[] output, uint outputBytes,
            out uint returned, IntPtr overlapped);
        public static byte[] ReadLayout(int diskNumber) {
            if (diskNumber < 0) throw new ArgumentOutOfRangeException("diskNumber");
            // GENERIC_READ only, FILE_SHARE_READ | FILE_SHARE_WRITE, OPEN_EXISTING.
            // There is no write access, caller-selected IOCTL, input buffer or
            // layout-setting API in this interop surface.
            using (SafeFileHandle handle = CreateFileW(@"\\.\PhysicalDrive" + diskNumber,
                0x80000000u, 3u, IntPtr.Zero, 3u, 0u, IntPtr.Zero)) {
                if (handle.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error());
                for (int length = 65536; length <= 1048576; length *= 2) {
                    byte[] buffer = new byte[length];
                    uint returned;
                    // CTL_CODE(FILE_DEVICE_DISK, 0x0014, METHOD_BUFFERED, FILE_ANY_ACCESS)
                    if (DeviceIoControl(handle, 0x00070050u, IntPtr.Zero, 0u,
                        buffer, (uint)buffer.Length, out returned, IntPtr.Zero)) {
                        if (returned < 48 || returned > buffer.Length)
                            throw new InvalidOperationException("Invalid native layout response length.");
                        Array.Resize(ref buffer, (int)returned);
                        return buffer;
                    }
                    int error = Marshal.GetLastWin32Error();
                    if (error != 122 && error != 234) throw new Win32Exception(error);
                }
                throw new InvalidOperationException("Native disk layout exceeds the 1 MiB query limit.");
            }
        }
    }
}
