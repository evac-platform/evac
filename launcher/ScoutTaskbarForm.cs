// Copyright contributors. SPDX-License-Identifier: GPL-3.0-or-later
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;

namespace Prime {
    public sealed class ScoutTaskbarForm : Form {
        private const uint GetWorkArea = 0x0030, SetWorkArea = 0x002F, SendChange = 0x0002;
        private const int ToolWindow = 0x0080;
        private readonly bool reserveDesktop, preview;
        private readonly Timer timer = new Timer { Interval = 600 };
        private NativeRect original, reserved;
        private bool ownsArea;
        private readonly FullscreenVisibility fullscreen = new FullscreenVisibility();
        // Fit the already-visible console before Prime draws its first menu.
        public IntPtr ScoutConsole { get; set; }
        private Rectangle screen;
        public event EventHandler TaskWindowsChanged;

        [StructLayout(LayoutKind.Sequential)]
        internal struct NativeRect {
            public int Left, Top, Right, Bottom;
            public Rectangle Bounds { get { return Rectangle.FromLTRB(Left, Top, Right, Bottom); } }
            public static NativeRect From(Rectangle r) {
                return new NativeRect { Left = r.Left, Top = r.Top, Right = r.Right, Bottom = r.Bottom };
            }
        }

        public sealed class TaskWindow {
            public IntPtr Handle { get; private set; }
            public string Caption { get; private set; }
            public TaskWindow(IntPtr handle, string caption) { Handle = handle; Caption = caption; }
        }

        private delegate bool EnumWindowCallback(IntPtr window, IntPtr state);
        [StructLayout(LayoutKind.Sequential)]
        internal struct WindowInfo {
            public uint Size;
            public NativeRect Window, Client;
            public uint Style, ExtendedStyle, Status, BorderX, BorderY;
            public ushort Atom, Version;
        }
        [DllImport("user32.dll")] private static extern bool GetWindowInfo(IntPtr window, ref WindowInfo info);
        [DllImport("user32.dll")] private static extern bool IsZoomed(IntPtr window);
        [DllImport("user32.dll")] private static extern bool ShowWindow(IntPtr window, int command);
        [DllImport("user32.dll")] private static extern bool SetWindowPos(IntPtr window, IntPtr after,
            int x, int y, int width, int height, uint flags);
        [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowCallback callback, IntPtr state);
        [DllImport("user32.dll")] private static extern bool IsWindow(IntPtr window);
        [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr window);
        [DllImport("user32.dll")] private static extern bool IsIconic(IntPtr window);
        [DllImport("user32.dll")] private static extern IntPtr GetWindow(IntPtr window, uint command);
        [DllImport("user32.dll", EntryPoint="GetWindowLongW")] private static extern int GetExtendedStyle(IntPtr window, int index);
        [DllImport("user32.dll", CharSet=CharSet.Unicode)] private static extern int GetWindowText(IntPtr window, StringBuilder text, int max);
        [DllImport("user32.dll")] private static extern bool ShowWindowAsync(IntPtr window, int command);
        [DllImport("user32.dll")] private static extern bool SetForegroundWindow(IntPtr window);
        [DllImport("user32.dll")] private static extern IntPtr GetShellWindow();
        [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll", EntryPoint="SystemParametersInfoW", SetLastError=true)]
        private static extern bool SystemParametersInfo(uint action, uint param, ref NativeRect rect, uint flags);

        public ScoutTaskbarForm(bool reserveDesktop, bool preview) {
            this.reserveDesktop = reserveDesktop;
            this.preview = preview;
            Text = "EVAC Scout taskbar";
            FormBorderStyle = FormBorderStyle.None;
            StartPosition = FormStartPosition.Manual;
            ShowInTaskbar = false;
            TopMost = true;
            AutoScaleMode = AutoScaleMode.None;
            timer.Tick += delegate {
                if (ownsArea) {
                    UpdateFullscreenVisibility();
                    FitMaximizedWindows();
                }
                if (TaskWindowsChanged != null) TaskWindowsChanged(this, EventArgs.Empty);
            };
        }

        protected override bool ShowWithoutActivation { get { return true; } }

        protected override CreateParams CreateParams {
            get {
                CreateParams parameters = base.CreateParams;
                // WinForms' no-activation show hint is not sufficient during
                // WinPE startup. The dock is never a keyboard target; its
                // Start popup can still activate when explicitly opened.
                parameters.ExStyle |= 0x08000000; // WS_EX_NOACTIVATE
                return parameters;
            }
        }

        protected override void WndProc(ref Message message) {
            if (message.Msg == 0x0021) { // WM_MOUSEACTIVATE
                message.Result = new IntPtr(3); // MA_NOACTIVATE; deliver the click
                return;
            }
            base.WndProc(ref message);
        }

        public static Rectangle BarBounds(Rectangle bounds, int height) {
            height = Math.Max(1, Math.Min(bounds.Height, height));
            return new Rectangle(bounds.Left, bounds.Bottom - height, bounds.Width, height);
        }

        public static Rectangle ReserveBottom(Rectangle workArea, Rectangle bar) {
            return Rectangle.FromLTRB(workArea.Left, workArea.Top, workArea.Right,
                Math.Max(workArea.Top, Math.Min(workArea.Bottom, bar.Top)));
        }

        public static Rectangle GetMaximizedBounds(Rectangle workArea, int borderX, int borderY) {
            // Maximized sizing borders sit outside the work area; the caption
            // stays inside it. Do not subtract caption height from the client.
            return Rectangle.FromLTRB(workArea.Left - borderX, workArea.Top - borderY,
                workArea.Right + borderX, workArea.Bottom + borderY);
        }

        internal static bool FitsWorkArea(Rectangle workArea, WindowInfo info) {
            Rectangle window = info.Window.Bounds, client = info.Client.Bounds;
            // Check both the client and the frame inside the sizing borders.
            // Matching the requested outer rectangle is not proof of a fit.
            return window.Width > 0 && window.Height > 0 && client.Width > 0 && client.Height > 0 &&
                window.Contains(client) && workArea.Contains(client) &&
                window.Left + (int)info.BorderX >= workArea.Left &&
                window.Top + (int)info.BorderY >= workArea.Top &&
                window.Right - (int)info.BorderX <= workArea.Right &&
                window.Bottom - (int)info.BorderY <= workArea.Bottom;
        }

        internal static bool FitGeometry(Rectangle workArea, WindowInfo info,
            Func<Rectangle, bool> move, Func<WindowInfo?> read) {
            // Borderless windows are never resized, including a window that
            // changes style while a previous sizing request is being handled.
            if ((info.Style & 0x00C00000) != 0x00C00000) return false; // WS_CAPTION; no verified fit
            if (FitsWorkArea(workArea, info)) return true;
            Rectangle target = GetMaximizedBounds(workArea, (int)info.BorderX, (int)info.BorderY);
            // Synchronous SetWindowPos may still be constrained by the application
            // or rounded to console cells. Re-read after every move, then reduce
            // the requested rectangle by the measured overflow. Bound the work;
            // an application refusing the fit must never be cached as successful.
            for (int attempt = 0; attempt < 3; attempt++) {
                if (target.Width <= 0 || target.Height <= 0 || !move(target)) return false;
                WindowInfo? actual = read();
                if (!actual.HasValue) return false;
                info = actual.Value;
                if ((info.Style & 0x00C00000) != 0x00C00000) return false;
                if (FitsWorkArea(workArea, info)) return true;
                Rectangle window = info.Window.Bounds, client = info.Client.Bounds;
                target = Rectangle.FromLTRB(
                    target.Left + Math.Max(0, workArea.Left - Math.Min(client.Left, window.Left + (int)info.BorderX)),
                    target.Top + Math.Max(0, workArea.Top - Math.Min(client.Top, window.Top + (int)info.BorderY)),
                    target.Right - Math.Max(0, Math.Max(client.Right, window.Right - (int)info.BorderX) - workArea.Right),
                    target.Bottom - Math.Max(0, Math.Max(client.Bottom, window.Bottom - (int)info.BorderY) - workArea.Bottom));
            }
            return false;
        }

        internal static bool IsForegroundFullscreen(Rectangle monitor, IntPtr foreground, IntPtr taskbar,
            IntPtr shell, WindowInfo info, bool visible, bool iconic) {
            // Exact monitor AND client coverage, with no caption/sizing frame.
            // This deliberately excludes ordinary borderless utility windows,
            // maximized captioned windows, children and other monitors.
            return foreground != IntPtr.Zero && foreground != taskbar && foreground != shell &&
                visible && !iconic && (info.Style & 0x40C40000) == 0 && // WS_CHILD | WS_CAPTION | WS_THICKFRAME
                info.Window.Bounds == monitor && info.Client.Bounds == monitor;
        }

        internal sealed class FullscreenVisibility {
            internal bool Yielded { get; private set; }
            internal void Update(bool isFullscreen, Action<bool> setVisible) {
                if (Yielded == isFullscreen) return;
                setVisible(!isFullscreen);
                Yielded = isFullscreen;
            }
        }

        private void UpdateFullscreenVisibility() {
            IntPtr foreground = GetForegroundWindow();
            IntPtr shell = GetShellWindow();
            WindowInfo info = new WindowInfo();
            info.Size = (uint)Marshal.SizeOf(typeof(WindowInfo));
            bool covered = foreground != IntPtr.Zero && foreground != Handle && foreground != shell &&
                GetWindowInfo(foreground, ref info) &&
                IsForegroundFullscreen(screen, foreground, Handle, shell, info,
                    IsWindowVisible(foreground), IsIconic(foreground));
            // Hide only our bar, leaving the reservation and fullscreen window
            // untouched. ShowWithoutActivation preserves focus when it returns.
            fullscreen.Update(covered, delegate(bool visible) { if (visible) Show(); else Hide(); });
        }

        private bool FitMaximizedWindow(IntPtr window, bool requireFit = false) {
            if (!IsZoomed(window) || IsIconic(window) || Screen.FromHandle(window).Bounds != screen) {
                return !requireFit;
            }
            WindowInfo info = new WindowInfo();
            info.Size = (uint)Marshal.SizeOf(typeof(WindowInfo));
            if (!GetWindowInfo(window, ref info)) return false;
            if ((info.Style & 0x00C00000) != 0x00C00000) return !requireFit; // outside the captioned fit policy
            return FitGeometry(reserved.Bounds, info, delegate(Rectangle target) {
                return SetWindowPos(window, IntPtr.Zero, target.X, target.Y, target.Width, target.Height,
                    0x0014); // SWP_NOZORDER | SWP_NOACTIVATE; synchronous sizing
            }, delegate {
                WindowInfo actual = new WindowInfo();
                actual.Size = (uint)Marshal.SizeOf(typeof(WindowInfo));
                return GetWindowInfo(window, ref actual) ? (WindowInfo?)actual : null;
            });
        }

        private bool HasReservedWorkArea() {
            NativeRect current = new NativeRect();
            return ownsArea && SystemParametersInfo(GetWorkArea, 0, ref current, 0) &&
                current.Bounds == reserved.Bounds;
        }

        private void FitMaximizedWindows() {
            // Cooperate with later work-area owners rather than fighting them.
            if (!HasReservedWorkArea()) return;
            TaskWindow[] tasks = GetTaskWindows();
            // Failed fits are deliberately retried next tick, never remembered
            // as accepted rectangles. Startup separately requires success.
            foreach (TaskWindow task in tasks) FitMaximizedWindow(task.Handle);
        }

        public TaskWindow[] GetTaskWindows() {
            List<TaskWindow> tasks = new List<TaskWindow>();
            IntPtr shell = GetShellWindow();
            IntPtr self = Handle;
            StringBuilder title = new StringBuilder(350);
            EnumWindows(delegate(IntPtr window, IntPtr ignored) {
                if (window == self || window == shell || !IsWindowVisible(window) ||
                    GetWindow(window, 4) != IntPtr.Zero ||
                    (GetExtendedStyle(window, -20) & ToolWindow) != 0) return true;
                title.Length = 0;
                if (GetWindowText(window, title, title.Capacity) > 0) tasks.Add(new TaskWindow(window, title.ToString()));
                return true;
            }, IntPtr.Zero);
            return tasks.ToArray();
        }

        public static bool ActivateTask(IntPtr window) {
            if (window == IntPtr.Zero || !IsWindow(window)) return false;
            if (IsIconic(window)) ShowWindowAsync(window, 9); // SW_RESTORE
            return SetForegroundWindow(window);
        }

        protected override void OnLoad(EventArgs e) {
            // WinPE normally has no Explorer to negotiate an appbar with. Use
            // the primary desktop's session work area, never the user profile.
            if (preview) { base.OnLoad(e); return; }
            screen = Screen.PrimaryScreen.Bounds;
            Bounds = BarBounds(screen, 44);
            if (reserveDesktop) {
                if (!SystemParametersInfo(GetWorkArea, 0, ref original, 0))
                    throw new InvalidOperationException("Scout could not read the WinPE desktop work area.");
                Rectangle desired = ReserveBottom(original.Bounds, Bounds);
                if (desired.Height < 120)
                    throw new InvalidOperationException("Not enough desktop space for the Scout taskbar.");
                reserved = NativeRect.From(desired);
                if (!SystemParametersInfo(SetWorkArea, 0, ref reserved, SendChange))
                    throw new InvalidOperationException("Scout could not reserve the WinPE taskbar work area.");
                ownsArea = true;
                NativeRect actual = new NativeRect();
                if (!SystemParametersInfo(GetWorkArea, 0, ref actual, 0) || actual.Bounds != reserved.Bounds)
                    throw new InvalidOperationException("Scout could not verify the WinPE work area.");
            }
            base.OnLoad(e);
            if (TaskWindowsChanged != null) TaskWindowsChanged(this, EventArgs.Empty);
        }

        protected override void OnShown(EventArgs e) {
            if (ownsArea) {
                if (!IsWindowVisible(Handle))
                    throw new InvalidOperationException("Scout taskbar did not become visible.");
                // Refresh invalidates and immediately paints the visible form and
                // its children before the launcher draws its first menu.
                Refresh();
                if (ScoutConsole != IntPtr.Zero) {
                    if (!IsWindow(ScoutConsole)) throw new InvalidOperationException("Scout console is unavailable.");
                    // Prime is already visible; fit its existing maximized
                    // window into the reserved desktop without activating us.
                    if (!HasReservedWorkArea())
                        throw new InvalidOperationException("Scout taskbar lost its reservation before console startup.");
                    if (!IsZoomed(ScoutConsole)) ShowWindow(ScoutConsole, 3); // SW_MAXIMIZE
                    if (!FitMaximizedWindow(ScoutConsole, true) || !HasReservedWorkArea()) {
                        ShowWindow(ScoutConsole, 9); // SW_RESTORE; leave failure usable, not overlapped
                        throw new InvalidOperationException("Scout could not size the initial console.");
                    }
                }
                FitMaximizedWindows();
            }
            // The sidecar's Shown event signals readiness only now that the
            // reservation, actual paint and initial console sizing succeeded.
            base.OnShown(e);
            if (!preview) timer.Start();
        }

        protected override void Dispose(bool disposing) {
            if (disposing) {
                timer.Dispose();
                if (ownsArea) {
                    ownsArea = false;
                    NativeRect current = new NativeRect();
                    // Don't undo a newer reservation made by another application.
                    if (SystemParametersInfo(GetWorkArea, 0, ref current, 0) && current.Bounds == reserved.Bounds)
                        SystemParametersInfo(SetWorkArea, 0, ref original, SendChange);
                }
            }
            base.Dispose(disposing);
        }
    }
}
