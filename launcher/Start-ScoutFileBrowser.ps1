#Requires -Version 5.1
[CmdletBinding()]
param([switch]$SmokeTest, [switch]$SmokeFailure, [string]$ReadyEventName, [string]$StopEventName)

$ErrorActionPreference = 'Stop'
$logPath = Join-Path ([IO.Path]::GetTempPath()) 'EVAC-Scout-BrowseFiles.log'
$form = $null
$timer = $null
$ready = $null
$stop = $null
$mutex = $null
$ownsMutex = $false
$currentFolder = $null
$smokePassed = $false

function Write-ScoutBrowserError {
    param([string]$Stage, [Exception]$ErrorDetail)
    if ($SmokeTest) { return }
    # Avoid recording user paths, names or preview contents.
    try {
        $record = '{0:o} {1} {2} 0x{3:X8}{4}' -f [DateTime]::UtcNow,$Stage,
            $ErrorDetail.GetType().FullName,$ErrorDetail.HResult,[Environment]::NewLine
        [IO.File]::AppendAllText($logPath,$record)
    } catch {}
}

function Get-ScoutFileBrowserBounds {
    param([Drawing.Rectangle]$Bounds, [Drawing.Rectangle]$WorkingArea, [bool]$WinPE)
    $bottom = if ($WinPE) { [Math]::Min($WorkingArea.Bottom,$Bounds.Bottom - 44) } else { $WorkingArea.Bottom }
    $width = [Math]::Min(720,[Math]::Max(1,$WorkingArea.Width))
    $height = [Math]::Min(460,[Math]::Max(1,$bottom - $WorkingArea.Top))
    return [Drawing.Rectangle]::new(
        ($WorkingArea.Left + [Math]::Floor(($WorkingArea.Width - $width)/2)),
        ($WorkingArea.Top + [Math]::Floor(($bottom - $WorkingArea.Top - $height)/2)),
        $width,$height)
}

function Show-ScoutBrowserFolder {
    param([AllowNull()][string]$Path)
    $paths.BeginUpdate()
    try {
        $paths.Items.Clear()
        $script:currentFolder = $Path
        if ([string]::IsNullOrEmpty($Path)) {
            $address.Text = 'Available drives'
            # Get drive letters only; do not mount, query or enumerate each root.
            foreach ($root in [IO.Directory]::GetLogicalDrives()) {
                if ($root -match '^[A-Za-z]:\\$') { [void]$paths.Items.Add($root) }
            }
            if ($paths.Items.Count -eq 0) { $address.Text = 'No drive letters are available.' }
            return
        }
        $address.Text = $Path
        $count = 0
        foreach ($entry in [IO.Directory]::EnumerateFileSystemEntries($Path)) {
            if ($count -ge 2000) { $address.Text = "$Path (first 2,000 entries)"; break }
            [void]$paths.Items.Add($entry)
            $count++
        }
    } finally { $paths.EndUpdate() }
}

function Invoke-ScoutBrowserUi {
    param([string]$Stage,[scriptblock]$Action)
    try { & $Action }
    catch {
        Write-ScoutBrowserError -Stage $Stage -ErrorDetail $_.Exception
        $address.Text = "Browse Files: $($_.Exception.Message)"
    }
}

function Show-ScoutBrowserPreview {
    param([string]$Path,[switch]$VerifyOnly)
    $preview = [Windows.Forms.Form]::new()
    try {
        $preview.Text = [IO.Path]::GetFileName($Path) + ' (first 64K characters)'
        $preview.Size = [Drawing.Size]::new([Math]::Min(680,$form.Width),[Math]::Min(390,$form.Height))
        $preview.StartPosition = 'CenterParent'
        $body = [Windows.Forms.TextBox]::new()
        $body.Multiline = $true
        $body.ReadOnly = $true
        $body.ScrollBars = 'Both'
        $body.WordWrap = $false
        $body.Dock = 'Fill'
        $stream = [IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
        try {
            $reader = [IO.StreamReader]::new($stream)
            try {
                $chars = New-Object char[] 65536
                $n = $reader.ReadBlock($chars,0,$chars.Length)
                $body.Text = [string]::new($chars,0,$n)
            } finally { $reader.Dispose() }
        } finally { $stream.Dispose() }
        $preview.Controls.Add($body)
        if ($VerifyOnly) { return ($body.ReadOnly -and $body.TextLength -gt 0 -and $body.TextLength -le 65536) }
        [void]$preview.ShowDialog($form)
    } finally { $preview.Dispose() }
}

function Open-ScoutBrowserSelection {
    $selected = [string]$paths.SelectedItem
    if ([string]::IsNullOrEmpty($selected)) { return }
    if ([IO.Directory]::Exists($selected)) { Show-ScoutBrowserFolder $selected; return }
    if ([IO.Path]::GetExtension($selected) -in @('.txt','.log','.jsonl','.json')) {
        Show-ScoutBrowserPreview $selected
    }
}

try {
    if ($SmokeFailure) {
        if (-not $SmokeTest) { throw 'Fault injection requires smoke testing.' }
        throw 'Isolated Browse Files test failure.'
    }
    if (-not $SmokeTest) {
        $mutex = [Threading.Mutex]::new($false,'Local\EVACScoutFileBrowser')
        try { $ownsMutex = $mutex.WaitOne(0) }
        catch [Threading.AbandonedMutexException] { $ownsMutex = $true }
        if (-not $ownsMutex) { return }
    }
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    [Windows.Forms.Application]::EnableVisualStyles()
    [Windows.Forms.Application]::SetUnhandledExceptionMode([Windows.Forms.UnhandledExceptionMode]::ThrowException)
    $isWinPE = Test-Path -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT'
    $screen = [Windows.Forms.Screen]::PrimaryScreen
    $form = [Windows.Forms.Form]::new()
    $form.Text = 'EVAC Scout | Browse Files (read-only)'
    $form.StartPosition = 'Manual'
    $form.Bounds = Get-ScoutFileBrowserBounds $screen.Bounds $screen.WorkingArea $isWinPE
    $form.MinimumSize = [Drawing.Size]::new([Math]::Min(440,$form.Width),[Math]::Min(300,$form.Height))
    if ($SmokeTest) {
        $form.Location = [Drawing.Point]::new(([Windows.Forms.SystemInformation]::VirtualScreen.Right + 100),0)
        $form.Opacity = 0
        $form.ShowInTaskbar = $false
        $low = [Drawing.Rectangle]::new(0,0,640,480)
        $testBounds = Get-ScoutFileBrowserBounds $low $low $true
        if ($testBounds.Bottom -gt 436 -or $testBounds.Right -gt 640) { throw 'Browse Files overlaps the taskbar.' }
    }

    $paths = [Windows.Forms.ListBox]::new()
    $paths.Dock = 'Fill'
    $paths.HorizontalScrollbar = $true
    $address = [Windows.Forms.Label]::new()
    $address.AutoEllipsis = $true
    $address.Dock = 'Top'
    $address.Height = 25
    $address.Padding = [Windows.Forms.Padding]::new(8,5,0,0)
    $nav = [Windows.Forms.FlowLayoutPanel]::new()
    $nav.Dock = 'Top'
    $nav.Height = 37
    $drives = [Windows.Forms.Button]::new()
    $drives.Text = 'Drives'
    $drives.Add_Click({ Invoke-ScoutBrowserUi Drives { Show-ScoutBrowserFolder $null } })
    $up = [Windows.Forms.Button]::new()
    $up.Text = 'Up'
    $up.Add_Click({
        Invoke-ScoutBrowserUi Up {
            $parent = if (-not [string]::IsNullOrEmpty($currentFolder)) { [IO.Directory]::GetParent($currentFolder) }
            if ($null -eq $parent) { Show-ScoutBrowserFolder $null } else { Show-ScoutBrowserFolder $parent.FullName }
        }
    })
    $copy = [Windows.Forms.Button]::new()
    $copy.AutoSize = $true
    $copy.Text = 'Copy path'
    $copy.Add_Click({
        Invoke-ScoutBrowserUi Copy {
            if ($null -ne $paths.SelectedItem) { [Windows.Forms.Clipboard]::SetText([string]$paths.SelectedItem) }
        }
    })
    $paths.Add_DoubleClick({ Invoke-ScoutBrowserUi Open { Open-ScoutBrowserSelection } })
    $paths.Add_KeyDown({
        param($sender,$eventArgs)
        if ($eventArgs.KeyCode -eq 'Enter') {
            $eventArgs.SuppressKeyPress = $true
            Invoke-ScoutBrowserUi Open { Open-ScoutBrowserSelection }
        }
    })
    $nav.Controls.AddRange(@($drives,$up,$copy))
    $form.Controls.AddRange(@($paths,$address,$nav))
    if ($ReadyEventName) { $ready = [Threading.EventWaitHandle]::OpenExisting($ReadyEventName) }
    if ($StopEventName) {
        $stop = [Threading.EventWaitHandle]::OpenExisting($StopEventName)
        $timer = [Windows.Forms.Timer]::new()
        $timer.Interval = 150
        $timer.Add_Tick({ if ($stop.WaitOne(0)) { $form.Close() } })
    }
    $form.Add_Shown({
        Invoke-ScoutBrowserUi Drives { Show-ScoutBrowserFolder $null }
        if ($SmokeTest) {
            # The child must use real drive discovery, not a stubbed list.
            $actual = @($paths.Items)
            $expected = @([IO.Directory]::GetLogicalDrives() | Where-Object { $_ -match '^[A-Za-z]:\\$' })
            if (-not $form.Visible -or -not $form.IsHandleCreated -or $actual.Count -eq 0 -or
                    ($actual -join ',') -ne ($expected -join ',')) { throw 'Browse Files did not display its real drive rows.' }
            # Only open shipped files in the smoke check, without showing a
            # preview or changing the workstation clipboard.
            $sample = Join-Path $PSScriptRoot 'StartupLogo.txt'
            Show-ScoutBrowserFolder $PSScriptRoot
            if ($paths.Items.IndexOf($sample) -lt 0 -or -not (Show-ScoutBrowserPreview $sample -VerifyOnly)) {
                throw 'Browse Files did not open a folder and preview shipped text.'
            }
            $up.PerformClick()
            if ($address.Text -ne (Split-Path -Parent $PSScriptRoot)) { throw 'Browse Files did not go up to the parent folder.' }
            $drives.PerformClick()
            if ((@($paths.Items) -join ',') -ne ($expected -join ',')) { throw 'Browse Files did not return to the drive list.' }
            $script:smokePassed = $true
        }
        $form.Refresh()
        if ($null -ne $ready) { [void]$ready.Set() }
        if ($null -ne $timer) { $timer.Start() }
        elseif ($SmokeTest) { $form.Close() }
    })
    [Windows.Forms.Application]::Run($form)
    if ($SmokeTest -and -not $smokePassed) { throw 'Browse Files did not complete its smoke test.' }
}
catch {
    Write-ScoutBrowserError -Stage 'BrowserProcess' -ErrorDetail $_.Exception
    if ($SmokeTest) { Write-Error $_ -ErrorAction Continue }
    exit 1
}
finally {
    if ($null -ne $timer) { $timer.Dispose() }
    if ($null -ne $form) { $form.Dispose() }
    if ($null -ne $ready) { $ready.Dispose() }
    if ($null -ne $stop) { $stop.Dispose() }
    if ($null -ne $mutex) {
        if ($ownsMutex) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}
