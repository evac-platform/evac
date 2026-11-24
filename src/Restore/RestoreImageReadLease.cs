using System;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace Recovery.Restore {
    // Holds ordinary writers/deleters out between verification and application.
    // This is attempt-local custody, never persisted verification authority.
    public sealed class ImageReadLease : IDisposable {
        [StructLayout(LayoutKind.Sequential)]
        private struct FileInformation {
            public uint Attributes;
            public System.Runtime.InteropServices.ComTypes.FILETIME Creation;
            public System.Runtime.InteropServices.ComTypes.FILETIME Access;
            public System.Runtime.InteropServices.ComTypes.FILETIME Write;
            public uint Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
        }
        [DllImport("kernel32.dll", SetLastError=true)]
        private static extern bool GetFileInformationByHandle(SafeFileHandle handle, out FileInformation information);
        private FileStream stream;
        private readonly string path;
        private FileInformation original;

        public ImageReadLease(string path) {
            this.path = Path.GetFullPath(path);
            stream = new FileStream(this.path, FileMode.Open, FileAccess.Read, FileShare.Read);
            try {
                if (!GetFileInformationByHandle(stream.SafeFileHandle, out original) ||
                    (original.IndexHigh == 0 && original.IndexLow == 0))
                    throw new IOException("Stable image file identity is unavailable.");
            } catch { Dispose(); throw; }
        }
        private static bool Same(FileInformation a, FileInformation b) {
            return a.Volume == b.Volume && a.IndexHigh == b.IndexHigh && a.IndexLow == b.IndexLow &&
                a.SizeHigh == b.SizeHigh && a.SizeLow == b.SizeLow &&
                a.Creation.dwHighDateTime == b.Creation.dwHighDateTime && a.Creation.dwLowDateTime == b.Creation.dwLowDateTime &&
                a.Write.dwHighDateTime == b.Write.dwHighDateTime && a.Write.dwLowDateTime == b.Write.dwLowDateTime;
        }
        public bool IsCurrent() {
            try {
                if (stream == null || stream.SafeFileHandle.IsClosed || stream.SafeFileHandle.IsInvalid) return false;
                FileInformation held, current;
                if (!GetFileInformationByHandle(stream.SafeFileHandle, out held) || !Same(original, held)) return false;
                // Reopen the current path: a saved pathname/date cannot prove
                // that a reconnected drive still resolves to the held file.
                using (FileStream check = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read)) {
                    return GetFileInformationByHandle(check.SafeFileHandle, out current) && Same(original, current);
                }
            } catch { return false; }
        }
        public void Dispose() { if (stream != null) { stream.Dispose(); stream = null; } }
    }
}
