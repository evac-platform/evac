#Requires -Version 5.1
# Runs the actual C# sizing and visibility logic with fake native snapshots.
# Never reserves the host work area, changes focus or resizes a host window.
Describe 'Scout taskbar geometry and fullscreen policy' -Skip:($env:OS -ne 'Windows_NT' -or $PSVersionTable.PSEdition -ne 'Desktop') {
    BeforeAll {
        $root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
        if (-not ('Prime.Tests.TaskbarWindow' -as [type])) {
            $harness = @'
namespace Prime.Tests {
    public sealed class TaskbarWindow {
        public System.Drawing.Rectangle Window, Client;
        public uint Style = 0x00C00000;
        public int BorderX = 8, BorderY = 8, Moves;
        public long Handle = 101;
        public bool Visible = true, Iconic;
        public readonly System.Collections.Generic.List<System.Drawing.Rectangle> Requests =
            new System.Collections.Generic.List<System.Drawing.Rectangle>();
        private ScoutTaskbarForm.WindowInfo Info() {
            return new ScoutTaskbarForm.WindowInfo {
                Window = ScoutTaskbarForm.NativeRect.From(Window), Client = ScoutTaskbarForm.NativeRect.From(Client),
                BorderX = (uint)BorderX, BorderY = (uint)BorderY, Style = Style
            };
        }
        public bool Fits(System.Drawing.Rectangle work) { return ScoutTaskbarForm.FitsWorkArea(work, Info()); }
        public bool Fit(System.Drawing.Rectangle work, TaskbarWindow[] responses, bool moveFails, bool readFails) {
            int index = 0;
            return ScoutTaskbarForm.FitGeometry(work, Info(), delegate(System.Drawing.Rectangle target) {
                Moves++; Requests.Add(target); return !moveFails;
            }, delegate {
                if (readFails) return null;
                TaskbarWindow next = responses[System.Math.Min(index++, responses.Length - 1)];
                return (ScoutTaskbarForm.WindowInfo?)next.Info();
            });
        }
        public bool Fullscreen(System.Drawing.Rectangle monitor) {
            return ScoutTaskbarForm.IsForegroundFullscreen(monitor, new System.IntPtr(Handle),
                new System.IntPtr(1), new System.IntPtr(2), Info(), Visible, Iconic);
        }
    }
    public sealed class TaskbarVisibility {
        private readonly ScoutTaskbarForm.FullscreenVisibility state = new ScoutTaskbarForm.FullscreenVisibility();
        public readonly System.Collections.Generic.List<bool> Changes = new System.Collections.Generic.List<bool>();
        public bool Yielded { get { return state.Yielded; } }
        public void Poll(System.Drawing.Rectangle monitor, TaskbarWindow foreground) {
            state.Update(foreground != null && foreground.Fullscreen(monitor), delegate(bool visible) { Changes.Add(visible); });
        }
    }
}
'@
            Add-Type -TypeDefinition ((Get-Content (Join-Path $root 'launcher/ScoutTaskbarForm.cs') -Raw) + $harness) -ReferencedAssemblies System.dll,System.Drawing.dll,System.Windows.Forms.dll
        }
        function New-TestTaskbarWindow {
            param([Drawing.Rectangle]$Window, [Drawing.Rectangle]$Client, [uint32]$Style = 0x00C00000)
            $result = New-Object Prime.Tests.TaskbarWindow
            $result.Window = $Window; $result.Client = $Client; $result.Style = $Style
            return $result
        }
        $monitor = [Drawing.Rectangle]::FromLTRB(0,0,1024,768)
        $work = [Drawing.Rectangle]::FromLTRB(0,0,1024,724)
        $target = [Drawing.Rectangle]::FromLTRB(-8,-8,1032,732)
    }

    It 'keeps sizing borders outside and the caption/client inside an offset work area' {
        $offset = [Drawing.Rectangle]::FromLTRB(-1024,20,0,744)
        $bounds = [Prime.ScoutTaskbarForm]::GetMaximizedBounds($offset,8,8)
        $bounds | Should -Be ([Drawing.Rectangle]::FromLTRB(-1032,12,8,752))
        $window = New-TestTaskbarWindow $bounds ([Drawing.Rectangle]::FromLTRB(-1024,43,0,744))
        $window.Fits($offset) | Should -BeTrue
    }

    It 'accepts an already safe viewport without resizing it' {
        $safe = New-TestTaskbarWindow $target ([Drawing.Rectangle]::FromLTRB(0,23,1024,724))
        $safe.Fit($work,@($safe),$false,$false) | Should -BeTrue
        $safe.Moves | Should -Be 0
    }

    It 'fits an old maximized rectangle and verifies the actual client bottom' {
        $old = New-TestTaskbarWindow ([Drawing.Rectangle]::FromLTRB(-8,-8,1032,776)) $monitor
        $safe = New-TestTaskbarWindow $target ([Drawing.Rectangle]::FromLTRB(0,23,1024,724))
        $old.Fit($work,@($safe),$false,$false) | Should -BeTrue
        $old.Moves | Should -Be 1
        $old.Requests[0] | Should -Be $target
    }

    It 'rejects the requested outer rectangle when its actual client still overlaps' {
        $bad = New-TestTaskbarWindow $target ([Drawing.Rectangle]::FromLTRB(0,23,1024,728))
        $bad.Fit($work,@($bad),$false,$false) | Should -BeFalse
        $bad.Moves | Should -Be 3
        $bad.Requests[1].Bottom | Should -Be 728
        $bad.Requests[2].Bottom | Should -Be 724
        # An identical later observation must also fail, never hit an accepted cache.
        $bad.Fit($work,@($bad),$false,$false) | Should -BeFalse
        $bad.Moves | Should -Be 6
    }

    It 'corrects a rounded viewport then leaves a fresh safe observation alone' {
        $bad = New-TestTaskbarWindow $target ([Drawing.Rectangle]::FromLTRB(0,23,1024,728))
        $rounded = New-TestTaskbarWindow ([Drawing.Rectangle]::FromLTRB(-8,-8,1032,728)) ([Drawing.Rectangle]::FromLTRB(0,23,1024,720))
        $bad.Fit($work,@($bad,$rounded),$false,$false) | Should -BeTrue
        $bad.Moves | Should -Be 2
        $rounded.Fit($work,@($rounded),$false,$false) | Should -BeTrue
        $rounded.Moves | Should -Be 0
    }

    It 'checks the frame as well as the client bottom' {
        $frameOverlap = New-TestTaskbarWindow ([Drawing.Rectangle]::FromLTRB(-8,-8,1032,740)) ([Drawing.Rectangle]::FromLTRB(0,23,1024,724))
        $frameOverlap.Fits($work) | Should -BeFalse
    }

    It 'rejects invalid or out-of-area client geometry for <Name>' -ForEach @(
        @{ Name='left'; Bounds=@(-1,23,1024,724) },
        @{ Name='right'; Bounds=@(0,23,1025,724) },
        @{ Name='top'; Bounds=@(0,-1,1024,724) },
        @{ Name='empty'; Bounds=@(0,23,1024,23) }
    ) {
        $bad = New-TestTaskbarWindow $target ([Drawing.Rectangle]::FromLTRB($Bounds[0],$Bounds[1],$Bounds[2],$Bounds[3]))
        $bad.Fits($work) | Should -BeFalse
    }

    It 'reports <Name> failure instead of accepting unverified geometry' -ForEach @(
        @{ Name='native move'; MoveFails=$true; ReadFails=$false },
        @{ Name='native reread'; MoveFails=$false; ReadFails=$true }
    ) {
        $bad = New-TestTaskbarWindow $monitor $monitor
        $bad.Fit($work,@($bad),$MoveFails,$ReadFails) | Should -BeFalse
        $bad.Moves | Should -Be 1
    }

    It 'detects exact borderless primary-monitor foreground coverage without needing maximization or a title' {
        $full = New-TestTaskbarWindow $monitor $monitor 2147483648 # WS_POPUP; PS 5.1 hex literals are signed
        $full.Fullscreen($monitor) | Should -BeTrue
    }

    It 'never resizes borderless windows even if they overlap the bar' {
        foreach ($bounds in @($monitor,[Drawing.Rectangle]::FromLTRB(100,100,900,750))) {
            $borderless = New-TestTaskbarWindow $bounds $bounds 0
            $borderless.Fit($work,@($borderless),$false,$false) | Should -BeFalse
            $borderless.Moves | Should -Be 0
        }
    }

    It 'stops sizing if a captioned window switches to borderless during a move' {
        $old = New-TestTaskbarWindow $monitor $monitor
        $full = New-TestTaskbarWindow $monitor $monitor 0
        $old.Fit($work,@($full),$false,$false) | Should -BeFalse
        $old.Moves | Should -Be 1
        $full.Moves | Should -Be 0
    }

    It 'does not yield for <Name>' -ForEach @(
        @{ Name='captioned maximized'; Style=0x00C00000; W=@(0,0,1024,768); C=@(0,0,1024,768); Visible=$true; Iconic=$false; Handle=101 },
        @{ Name='sizing frame'; Style=0x00040000; W=@(0,0,1024,768); C=@(0,0,1024,768); Visible=$true; Iconic=$false; Handle=101 },
        @{ Name='child window'; Style=0x40000000; W=@(0,0,1024,768); C=@(0,0,1024,768); Visible=$true; Iconic=$false; Handle=101 },
        @{ Name='small borderless utility'; Style=0; W=@(10,10,800,600); C=@(10,10,800,600); Visible=$true; Iconic=$false; Handle=101 },
        @{ Name='work-area borderless'; Style=0; W=@(0,0,1024,724); C=@(0,0,1024,724); Visible=$true; Iconic=$false; Handle=101 },
        @{ Name='secondary monitor'; Style=0; W=@(1024,0,2048,768); C=@(1024,0,2048,768); Visible=$true; Iconic=$false; Handle=101 },
        @{ Name='oversized unrelated window'; Style=0; W=@(-10,-10,1034,778); C=@(-10,-10,1034,778); Visible=$true; Iconic=$false; Handle=101 },
        @{ Name='client short of monitor'; Style=0; W=@(0,0,1024,768); C=@(0,0,1024,750); Visible=$true; Iconic=$false; Handle=101 },
        @{ Name='hidden'; Style=0; W=@(0,0,1024,768); C=@(0,0,1024,768); Visible=$false; Iconic=$false; Handle=101 },
        @{ Name='minimized'; Style=0; W=@(0,0,1024,768); C=@(0,0,1024,768); Visible=$true; Iconic=$true; Handle=101 },
        @{ Name='no foreground'; Style=0; W=@(0,0,1024,768); C=@(0,0,1024,768); Visible=$true; Iconic=$false; Handle=0 },
        @{ Name='taskbar itself'; Style=0; W=@(0,0,1024,768); C=@(0,0,1024,768); Visible=$true; Iconic=$false; Handle=1 },
        @{ Name='shell'; Style=0; W=@(0,0,1024,768); C=@(0,0,1024,768); Visible=$true; Iconic=$false; Handle=2 }
    ) {
        $foreground = New-TestTaskbarWindow ([Drawing.Rectangle]::FromLTRB($W[0],$W[1],$W[2],$W[3])) ([Drawing.Rectangle]::FromLTRB($C[0],$C[1],$C[2],$C[3])) ([uint32]$Style)
        $foreground.Visible=$Visible; $foreground.Iconic=$Iconic; $foreground.Handle=$Handle
        $foreground.Fullscreen($monitor) | Should -BeFalse
    }

    It 'hides once on entry, stays hidden across fullscreen switching, and restores once on exit' {
        $state = New-Object Prime.Tests.TaskbarVisibility
        $full = New-TestTaskbarWindow $monitor $monitor 0
        $other = New-TestTaskbarWindow $monitor $monitor 0
        $other.Handle = 102
        $ordinary = New-TestTaskbarWindow $target ([Drawing.Rectangle]::FromLTRB(0,23,1024,724))
        $state.Poll($monitor,$ordinary)
        $state.Poll($monitor,$full); $state.Poll($monitor,$full); $state.Poll($monitor,$other)
        $state.Yielded | Should -BeTrue
        @($state.Changes) | Should -Be @($false)
        # A fullscreen window left in the background must not keep the bar hidden.
        $state.Poll($monitor,$ordinary); $state.Poll($monitor,$ordinary)
        $state.Yielded | Should -BeFalse
        @($state.Changes) | Should -Be @($false,$true)
        $full.Moves | Should -Be 0
        $ordinary.Moves | Should -Be 0
    }

    It 'restores after close or unreadable foreground, and can enter fullscreen again' {
        $state = New-Object Prime.Tests.TaskbarVisibility
        $full = New-TestTaskbarWindow $monitor $monitor 0
        $state.Poll($monitor,$full); $state.Poll($monitor,$null); $state.Poll($monitor,$null)
        $state.Poll($monitor,$full)
        $full.Window = $work; $full.Client = $work
        $state.Poll($monitor,$full)
        @($state.Changes) | Should -Be @($false,$true,$false,$true)
        $state.Yielded | Should -BeFalse
        $full.Moves | Should -Be 0
    }
}
