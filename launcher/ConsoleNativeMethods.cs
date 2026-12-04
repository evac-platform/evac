// Copyright contributors. SPDX-License-Identifier: GPL-3.0-or-later
// Console window helpers for the recovery launcher. The launcher uses a prebuilt
// DLL of this file only when launcher/native/Prime.Launcher.Console.dll.manifest
// matches the DLL and this source; otherwise it compiles this file in memory.
using System;
using System.Runtime.InteropServices;
namespace Prime {
    public static class ConsoleNativeMethods {
        [DllImport("kernel32.dll")]
        public static extern IntPtr GetConsoleWindow();

        [DllImport("user32.dll")]
        public static extern bool ShowWindow(IntPtr windowHandle, int command);

        [StructLayout(LayoutKind.Sequential)]
        private struct Coord {
            public short X, Y;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct ConsoleRect {
            public short Left, Top, Right, Bottom;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct ScreenBufferInfo {
            public uint Size;
            public Coord BufferSize, Cursor;
            public ushort Attributes;
            public ConsoleRect Window;
            public Coord MaximumWindowSize;
            public ushort PopupAttributes;
            [MarshalAs(UnmanagedType.Bool)]
            public bool FullscreenSupported;
            [MarshalAs(UnmanagedType.ByValArray, SizeConst = 16)]
            public uint[] ColorTable;
        }

        [DllImport("kernel32.dll")]
        private static extern IntPtr GetStdHandle(int standardHandle);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool GetConsoleScreenBufferInfoEx(IntPtr output, ref ScreenBufferInfo info);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool SetConsoleScreenBufferInfoEx(IntPtr output, ref ScreenBufferInfo info);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool SetConsoleWindowInfo(IntPtr output, bool absolute, ref ConsoleRect window);

        // The console cell renderer uses the Yellow slot. Scope the custom
        // color to the current console and let the caller restore the slot.
        public static bool TrySetYellow(uint colorRef, out uint previous) {
            previous = 0;
            var output = GetStdHandle(-11); // STD_OUTPUT_HANDLE
            if (output == IntPtr.Zero || output == new IntPtr(-1)) return false;

            var info = new ScreenBufferInfo();
            info.Size = (uint)Marshal.SizeOf(typeof(ScreenBufferInfo));
            if (!GetConsoleScreenBufferInfoEx(output, ref info)) return false;
            int slot = (int)ConsoleColor.Yellow;
            previous = info.ColorTable[slot];
            if (previous == colorRef) return true;

            var viewport = info.Window;
            info.ColorTable[slot] = colorRef;
            if (!SetConsoleScreenBufferInfoEx(output, ref info)) return false;
            // Some classic hosts resize their viewport by one cell when
            // setting extended buffer info; keep the previous viewport.
            SetConsoleWindowInfo(output, true, ref viewport);
            return true;
        }

    }
}
