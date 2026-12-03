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
    }
}
