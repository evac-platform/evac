#Requires -Version 5.1
[CmdletBinding()]
param([switch]$OpenChromium, [switch]$OpenFiles, [switch]$SmokeTest, [long]$ConsoleHandle = 0, [string]$PreviewPath,
    [string]$ReadyEventName, [string]$StopEventName)

$ErrorActionPreference = 'Stop'
$platformRoot = Split-Path -Parent $PSScriptRoot
$toolsEntryPoint = $PSCommandPath
$isWinPE = Test-Path -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT'
$chromiumAvailable = $isWinPE -and (Test-Path -LiteralPath (Join-Path $platformRoot 'tools\chromium\chromium-package.json'))

if ($OpenChromium) {
    try {
        if (-not $chromiumAvailable) { throw 'Bundled Chromium is unavailable in this WinPE session.' }
        Import-Module (Join-Path $platformRoot 'src\Browser\Prime.Browser.psd1') -ErrorAction Stop
        $browserContext = [pscustomobject]@{
            PlatformRoot = $platformRoot
            Environment = [pscustomobject]@{ IsWinPE = $isWinPE }
        }
        Start-PrimeChromium -PlatformContext $browserContext | Out-Null
    } catch {
        Add-Type -AssemblyName System.Windows.Forms
        [void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'Scout Tools | Chromium')
    }
    return
}

if ($OpenFiles) {
    & (Join-Path $PSScriptRoot 'Start-ScoutFileBrowser.ps1') -SmokeTest:$SmokeTest
    return
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
[Windows.Forms.Application]::SetUnhandledExceptionMode([Windows.Forms.UnhandledExceptionMode]::ThrowException)
$gold = [Drawing.Color]::FromArgb(255,199,0)

$menu = $null
$browserEntryPoint = Join-Path $PSScriptRoot 'Start-ScoutFileBrowser.ps1'
$browserState = @{ Process = $null; Ready = $null; Stop = $null; SimulateFailure = $false }

function Reset-ScoutBrowserProcess {
    if ($null -ne $browserState.Ready) { $browserState.Ready.Dispose(); $browserState.Ready = $null }
    if ($null -ne $browserState.Stop) { $browserState.Stop.Dispose(); $browserState.Stop = $null }
    if ($null -ne $browserState.Process) { $browserState.Process.Dispose(); $browserState.Process = $null }
}

function Start-ScoutBrowserProcess {
    if ($null -ne $browserState.Process) {
        $browserState.Process.Refresh()
        if (-not $browserState.Process.HasExited) {
            $window = $browserState.Process.MainWindowHandle
            if ($window -ne [IntPtr]::Zero) { [void][Prime.ScoutTaskbarForm]::ActivateTask($window) }
            # A double click during startup must not create a second process.
            return
        }
        Reset-ScoutBrowserProcess
    }
    $handoff = 'Local\EVACScoutBrowser-' + [Guid]::NewGuid().ToString('N')
    $browserState.Stop = [Threading.EventWaitHandle]::new($false,[Threading.EventResetMode]::ManualReset,$handoff + '-stop')
    $arguments = '-NoProfile -STA -File "{0}" -StopEventName "{1}-stop"' -f $browserEntryPoint,$handoff
    try {
        if ($SmokeTest) {
            $browserState.Ready = [Threading.EventWaitHandle]::new($false,[Threading.EventResetMode]::ManualReset,$handoff + '-ready')
            $arguments += ' -SmokeTest -ReadyEventName "{0}-ready"' -f $handoff
            if ($browserState.SimulateFailure) { $arguments += ' -SmokeFailure' }
        }
        $browserState.Process = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -WindowStyle Hidden `
            -PassThru -ArgumentList $arguments -ErrorAction Stop
    } catch {
        Reset-ScoutBrowserProcess
        throw
    }
}

if ($null -eq ('Prime.ScoutTaskbarForm' -as [type])) {
    Add-Type -Path (Join-Path $PSScriptRoot 'ScoutTaskbarForm.cs') -ReferencedAssemblies System.dll,System.Drawing.dll,System.Windows.Forms.dll
}
$preview = -not [string]::IsNullOrWhiteSpace($PreviewPath)
$ownsMutex = $false
$mutex = $null
$bar = $null
try {
    if ($isWinPE -and -not ($SmokeTest -or $preview)) {
        $mutex = [Threading.Mutex]::new($false, 'Local\EVACScoutDesktopTaskbar')
        try { $ownsMutex = $mutex.WaitOne(0) }
        catch [Threading.AbandonedMutexException] { $ownsMutex = $true }
        if (-not $ownsMutex) { return }
    }
    $bar = [Prime.ScoutTaskbarForm]::new(($isWinPE -and -not ($SmokeTest -or $preview)), $preview)
    if ($isWinPE -and -not ($SmokeTest -or $preview)) { $bar.ScoutConsole = [IntPtr]::new($ConsoleHandle) }
    if (-not [string]::IsNullOrWhiteSpace($ReadyEventName)) {
        if (-not $isWinPE -or $SmokeTest -or $preview) { throw 'Startup handoff is WinPE-only.' }
        if ($ConsoleHandle -eq 0) { throw 'Startup handoff requires the existing Scout console handle.' }
        $readyEvent = [Threading.EventWaitHandle]::OpenExisting($ReadyEventName)
        $bar.Add_Shown({ [void]$readyEvent.Set() })
    }
    if (-not [string]::IsNullOrWhiteSpace($StopEventName)) {
        $stopEvent = [Threading.EventWaitHandle]::OpenExisting($StopEventName)
        $bar.Add_TaskWindowsChanged({ if ($stopEvent.WaitOne(0)) { $bar.Close() } })
    }
    $bar.BackColor = [Drawing.Color]::FromArgb(24,24,27)
    $light = [Drawing.Color]::FromArgb(240,240,242)
    $tabs = New-Object Windows.Forms.FlowLayoutPanel
    $tabs.Dock = 'Fill'
    $tabs.AutoScroll = $true
    $tabs.WrapContents = $false
    $tabs.Padding = [Windows.Forms.Padding]::new(5,4,5,3)
    $bar.Controls.Add($tabs)

    $clock = New-Object Windows.Forms.Label
    $clock.Dock = 'Right'
    $clock.Width = 110
    $clock.TextAlign = 'MiddleCenter'
    $clock.ForeColor = $light
    $bar.Controls.Add($clock)

    $start = New-Object Windows.Forms.Button
    $start.Dock = 'Left'
    $start.Width = 112
    $start.Text = 'EVAC  |  Start'
    $start.FlatStyle = 'Flat'
    $start.FlatAppearance.BorderSize = 0
    $start.ForeColor = $gold
    $start.BackColor = [Drawing.Color]::FromArgb(38,38,41)
    $bar.Controls.Add($start)

    $menu = New-Object Windows.Forms.ContextMenuStrip
    $menu.ShowImageMargin = $false
    $start.ContextMenuStrip = $menu
    $start.Add_Click({ $menu.Show($start, [Drawing.Point]::new(0,0), 'AboveRight') })
    function Add-ScoutStartItem {
        param([string]$Label,[scriptblock]$Action,[bool]$Enabled=$true)
        $item = [Windows.Forms.ToolStripMenuItem]::new($Label)
        $item.Enabled = $Enabled
        $item.Add_Click($Action)
        [void]$menu.Items.Add($item)
    }
    Add-ScoutStartItem 'EVAC Prime' { [void][Prime.ScoutTaskbarForm]::ActivateTask([IntPtr]::new($ConsoleHandle)) } ($ConsoleHandle -ne 0)
    Add-ScoutStartItem 'Browse Files' {
        try {
            if ($isWinPE -and -not $SmokeTest -and
                    (Test-Path -LiteralPath (Join-Path $platformRoot 'tools/explorerplusplus/Explorer++.exe') -PathType Leaf)) {
                & (Join-Path $PSScriptRoot 'Start-ScoutExplorerPlusPlus.ps1')
            }
            else { Start-ScoutBrowserProcess }
        }
        catch {
            try {
                $record = '{0:o} BrowserLaunch {1} 0x{2:X8}{3}' -f [DateTime]::UtcNow,
                    $_.Exception.GetType().FullName,$_.Exception.HResult,[Environment]::NewLine
                [IO.File]::AppendAllText((Join-Path ([IO.Path]::GetTempPath()) 'EVAC-Scout-BrowseFiles.log'),$record)
            } catch {}
            if (-not $SmokeTest) { [void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'EVAC Scout | Browse Files') }
        }
    }
    Add-ScoutStartItem 'Chromium' {
        $arguments = '-NoProfile -STA -File "{0}" -OpenChromium' -f $toolsEntryPoint
        try { Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $arguments -WindowStyle Hidden -ErrorAction Stop }
        catch { [void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'EVAC Scout') }
    } $chromiumAvailable
    Add-ScoutStartItem 'PowerShell' {
        try {
            Import-Module (Join-Path $platformRoot 'src/Diagnostics/Prime.Diagnostics.psd1') -ErrorAction Stop
            $shellContext = [pscustomobject]@{ PlatformRoot = $platformRoot; SessionId = 'ScoutTaskbar' }
            Prime.Diagnostics\Start-PrimeDiagnosticShell -PlatformContext $shellContext -NoWait | Out-Null
        }
        catch { [void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'EVAC Scout') }
    }
    Add-ScoutStartItem 'Command Prompt' {
        try { Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\cmd.exe') -ArgumentList '/d' -ErrorAction Stop }
        catch { [void][Windows.Forms.MessageBox]::Show($_.Exception.Message,'EVAC Scout') }
    }

    $taskButtons = @{}
    function Update-ScoutTaskButtons {
        param([object[]]$Windows)
        $live = @{}
        $tabs.SuspendLayout()
        try {
            foreach ($window in $Windows) {
                $key = $window.Handle.ToInt64()
                $live[$key] = $true
                if (!$taskButtons.ContainsKey($key)) {
                    $button = New-Object Windows.Forms.Button
                    $button.Size = [Drawing.Size]::new(155,30)
                    $button.Margin = [Windows.Forms.Padding]::new(3,2,3,1)
                    $button.FlatStyle = 'Flat'
                    $button.FlatAppearance.BorderSize = 0
                    $button.ForeColor = $light
                    $button.BackColor = [Drawing.Color]::FromArgb(47,47,53)
                    $button.TextAlign = 'MiddleLeft'
                    $button.Padding = [Windows.Forms.Padding]::new(7,0,0,0)
                    $button.AutoEllipsis = $true
                    $button.Tag = $window.Handle
                    $button.Add_Click({ param($sender,$eventArgs)
                        [void][Prime.ScoutTaskbarForm]::ActivateTask([IntPtr]$sender.Tag)
                    })
                    $taskButtons[$key] = $button
                    $tabs.Controls.Add($button)
                }
                if ($taskButtons[$key].Text -cne $window.Caption) { $taskButtons[$key].Text = $window.Caption }
            }
            foreach ($key in @($taskButtons.Keys)) {
                if (!$live.ContainsKey($key)) {
                    $tabs.Controls.Remove($taskButtons[$key])
                    $taskButtons[$key].Dispose()
                    $taskButtons.Remove($key)
                }
            }
        }
        finally { $tabs.ResumeLayout() }
    }

    if ($SmokeTest -or $preview) {
        if ($menu.Items.Count -ne 5) { throw 'Scout taskbar controls did not initialize.' }
        if ($SmokeTest) {
            # Exercise the same menu callback and child executable used in WinPE.
            $browserState.SimulateFailure = $true
            $menu.Items[1].PerformClick()
            if ($null -eq $browserState.Process -or -not $browserState.Process.WaitForExit(10000) -or
                    $browserState.Process.ExitCode -eq 0 -or $bar.IsDisposed) {
                throw 'A failing Browse Files child was not isolated from its taskbar.'
            }
            $browserState.SimulateFailure = $false
            $menu.Items[1].PerformClick()
            if ($null -eq $browserState.Ready -or -not $browserState.Ready.WaitOne(10000)) {
                throw 'Start > Browse Files did not show a window with drive rows.'
            }
            $firstBrowserId = $browserState.Process.Id
            $menu.Items[1].PerformClick()
            if ($browserState.Process.Id -ne $firstBrowserId) { throw 'Browse Files was duplicated.' }
            [void]$browserState.Stop.Set()
            if (-not $browserState.Process.WaitForExit(5000) -or $browserState.Process.ExitCode -ne 0) {
                throw 'Browse Files did not close cleanly.'
            }
            $menu.Items[1].PerformClick()
            if ($browserState.Process.Id -eq $firstBrowserId -or -not $browserState.Ready.WaitOne(10000)) {
                throw 'Browse Files did not reopen.'
            }
            [void]$browserState.Stop.Set()
            if (-not $browserState.Process.WaitForExit(5000) -or $browserState.Process.ExitCode -ne 0) {
                throw 'Reopened Browse Files did not close cleanly.'
            }
        }
        $screenRect = [Drawing.Rectangle]::new(0,0,1024,768)
        $dock = [Prime.ScoutTaskbarForm]::BarBounds($screenRect,44)
        $work = [Prime.ScoutTaskbarForm]::ReserveBottom($screenRect,$dock)
        $maximized = [Prime.ScoutTaskbarForm]::GetMaximizedBounds($work,8,8)
        if ($work.Bottom -ne 724 -or $maximized.Bottom -ne 732 -or $maximized.Top -ne -8) {
            throw 'Maximized sizing borders do not surround the reserved work area.'
        }
        if ($dock.Width -ne 1024 -or $dock.Bottom -ne 768 -or $work.Bottom -ne $dock.Top -or
                $bar.FormBorderStyle -ne 'None') { throw 'Scout taskbar work area is not docked edge to edge.' }
        $one = [Prime.ScoutTaskbarForm+TaskWindow]::new([IntPtr]100,'EVAC Scout')
        $two = [Prime.ScoutTaskbarForm+TaskWindow]::new([IntPtr]101,'Browse Files')
        $three = [Prime.ScoutTaskbarForm+TaskWindow]::new([IntPtr]102,'Chromium')
        Update-ScoutTaskButtons @($one,$two)
        if ($tabs.Controls.Count -ne 2) { throw 'Open app buttons were not added.' }
        $original = $taskButtons[[long]100]
        Update-ScoutTaskButtons @($one,$three)
        if ($tabs.Controls.Count -ne 2 -or $taskButtons.ContainsKey([long]101) -or
                ![object]::ReferenceEquals($taskButtons[[long]100],$original)) { throw 'Open app buttons did not update in place.' }
        if ($preview) {
            Update-ScoutTaskButtons @($one,$two,$three)
            $clock.Text = '1:52 PM'
            $desktop = [Windows.Forms.SystemInformation]::VirtualScreen
            $bar.Bounds = [Drawing.Rectangle]::new(($desktop.Right + 100), $desktop.Top, $dock.Width, $dock.Height)
            $bar.Show()
            $bar.PerformLayout()
            $bitmap = [Drawing.Bitmap]::new($dock.Width,$dock.Height)
            try {
                $bar.DrawToBitmap($bitmap,[Drawing.Rectangle]::new(0,0,$dock.Width,$dock.Height))
                if ($bitmap.GetPixel(20,8).ToArgb() -eq $bitmap.GetPixel(600,8).ToArgb()) { throw 'Taskbar preview did not paint its controls.' }
                $bitmap.Save($PreviewPath,[Drawing.Imaging.ImageFormat]::Png)
            }
            finally { $bitmap.Dispose() }
        }
        'Scout taskbar: layout, work area, and task-button lifecycle passed.'
        if ($SmokeTest) { 'Browse Files: separate process, real drive rows, failure isolation, single window, close and reopen passed.' }
        return
    }

    $bar.Add_TaskWindowsChanged({
        $clock.Text = Get-Date -Format 'h:mm tt'
        Update-ScoutTaskButtons @($bar.GetTaskWindows())
    })
    [Windows.Forms.Application]::Run($bar)
}
finally {
    if ($null -ne $browserState.Stop) { [void]$browserState.Stop.Set() }
    if ($null -ne $browserState.Process) {
        try {
            if (-not $browserState.Process.HasExited) {
                [void]$browserState.Process.CloseMainWindow()
                if ($SmokeTest -and -not $browserState.Process.WaitForExit(3000)) {
                    $browserState.Process.Kill()
                    [void]$browserState.Process.WaitForExit(2000)
                }
            }
        } catch { Write-Verbose "Unable to close Browse Files: $($_.Exception.Message)" }
    }
    Reset-ScoutBrowserProcess
    if ($null -ne $readyEvent) { $readyEvent.Dispose() }
    if ($null -ne $stopEvent) { $stopEvent.Dispose() }
    if ($null -ne $bar) { $bar.Dispose() }
    if ($null -ne $menu) { $menu.Dispose() }
    if ($null -ne $mutex) {
        if ($ownsMutex) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}
