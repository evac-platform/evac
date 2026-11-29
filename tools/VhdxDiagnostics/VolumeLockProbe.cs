// Copyright contributors. SPDX-License-Identifier: GPL-3.0-or-later
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace Evac.Diagnostics {
    // A lock is held until Release/Dispose. No forced dismount is issued.
    public sealed class VolumeLockProbe : IDisposable {
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        private static extern SafeFileHandle CreateFile(string path, uint access, uint share,
            IntPtr security, uint disposition, uint flags, IntPtr template);
        [DllImport("kernel32.dll", SetLastError=true)]
        private static extern bool DeviceIoControl(SafeFileHandle handle, uint code,
            IntPtr input, uint inputBytes, IntPtr output, uint outputBytes,
            out uint returned, IntPtr overlapped);
        private SafeFileHandle handle;
        private bool locked;
        public void Acquire(string path) {
            Guid id;
            const string prefix = @"\\?\Volume";
            string volume = (path ?? "").TrimEnd('\\');
            if (!volume.StartsWith(prefix, StringComparison.OrdinalIgnoreCase) ||
                !Guid.TryParseExact(volume.Substring(prefix.Length), "B", out id))
                throw new ArgumentException("An exact discovered volume GUID path is required.");
            if (handle != null) throw new InvalidOperationException("Probe already used.");
            handle = CreateFile(volume, 0xC0000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero);
            if (handle.IsInvalid) {
                int error = Marshal.GetLastWin32Error(); Dispose();
                throw new Win32Exception(error, "Opening selected volume for lock probe failed.");
            }
            uint returned;
            if (!DeviceIoControl(handle, 0x00090018, IntPtr.Zero, 0, IntPtr.Zero, 0, out returned, IntPtr.Zero)) {
                int error = Marshal.GetLastWin32Error(); Dispose();
                throw new Win32Exception(error, "FSCTL_LOCK_VOLUME failed.");
            }
            locked = true;
        }
        public void Release() {
            int error = 0;
            try {
                if (locked && handle != null && !handle.IsClosed) {
                    uint returned;
                    if (!DeviceIoControl(handle, 0x0009001C, IntPtr.Zero, 0, IntPtr.Zero, 0, out returned, IntPtr.Zero))
                        error = Marshal.GetLastWin32Error();
                }
            } finally {
                locked = false;
                if (handle != null) { handle.Dispose(); handle = null; }
            }
            if (error != 0) throw new Win32Exception(error, "Explicit volume unlock failed; handle was closed.");
        }
        public void Dispose() { Release(); }
    }
}
