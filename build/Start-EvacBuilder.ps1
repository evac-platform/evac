#Requires -Version 5.1
<#
.SYNOPSIS
EVAC Builder: a small window for building EVAC Scout from the installed
Windows ADK WinPE add-on.

.DESCRIPTION
The window collects options, then runs build/Invoke-ScoutBuild.ps1 exactly as
the command line would. "Review plan" runs it without -ConfirmBuild (nothing is
changed). "Build" repeats it with -ConfirmBuild after a confirmation. It can
produce a WIM, a bootable ISO, or copy the finished ISO onto a FAT32 USB stick
you have already formatted. It does not format or partition anything.

Run from an ordinary Windows PowerShell 5.1 session after the one-time
broker install (broker/Install-EvacScoutElevationBroker.ps1).

.PARAMETER SmokeTest
Builds the window without showing it, then exits. Used by tests.
#>
[CmdletBinding()]
param (
    [switch]$SmokeTest,
    [switch]$SetupPrerequisites
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$buildRoot = $PSScriptRoot
Import-Module (Join-Path $buildRoot 'Scout.BuilderModel.psm1') -Force
Import-Module (Join-Path $buildRoot 'Scout.BuilderUpdate.psm1') -Force
Import-Module (Join-Path $buildRoot 'Scout.ScriptSetUpdate.psm1') -Force
$roots = Get-ScoutBuilderRoots -BuilderRoot (Split-Path $buildRoot -Parent)
$builderRoot = $roots.BuilderRoot
$scriptSetRoot = $roots.ScriptSetRoot
$buildScript = Join-Path $scriptSetRoot 'build/Invoke-ScoutBuild.ps1'
$builderVersion = Get-ScoutBuilderVersion -PlatformRoot $builderRoot
$script:updateProcess = $null
$script:availableUpdate = $null
$script:updateDownloading = $false
$script:adkSetupProcess = $null
$script:adkSetupInstalling = $false
$script:scriptUpdateProcess = $null
$script:scriptUpdateHandling = $false
$script:scriptSetLease = $null
$script:pendingBuild = $null
$script:defaultBaseName = $null

$script:adkRootOverride = $null
$script:adk = $null
$script:adkFound = $false
$script:adkVersion = $null
$script:prereq = $null
$brokerReady = $false
$adkDownloadPage = 'https://learn.microsoft.com/windows-hardware/get-started/adk-install'

function Update-Prerequisite {
    Update-ScriptSelection
    $script:brokerReady = $false
    $script:prereq = if ($script:adkRootOverride) { Get-ScoutAdkPrerequisiteStatus -AdkRoot $script:adkRootOverride } else { Get-ScoutAdkPrerequisiteStatus }
    $script:adk = $null
    $script:adkVersion = $null
    $inspectionError = $null
    try {
        $inspection = Invoke-ScoutBuilderInspection -BuilderRoot $builderRoot -ScriptSetRoot $scriptSetRoot -AdkRoot $script:adkRootOverride
        $script:prereq = $inspection.Prerequisite
        $script:selectedScriptVersion = $inspection.BaseName -replace '^EVAC-Scout-', ''
        $script:adk = $inspection.Adk
        $script:brokerReady = $inspection.BrokerReady
        if ([string]::IsNullOrWhiteSpace($txtName.Text) -or $txtName.Text -eq $script:defaultBaseName) { $txtName.Text = $inspection.BaseName }
        $script:defaultBaseName = $inspection.BaseName
    }
    catch { $inspectionError = $_.Exception.Message }
    if ($script:adk) { $script:adkVersion = [string]$script:adk.DetectedAdkVersion }
    if ($script:selectedScriptVersion) { $scriptStatus.Text = 'Scripts ' + $script:selectedScriptVersion + ' (local)' }
    $script:adkFound = $script:prereq.Ready -and ($null -ne $script:adk)
    $notes = New-Object System.Collections.Generic.List[string]
    if ($inspectionError) { $notes.Add($inspectionError) }
    if (-not $script:prereq.DeploymentToolsFound) { $notes.Add('Windows ADK (Deployment Tools): NOT found.') }
    if (-not $script:prereq.WinPeAddonFound) { $notes.Add('Windows PE add-on for the ADK: NOT found. It is a separate Microsoft download that is installed after the ADK.') }
    if (-not $script:prereq.Ready) { $notes.Add('Choose "Set up ADK and WinPE". EVAC downloads the Microsoft installers and asks you to accept their license terms.') }
    if (-not $script:brokerReady) { $notes.Add('Build helper (elevation broker): not installed. Click "Install build helper..." (one time, asks for administrator approval), then "Check again".') }
    $status.Text = $notes -join [Environment]::NewLine
    $status.Visible = $notes.Count -gt 0
    if ($script:adkFound -and ([string]::IsNullOrWhiteSpace($txtWim.Text) -or $txtWim.Text -ne $script:adk.BaseWim)) { $txtWim.Text = $script:adk.BaseWim }
    $ready = $script:adkFound -and $script:brokerReady
    $btnDownload.Visible = -not $script:prereq.Ready
    $btnInstall.Visible = -not $script:prereq.Ready
    $btnLocate.Visible = -not $script:adkFound
    $btnBroker.Visible = -not $script:brokerReady
    $btnCheck.Visible = -not $ready
    $actions.Visible = -not $ready
    Update-BuilderLayout
}

$script:process = $null
$script:stdoutTask = $null
$script:stderrTask = $null
$script:lastIso = $null

function New-Label($text, $x, $y) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $text; $l.Location = New-Object System.Drawing.Point($x, $y); $l.AutoSize = $true
    $l
}
function New-TextBox($x, $y, $w, $text) {
    $t = New-Object System.Windows.Forms.TextBox
    $t.Location = New-Object System.Drawing.Point($x, $y); $t.Width = $w; $t.Text = $text
    $t.Anchor = 'Top,Left,Right'
    $t
}
function New-Button($text, $x, $y, $w) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $text; $b.Location = New-Object System.Drawing.Point($x, $y); $b.Width = $w
    $b
}

$form = New-Object System.Windows.Forms.Form
$form.Text = 'EVAC Builder ' + $builderVersion
$form.Size = New-Object System.Drawing.Size(760, 700)
$form.MinimumSize = New-Object System.Drawing.Size(700, 640)
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object System.Drawing.Font('Segoe UI', 9)

$status = New-Label '' 12 10

$form.Controls.Add((New-Label 'WinPE base image (winpe.wim)' 12 70))
$txtWim = New-TextBox 12 90 600 ''
$btnWim = New-Button 'Browse...' 622 88 100; $btnWim.Anchor = 'Top,Right'
$form.Controls.AddRange(@($txtWim, $btnWim))

$form.Controls.Add((New-Label 'Output folder' 12 124))
$txtOut = New-TextBox 12 144 600 (Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'EVAC Builds')
$btnOut = New-Button 'Browse...' 622 142 100; $btnOut.Anchor = 'Top,Right'
$form.Controls.AddRange(@($txtOut, $btnOut))

$form.Controls.Add((New-Label 'File name (no extension)' 12 178))
$txtName = New-TextBox 12 198 300 ''
$txtName.Anchor = 'Top,Left'
$form.Controls.Add($txtName)

$chkIso = New-Object System.Windows.Forms.CheckBox
$chkIso.Text = 'Also create a bootable ISO (a WIM is always created)'
$chkIso.Location = New-Object System.Drawing.Point(12, 232); $chkIso.AutoSize = $true; $chkIso.Checked = $true
$chkReplace = New-Object System.Windows.Forms.CheckBox
$chkReplace.Text = 'Replace existing files with the same name'
$chkReplace.Location = New-Object System.Drawing.Point(12, 256); $chkReplace.AutoSize = $true
$form.Controls.AddRange(@($chkIso, $chkReplace))

$chkBrowser = New-Object System.Windows.Forms.CheckBox
$chkBrowser.Text = 'Include the portable browser (lets you open web pages inside EVAC Scout)'
$chkBrowser.Location = New-Object System.Drawing.Point(12, 290); $chkBrowser.AutoSize = $true
$chkWireless = New-Object System.Windows.Forms.CheckBox
$chkWireless.Text = 'Include wireless (Wi-Fi) support - experimental'
$chkWireless.Location = New-Object System.Drawing.Point(12, 316); $chkWireless.AutoSize = $true
$form.Controls.AddRange(@($chkBrowser, $chkWireless))
$script:chromiumRoot = ''
$script:wlanRoot = ''
$layout = Get-ScoutBuilderDataRoot -PlatformRoot $builderRoot
$dataRootArgument = if ($layout.IsInstalled) { $layout.DataRoot } else { '' }

$btnReview = New-Button 'Review plan' 12 398 120
$btnBuild = New-Button 'Build' 142 398 120
$btnOpen = New-Button 'Open output folder' 272 398 140
$form.Controls.AddRange(@($btnReview, $btnBuild, $btnOpen))

$form.Controls.Add((New-Label 'Optional: copy the finished ISO to a USB stick (must already be FAT32; nothing is formatted or erased)' 12 436))
$cmbUsb = New-Object System.Windows.Forms.ComboBox
$cmbUsb.DropDownStyle = 'DropDownList'
$cmbUsb.Location = New-Object System.Drawing.Point(12, 456); $cmbUsb.Width = 470
$btnUsbRefresh = New-Button 'Refresh' 492 454 80
$btnUsbCopy = New-Button 'Copy ISO to USB' 582 454 140; $btnUsbCopy.Anchor = 'Top,Right'
$form.Controls.AddRange(@($cmbUsb, $btnUsbRefresh, $btnUsbCopy))

$log = New-Object System.Windows.Forms.TextBox
$log.Multiline = $true; $log.ReadOnly = $true; $log.ScrollBars = 'Both'; $log.WordWrap = $false
$log.Font = New-Object System.Drawing.Font('Consolas', 9)
$log.Location = New-Object System.Drawing.Point(12, 492); $log.Size = New-Object System.Drawing.Size(710, 150)
$log.Anchor = 'Top,Bottom,Left,Right'
$form.Controls.Add($log)

# Keep the prerequisite text and actions in separate auto-sized rows. Missing
# prerequisites add several wrapped lines, so fixed Y positions overlap here.
$body = New-Object System.Windows.Forms.Panel
$body.Size = $form.ClientSize
$body.Dock = 'Fill'
$body.AutoScroll = $true
foreach ($c in @($form.Controls)) {
    $c.Top -= 60
    $body.Controls.Add($c)
}
$log.Anchor = 'Top,Left,Right'

$header = New-Object System.Windows.Forms.TableLayoutPanel
$header.AutoSize = $true
$header.AutoSizeMode = 'GrowAndShrink'
$header.Dock = 'Top'
$header.ColumnCount = 1
$header.RowCount = 3
$header.Padding = New-Object System.Windows.Forms.Padding(12, 10, 12, 6)
[void]$header.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Absolute', 720)))
[void]$header.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
[void]$header.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
[void]$header.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
$status.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 8)
$header.Controls.Add($status, 0, 0)

$actions = New-Object System.Windows.Forms.FlowLayoutPanel
$actions.AutoSize = $true
$actions.AutoSizeMode = 'GrowAndShrink'
$actions.Dock = 'Top'
$actions.WrapContents = $true
$actions.Margin = New-Object System.Windows.Forms.Padding(0)
$header.Controls.Add($actions, 0, 1)
$btnDownload = New-Button 'Set up ADK and WinPE' 12 74 170
$btnInstall = New-Button 'Use downloaded installer...' 192 74 190
$btnCheck = New-Button 'Check again' 392 74 110
$btnLocate = New-Button 'Locate ADK folder...' 512 74 150
$btnBroker = New-Button 'Install build helper...' 672 74 170
foreach ($button in @($btnDownload, $btnInstall, $btnCheck, $btnLocate, $btnBroker)) {
    $button.AutoSize = $true
    $button.MinimumSize = New-Object System.Drawing.Size($button.Width, 28)
    $button.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 6)
    [void]$actions.Controls.Add($button)
}
$updateActions = New-Object System.Windows.Forms.FlowLayoutPanel
$updateActions.AutoSize = $true
$updateActions.AutoSizeMode = 'GrowAndShrink'
$updateActions.Dock = 'Top'
$updateActions.Margin = New-Object System.Windows.Forms.Padding(0)
$btnUpdateCheck = New-Button 'Check for updates' 0 0 140
$btnUpdateInstall = New-Button 'Install update...' 0 0 140
$btnUpdateInstall.Enabled = $false
$btnUpdateInstall.Visible = $false
foreach ($button in @($btnUpdateCheck, $btnUpdateInstall)) {
    $button.AutoSize = $true
    $button.MinimumSize = New-Object System.Drawing.Size(140, 28)
    $button.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 6)
    $updateActions.Controls.Add($button)
}
$updateStatus = New-Label ('Builder ' + $builderVersion) 0 0
$updateStatus.Margin = New-Object System.Windows.Forms.Padding(0, 6, 0, 6)
$updateActions.Controls.Add($updateStatus)
$scriptStatus = New-Label 'Scripts: installed baseline' 0 0
$scriptStatus.Margin = New-Object System.Windows.Forms.Padding(12, 6, 0, 6)
$updateActions.Controls.Add($scriptStatus)
$header.Controls.Add($updateActions, 0, 2)

$page = New-Object System.Windows.Forms.TableLayoutPanel
$page.Dock = 'Fill'
$page.ColumnCount = 1
$page.RowCount = 2
[void]$page.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 100)))
[void]$page.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('AutoSize')))
[void]$page.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 100)))
$header.Margin = New-Object System.Windows.Forms.Padding(0)
$body.Margin = New-Object System.Windows.Forms.Padding(0)
$page.Controls.Add($header, 0, 0)
$page.Controls.Add($body, 0, 1)
$form.Controls.Add($page)
function Update-BuilderLayout {
    $availableWidth = [Math]::Max(1, $form.ClientSize.Width - $header.Padding.Horizontal)
    $header.SuspendLayout()
    $header.ColumnStyles[0].Width = $availableWidth
    $status.MaximumSize = New-Object System.Drawing.Size($availableWidth, 0)
    $header.ResumeLayout($true)
    # Re-measure the auto-sized row after the text and actions have wrapped.
    $page.PerformLayout()
}
$form.Add_ClientSizeChanged({ Update-BuilderLayout })
$status.Add_TextChanged({ Update-BuilderLayout })
$form.Size = New-Object System.Drawing.Size(900, 740)
Update-BuilderLayout

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 150

function Write-Log([string]$text) {
    $log.AppendText($text + [Environment]::NewLine)
}

function Set-Busy([bool]$busy) {
    $busy = $busy -or $null -ne $script:adkSetupProcess -or $null -ne $script:scriptUpdateProcess
    foreach ($c in @($btnReview, $btnBuild, $btnUsbCopy, $btnUsbRefresh, $btnWim, $btnOut, $chkBrowser, $chkWireless, $btnDownload, $btnInstall, $btnCheck, $btnLocate, $btnBroker)) {
        $c.Enabled = -not $busy
    }
    $form.UseWaitCursor = $busy
    $btnUpdateCheck.Enabled = -not $busy -and -not $script:updateProcess
    $btnUpdateInstall.Enabled = -not $busy -and -not $script:updateProcess -and $null -ne $script:availableUpdate
    $btnUpdateInstall.Visible = $null -ne $script:availableUpdate
}

function Get-RequestProblem {
    $check = Test-ScoutBuilderRequest -SourceWim $txtWim.Text -OutputFolder $txtOut.Text `
        -BaseName $txtName.Text -CreateIso $chkIso.Checked -ChromiumRoot $script:chromiumRoot -WlanRoot $script:wlanRoot
    $extra = @()
    if (-not $script:adkFound) { $extra += 'The selected script set could not resolve a usable ADK environment.' }
    if (-not $script:prereq.Ready) { $extra += ('Missing from Microsoft: ' + ($script:prereq.Missing -join '; ')) }
    if (-not $script:brokerReady) { $extra += 'The build helper (elevation broker) is not installed.' }
    @($extra) + @($check.Problems)
}

function Start-BuildProcess([bool]$review, [bool]$skipScriptCheck = $false) {
    if ($layout.IsInstalled -and -not $skipScriptCheck) {
        $script:pendingBuild = $review
        Start-ScriptUpdateCheck
        return
    }
    $problems = Get-RequestProblem
    if ($problems.Count -gt 0) {
        [void][System.Windows.Forms.MessageBox]::Show(($problems -join [Environment]::NewLine), 'Cannot start', 'OK', 'Warning')
        return
    }
    if (-not (Test-Path -LiteralPath $txtOut.Text)) { [void](New-Item -ItemType Directory -Path $txtOut.Text -Force) }
    $arguments = ConvertTo-ScoutBuildArgumentList -BuildScriptPath $buildScript -PlatformRoot $scriptSetRoot -SourceWim $txtWim.Text `
        -OutputFolder $txtOut.Text -BaseName $txtName.Text -CreateIso $chkIso.Checked `
        -ChromiumRoot $script:chromiumRoot -WlanRoot $script:wlanRoot -AdkRoot $script:adkRootOverride -WorkRoot $layout.WorkRoot -ReplaceExisting:$chkReplace.Checked -Review:$review
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $info.Arguments = ConvertTo-ScoutProcessArgumentString -Argument $arguments
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $log.Clear()
    Write-Log ('Using scripts ' + $script:selectedScriptVersion)
    Write-Log $(if ($review) { 'Reviewing the plan. Nothing is changed.' } else { 'Building. This takes several minutes; keep this window open.' })
    $script:process = [System.Diagnostics.Process]::Start($info)
    $script:stdoutTask = $script:process.StandardOutput.ReadLineAsync()
    $script:stderrTask = $script:process.StandardError.ReadLineAsync()
    $script:reviewRun = $review
    Set-Busy $true
    $timer.Start()
}

$timer.Add_Tick({
        $proc = $script:process
        if (-not $proc) { return }
        foreach ($stream in @('stdout', 'stderr')) {
            $task = if ($stream -eq 'stdout') { $script:stdoutTask } else { $script:stderrTask }
            $reader = if ($stream -eq 'stdout') { $proc.StandardOutput } else { $proc.StandardError }
            $guard = 0
            while ($task -and $task.IsCompleted -and $guard -lt 200) {
                $guard++
                $line = $task.Result
                if ($null -eq $line) { $task = $null; break }
                Write-Log $line
                $task = $reader.ReadLineAsync()
            }
            if ($stream -eq 'stdout') { $script:stdoutTask = $task } else { $script:stderrTask = $task }
        }
        if ($proc.HasExited -and -not $script:stdoutTask -and -not $script:stderrTask) {
            $timer.Stop()
            $code = $proc.ExitCode
            $script:process = $null
            Set-Busy $false
            $planOnly = $script:reviewRun -and $code -ne 0 -and ($log.Text -match 'No changes were made')
            if ($code -eq 0 -or $planOnly) {
                if ($script:reviewRun) { Write-Log 'Plan reviewed. Click Build to create the files.' }
                else {
                    Write-Log 'Build finished.'
                    $paths = Get-ScoutBuilderOutputPath -OutputFolder $txtOut.Text -BaseName $txtName.Text
                    Write-Log ('WIM: ' + $paths.Wim)
                    if ($chkIso.Checked) { Write-Log ('ISO: ' + $paths.Iso); $script:lastIso = $paths.Iso }
                }
            }
            else { Write-Log "The build stopped with exit code $code. Nothing was copied to a USB stick." }
        }
    })

function Update-UsbList {
    $cmbUsb.Items.Clear()
    $script:usbCandidates = @()
    try { $script:usbCandidates = @(Get-ScoutBuilderUsbCandidate) } catch { Write-Log "USB list unavailable: $($_.Exception.Message)" }
    foreach ($c in $script:usbCandidates) {
        [void]$cmbUsb.Items.Add($c.Display)
    }
    # A refresh invalidates the previous selection; require a fresh choice.
    $cmbUsb.SelectedIndex = -1
}

function Select-Folder([System.Windows.Forms.TextBox]$target) {
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    if ($target.Text -and (Test-Path -LiteralPath $target.Text)) { $dlg.SelectedPath = $target.Text }
    if ($dlg.ShowDialog() -eq 'OK') { $target.Text = $dlg.SelectedPath }
}

$btnWim.Add_Click({
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Filter = 'WinPE image (*.wim)|*.wim'
        if ($dlg.ShowDialog() -eq 'OK') { $txtWim.Text = $dlg.FileName }
    })
$btnOut.Add_Click({ Select-Folder $txtOut })
$chkBrowser.Add_CheckedChanged({
        if (-not $chkBrowser.Checked) { $script:chromiumRoot = ''; return }
        $bundle = Get-ScoutOptionalBundle -Kind Browser -RepositoryRoot $builderRoot
        if ($bundle.Found) { $script:chromiumRoot = $bundle.Path; Write-Log "Portable browser: using $($bundle.Path)"; return }
        [void][System.Windows.Forms.MessageBox]::Show(
            ("No prepared portable browser was found at:`r`n{0}`r`n`r`nEVAC never downloads a browser. Place the pinned browser ZIP and its license files in the work folder and prepare it with tools\Prepare-ScoutChromium.ps1 (see docs\portable-chromium.md), then tick this box again." -f $bundle.DefaultPath),
            'Portable browser not prepared', 'OK', 'Information')
        $chkBrowser.Checked = $false
    })
$chkWireless.Add_CheckedChanged({
        if (-not $chkWireless.Checked) { $script:wlanRoot = ''; return }
        $bundle = Get-ScoutOptionalBundle -Kind Wireless -RepositoryRoot $builderRoot -DataRoot $dataRootArgument
        if (-not $bundle.Found) {
            $answer = [System.Windows.Forms.MessageBox]::Show(
                "Wireless support has not been prepared yet.`r`n`r`nPrepare it now? Installed Builder asks for administrator approval for this step only. This copies the Wi-Fi service files from this PC's own Windows installation. They stay on this PC and are never committed or shared.",
                'Prepare wireless support', 'YesNo', 'Question')
            if ($answer -ne 'Yes') { $chkWireless.Checked = $false; return }
            Write-Log 'Preparing wireless support from this PC...'
            $form.Refresh()
            if ($layout.IsInstalled) {
                try {
                    $installRoot = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'EVAC'
                    $helper = Join-Path $installRoot 'tools\Prepare-ScoutWlan.ps1'
                    if ($builderRoot -ne $installRoot -or -not (Test-Path -LiteralPath $helper -PathType Leaf)) {
                        throw 'Automatic elevation requires the default EVAC installation. For a custom installation, run Wi-Fi prep manually as administrator.'
                    }
                    foreach ($p in @((Split-Path -Parent $installRoot),$installRoot,(Split-Path -Parent $helper),$helper)) {
                        if ((Get-Item -LiteralPath $p -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Redirected installation refused.' }
                    }
                    $id = [Guid]::NewGuid()
                    $resultDir = Join-Path $installRoot ('WlanPrep-' + $id.ToString('N'))
                    $commandArgs = @('-NoProfile','-ExecutionPolicy','Bypass','-File',$helper,'-InstalledPrepId',$id.ToString('D'))
                    $exe = Join-Path ([Environment]::GetFolderPath('System')) 'WindowsPowerShell\v1.0\powershell.exe'
                    $prep = Start-Process -FilePath $exe -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ErrorAction Stop -ArgumentList (ConvertTo-ScoutProcessArgumentString -Argument $commandArgs)
                    $source = Join-Path $resultDir 'bundle'
                    if ($prep.ExitCode -ne 0 -or -not (Test-Path -LiteralPath (Join-Path $source 'wlan-package.json') -PathType Leaf)) {
                        $reason = Get-Content -LiteralPath (Join-Path $resultDir 'error.txt') -TotalCount 1 -ErrorAction SilentlyContinue
                        if (-not $reason) { $reason = "The Wi-Fi helper did not prepare a bundle (exit $($prep.ExitCode))." }
                        throw $reason
                    }
                    # Only the unelevated Builder may write to the shared data folder.
                    $destination = $layout.WlanDestination
                    $manifest = Join-Path $destination 'wlan-package.json'
                    if (-not (Test-Path -LiteralPath $manifest)) {
                        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $destination))
                        $stage = $destination + '.staging-' + $id.ToString('N')
                        Copy-Item -LiteralPath $source -Destination $stage -Recurse -ErrorAction Stop
                        if (Test-Path -LiteralPath $destination) {
                            $previous = Get-Item -LiteralPath $destination -Force
                            if (-not $previous.PSIsContainer -or ($previous.Attributes -band [IO.FileAttributes]::ReparsePoint) -or (Test-Path -LiteralPath $manifest)) {
                                throw 'Wi-Fi destination changed during preparation. Existing data was not overwritten.'
                            }
                            [IO.Directory]::Move($destination,($destination + '-incomplete-' + $id.ToString('N')))
                        }
                        [IO.Directory]::Move($stage,$destination)
                    }
                    $bundle = Get-ScoutOptionalBundle -Kind Wireless -RepositoryRoot $builderRoot -DataRoot $dataRootArgument
                    if (-not $bundle.Found) { throw 'Builder could not find the prepared bundle.' }
                    $script:wlanRoot = $bundle.Path
                    Write-Log 'Wireless support prepared.'
                    return
                } catch {
                    $ex = $_.Exception
                    while ($ex -and -not ($ex -is [ComponentModel.Win32Exception])) { $ex = $ex.InnerException }
                    $detail = if ($ex -and $ex.NativeErrorCode -eq 1223) { 'Administrator approval was canceled.' } else { $_.Exception.Message }
                    Write-Log "Wi-Fi preparation: $detail"
                    [void][System.Windows.Forms.MessageBox]::Show($detail,'Wireless support not prepared','OK','Warning')
                    $chkWireless.Checked = $false
                    return
                }
            }
            $prepArguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $scriptSetRoot 'tools\Prepare-ScoutWlan.ps1'))
            $wlanDestination = if ($layout.IsInstalled) { $layout.WlanDestination } else { Join-Path $builderRoot 'work/wlan-package/bundle' }
            $prepArguments += @('-Destination', $wlanDestination)
            $detail = $null
            $logPrefix = Join-Path ([IO.Path]::GetTempPath()) ('EVAC-WlanPrep-' + [Guid]::NewGuid().ToString('N'))
            try {
                $prep = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') `
                    -ArgumentList (ConvertTo-ScoutProcessArgumentString -Argument $prepArguments) `
                    -RedirectStandardOutput "$logPrefix.out.log" -RedirectStandardError "$logPrefix.err.log" `
                    -WindowStyle Hidden -Wait -PassThru -ErrorAction Stop
                $bundle = Get-ScoutOptionalBundle -Kind Wireless -RepositoryRoot $builderRoot -DataRoot $dataRootArgument
                if ($prep.ExitCode -ne 0 -or -not $bundle.Found) {
                    $detail = (Get-Content -LiteralPath "$logPrefix.err.log" -TotalCount 12 -ErrorAction SilentlyContinue | Out-String).Trim()
                    if (-not $detail) { $detail = "Prep exited with code $($prep.ExitCode) or did not produce a usable bundle." }
                }
            } catch { $detail = $_.Exception.Message }
            if ($detail) {
                Write-Log "Wireless support could not be prepared: $detail"
                [void][System.Windows.Forms.MessageBox]::Show("Wireless support could not be prepared.`r`n`r`n$detail", 'Not prepared', 'OK', 'Warning')
                $chkWireless.Checked = $false
                return
            }
            Write-Log 'Wireless support prepared.'
        }
        $script:wlanRoot = $bundle.Path
        Write-Log "Wireless support: using $($bundle.Path)"
    })
$btnOpen.Add_Click({ if (Test-Path -LiteralPath $txtOut.Text) { Start-Process explorer.exe -ArgumentList ('"{0}"' -f $txtOut.Text) } })
$btnUsbRefresh.Add_Click({ Update-UsbList })
$btnReview.Add_Click({ Start-BuildProcess $true })
$btnBuild.Add_Click({
        $answer = [System.Windows.Forms.MessageBox]::Show(
            'Build EVAC Scout now? It runs for several minutes. Use "Review plan" first to see what will happen.',
            'Build', 'YesNo', 'Question')
        if ($answer -eq 'Yes') { Start-BuildProcess $false }
    })
$btnUsbCopy.Add_Click({
        $paths = Get-ScoutBuilderOutputPath -OutputFolder $txtOut.Text -BaseName $txtName.Text
        $iso = if (Test-Path -LiteralPath $paths.Iso -PathType Leaf) { $paths.Iso } else { $script:lastIso }
        if (-not $iso -or -not (Test-Path -LiteralPath $iso -PathType Leaf)) {
            [void][System.Windows.Forms.MessageBox]::Show('Build an ISO first (tick "Also create a bootable ISO").', 'No ISO', 'OK', 'Information')
            return
        }
        if ($cmbUsb.SelectedIndex -lt 0) {
            [void][System.Windows.Forms.MessageBox]::Show('No USB stick selected. Insert one and click Refresh.', 'No USB', 'OK', 'Information')
            return
        }
        $candidate = $script:usbCandidates[$cmbUsb.SelectedIndex]
        $decision = Test-ScoutBuilderUsbTarget -Candidate $candidate
        if (-not $decision.Allowed) {
            [void][System.Windows.Forms.MessageBox]::Show(($decision.Reasons -join [Environment]::NewLine), 'This drive cannot be used', 'OK', 'Warning')
            return
        }
        $answer = [System.Windows.Forms.MessageBox]::Show(
            ("Copy EVAC Scout to drive {0}: ({1})?`r`n`r`nFiles with the same names on the stick are overwritten. Nothing else is erased." -f $candidate.DriveLetter, $candidate.Model),
            'Copy to USB', 'YesNo', 'Warning')
        if ($answer -ne 'Yes') { return }
        Set-Busy $true
        try {
            Write-Log "Copying to $($candidate.DriveLetter):\ ..."
            $form.Refresh()
            [void](Copy-ScoutIsoToUsb -IsoPath $iso -Candidate $candidate -Confirm:$false)
            Write-Log 'USB copy finished. Boot the target PC from this stick (UEFI).'
        }
        catch { Write-Log ('USB copy failed: ' + $_.Exception.Message) }
        finally { Set-Busy $false }
    })

$btnDownload.Add_Click({
        Start-AdkSetup
    })
$btnCheck.Add_Click({ Update-Prerequisite })
$btnBroker.Add_Click({
        $script = Join-Path $builderRoot 'broker\Install-EvacScoutElevationBroker.ps1'
        $answer = [System.Windows.Forms.MessageBox]::Show(
            "This installs the EVAC build helper once: a small allowlisted background task that does the administrator-only disk-image steps so you aren't asked every build. Windows will ask for administrator approval.`r`n`r`nContinue?",
            'Install build helper', 'YesNo', 'Question')
        if ($answer -ne 'Yes') { return }
        try {
            [void](Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -Verb RunAs `
                    -ArgumentList (ConvertTo-ScoutProcessArgumentString -Argument @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script, '-TechnicianAccount', ($env:USERDOMAIN + '' + $env:USERNAME))))
            Write-Log 'Build helper setup opened in its own window. When it finishes, click "Check again".'
        }
        catch { Write-Log ('Build helper setup was not started: ' + $_.Exception.Message) }
    })
$btnLocate.Add_Click({
        $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
        $dlg.Description = 'Choose the "Assessment and Deployment Kit" folder (the one containing "Deployment Tools" and "Windows Preinstallation Environment").'
        if ($dlg.ShowDialog() -eq 'OK') { $script:adkRootOverride = $dlg.SelectedPath; Update-Prerequisite }
    })
$btnInstall.Add_Click({
        $dlg = New-Object System.Windows.Forms.OpenFileDialog
        $dlg.Title = 'Choose the installer you downloaded from Microsoft'
        $dlg.Filter = 'Microsoft ADK installers (adksetup.exe, adkwinpesetup.exe)|adksetup*.exe;adkwinpesetup*.exe'
        $downloads = Join-Path $env:USERPROFILE 'Downloads'
        if (Test-Path -LiteralPath $downloads) { $dlg.InitialDirectory = $downloads }
        if ($dlg.ShowDialog() -ne 'OK') { return }
        try {
            $result = Start-ScoutAdkInstaller -Path $dlg.FileName -InstalledAdkVersion $script:adkVersion -Confirm:$false
            Write-Log ('Verified Microsoft signature. Started the {0} installer; read and accept its terms in its window, then click "Check again".' -f $result.Kind)
        }
        catch { [void][System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'Installer not started', 'OK', 'Warning') }
    })

$updateTimer = New-Object System.Windows.Forms.Timer
$updateTimer.Interval = 250

function Start-BuilderUpdate([string]$action) {
    if ($script:updateProcess -or $script:process -or $script:adkSetupProcess) { return }
    $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $buildRoot 'Invoke-ScoutBuilderUpdate.ps1'), '-Action', $action, '-CurrentVersion', $builderVersion)
    if ($action -eq 'Download') { $arguments += @('-Version', $script:availableUpdate.Version) }
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $info.Arguments = ConvertTo-ScoutProcessArgumentString -Argument $arguments
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    try {
        $script:updateProcess = [System.Diagnostics.Process]::Start($info)
        $script:updateOutput = $script:updateProcess.StandardOutput.ReadToEndAsync()
        $script:updateError = $script:updateProcess.StandardError.ReadToEndAsync()
        $script:updateDownloading = $action -eq 'Download'
        $btnUpdateCheck.Enabled = $false
        $btnUpdateInstall.Enabled = $false
        if ($script:updateDownloading) { Set-Busy $true }
        $updateStatus.Text = if ($script:updateDownloading) { 'Downloading and verifying update...' } else { 'Checking GitHub for updates...' }
        Update-BuilderLayout
        $updateTimer.Start()
    }
    catch {
        $script:updateProcess = $null
        Set-Busy ($null -ne $script:process)
        $updateStatus.Text = 'Update check could not start. Try again.'
        Write-Log ('Updates: ' + $_.Exception.Message)
    }
}

$updateTimer.Add_Tick({
        if (-not $script:updateProcess -or -not $script:updateProcess.HasExited -or -not $script:updateOutput.IsCompleted -or -not $script:updateError.IsCompleted) { return }
        $updateTimer.Stop()
        $proc = $script:updateProcess
        $script:updateProcess = $null
        try {
            $result = $script:updateOutput.Result | ConvertFrom-Json
            if (-not $result.Success) { throw [string]$result.Error }
            if ($proc.ExitCode -ne 0) { throw 'The update worker stopped unexpectedly.' }
            if ($script:updateDownloading) {
                # Recheck the downloaded hash immediately before starting MSI.
                [void](Start-ScoutBuilderUpdateInstaller -Path $result.Data.Path -Sha256 $result.Data.Sha256)
                $script:updateDownloading = $false
                $form.Close()
            }
            else {
                $script:availableUpdate = $result.Data.Update
                $updateStatus.Text = if ($result.Data.UpdateAvailable) { 'Builder ' + $result.Data.LatestVersion + ' is available.' } else { 'Builder is up to date (' + $builderVersion + ').' }
            }
        }
        catch {
            $updateStatus.Text = 'Update unavailable. Try again later.'
            Write-Log ('Updates: ' + $_.Exception.Message)
        }
        finally {
            $proc.Dispose()
            $script:updateDownloading = $false
            if (-not $form.IsDisposed) { Set-Busy ($null -ne $script:process); Update-BuilderLayout }
        }
    })
$btnUpdateCheck.Add_Click({ Start-BuilderUpdate 'Check' })
$btnUpdateInstall.Add_Click({
        if (-not $script:availableUpdate -or $script:process -or $script:updateProcess) { return }
        $answer = [System.Windows.Forms.MessageBox]::Show(
            ('Download and install EVAC Builder {0}? Builder will close and setup will guide the upgrade. Your build files are kept. Windows may ask for administrator approval.' -f $script:availableUpdate.Version),
            'Update EVAC Builder', 'YesNo', 'Question')
        if ($answer -eq 'Yes') { Start-BuilderUpdate 'Download' }
    })

function Show-AdkLicense($packages) {
    $dialog = New-Object System.Windows.Forms.Form
    $dialog.Text = 'Microsoft license terms'
    $dialog.Size = New-Object System.Drawing.Size(740, 640)
    $dialog.MinimumSize = New-Object System.Drawing.Size(650, 480)
    $dialog.StartPosition = 'CenterParent'
    $dialog.Font = $form.Font
    $layout = New-Object System.Windows.Forms.TableLayoutPanel
    $layout.Dock = 'Fill'; $layout.ColumnCount = 1; $layout.RowCount = 4
    $layout.Padding = New-Object System.Windows.Forms.Padding(12)
    [void]$layout.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 100)))
    foreach ($kind in @('AutoSize', 'Percent', 'AutoSize', 'AutoSize')) {
        [void]$layout.RowStyles.Add((New-Object System.Windows.Forms.RowStyle($kind, 100)))
    }
    $description = New-Label ('Microsoft license terms for: ' + (($packages | ForEach-Object Name) -join ' and ') + '. Windows may ask for administrator approval after you accept.') 0 0
    $description.MaximumSize = New-Object System.Drawing.Size(670, 0)
    $layout.Controls.Add($description, 0, 0)
    $terms = New-Object System.Windows.Forms.RichTextBox
    $terms.ReadOnly = $true; $terms.Dock = 'Fill'; $terms.BackColor = [Drawing.Color]::White
    # Both pinned Microsoft bootstrapper files contain these identical terms.
    $terms.LoadFile($packages[0].LicensePath)
    $layout.Controls.Add($terms, 0, 1)
    $accept = New-Object System.Windows.Forms.CheckBox
    $accept.Text = 'I accept Microsoft''s license terms for the components listed above.'
    $accept.AutoSize = $true; $accept.Checked = $false
    $layout.Controls.Add($accept, 0, 2)
    $buttons = New-Object System.Windows.Forms.FlowLayoutPanel
    $buttons.AutoSize = $true; $buttons.Dock = 'Fill'; $buttons.FlowDirection = 'RightToLeft'
    $install = New-Button 'Accept and install' 0 0 140
    $install.Enabled = $false; $install.DialogResult = 'OK'
    $cancel = New-Button 'Cancel' 0 0 90; $cancel.DialogResult = 'Cancel'
    $buttons.Controls.AddRange(@($install, $cancel))
    $accept.Add_CheckedChanged({ $install.Enabled = $accept.Checked })
    $layout.Controls.Add($buttons, 0, 3)
    $dialog.Controls.Add($layout); $dialog.AcceptButton = $install; $dialog.CancelButton = $cancel
    try { return $dialog.ShowDialog($form) -eq 'OK' -and $accept.Checked }
    finally { $dialog.Dispose() }
}

$adkSetupTimer = New-Object System.Windows.Forms.Timer
$adkSetupTimer.Interval = 300
function Start-AdkSetup {
    if ($script:process -or $script:adkSetupProcess -or $script:updateDownloading) { return }
    $script:adkSetupSession = Join-Path (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'EVAC\AdkSetup') ([guid]::NewGuid().ToString('N'))
    $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $buildRoot 'Invoke-ScoutAdkSetup.ps1'), '-Action', 'Prepare', '-SessionRoot', $script:adkSetupSession)
    if ($script:adkRootOverride) { $arguments += @('-AdkRoot', $script:adkRootOverride) }
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $info.Arguments = ConvertTo-ScoutProcessArgumentString -Argument $arguments
    $info.UseShellExecute = $false; $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true; $info.RedirectStandardError = $true
    try {
        $script:adkSetupProcess = [Diagnostics.Process]::Start($info)
        $script:adkSetupOutput = $script:adkSetupProcess.StandardOutput.ReadToEndAsync()
        $script:adkSetupError = $script:adkSetupProcess.StandardError.ReadToEndAsync()
        $script:adkSetupInstalling = $false
        Set-Busy $true
        Write-Log 'Downloading the required Microsoft setup packages and verifying their signatures. License terms will appear before installation.'
        $adkSetupTimer.Start()
    }
    catch { $script:adkSetupProcess = $null; Set-Busy $false; Write-Log ('Prerequisite setup: ' + $_.Exception.Message) }
}

$adkSetupTimer.Add_Tick({
        if (-not $script:adkSetupProcess -or -not $script:adkSetupProcess.HasExited) { return }
        if (-not $script:adkSetupInstalling -and (-not $script:adkSetupOutput.IsCompleted -or -not $script:adkSetupError.IsCompleted)) { return }
        $completed = $script:adkSetupProcess
        $script:adkSetupProcess = $null
        $adkSetupTimer.Stop()
        try {
            if ($script:adkSetupInstalling) {
                $result = Get-Content -LiteralPath (Join-Path $script:adkSetupSession 'result.json') -Raw | ConvertFrom-Json
                if (-not $result.Success) { throw [string]$result.Error }
                Write-Log $result.Data.Message
                Update-Prerequisite
            }
            else {
                $result = $script:adkSetupOutput.Result | ConvertFrom-Json
                if (-not $result.Success) { throw [string]$result.Error }
                $packages = @($result.Data.Packages)
                if ($packages.Count -eq 0) { Update-Prerequisite; Write-Log 'ADK and WinPE are already installed.' }
                elseif (Show-AdkLicense $packages) {
                    $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', (Join-Path $buildRoot 'Invoke-ScoutAdkSetup.ps1'), '-Action', 'Install', '-SessionRoot', $script:adkSetupSession, '-AdkRoot', $result.Data.AdkRoot, '-LicensesAccepted')
                    $script:adkSetupProcess = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -Verb RunAs -WindowStyle Hidden -ArgumentList (ConvertTo-ScoutProcessArgumentString -Argument $arguments) -PassThru -ErrorAction Stop
                    $script:adkSetupInstalling = $true
                    Write-Log 'Installing the required Microsoft components. This may take several minutes. Windows will not be restarted automatically.'
                    $adkSetupTimer.Start()
                }
                else { Write-Log 'License terms were not accepted. Nothing was installed.' }
            }
        }
        catch { Write-Log ('Prerequisite setup: ' + $_.Exception.Message) }
        finally {
            $completed.Dispose()
            if (-not $script:adkSetupProcess) { $script:adkSetupInstalling = $false }
            Set-Busy ($null -ne $script:process)
        }
    })

$form.Add_FormClosing({
        param($sender, $e)
        if ($script:adkSetupInstalling) {
            $e.Cancel = $true
            [void][System.Windows.Forms.MessageBox]::Show('Wait for Microsoft prerequisite setup to finish before closing.', 'Setup running', 'OK', 'Information')
            return
        }
        if ($script:updateDownloading) {
            $e.Cancel = $true
            [void][System.Windows.Forms.MessageBox]::Show('Wait for the update download to finish before closing.', 'Update downloading', 'OK', 'Information')
            return
        }
        if (($script:process -and -not $script:process.HasExited) -or $script:scriptUpdateProcess) {
            $e.Cancel = $true
            [void][System.Windows.Forms.MessageBox]::Show('A build is running. Wait for it to finish before closing.', 'Build running', 'OK', 'Information')
        }
    })

function Update-ScriptSelection {
    $selected = [pscustomobject]@{ Root = $builderRoot; Version = $null; Source = 'InstalledBaseline'; Warning = $null }
    if ($layout.IsInstalled) { $selected = Resolve-ScoutScriptSet $builderRoot $builderVersion }
    $newLease = $null
    try {
        $newLease = Open-ScoutScriptSetLease $selected.Root
        if ($newLease) { [void](Test-ScoutScriptDirectory $selected.Root $selected.Version) }
    }
    catch {
        if ($newLease) { $newLease.Dispose() }
        $newLease = $null
        $selected.Root = $builderRoot
        $selected.Warning = $_.Exception.Message
    }
    if ($script:scriptSetLease) { $script:scriptSetLease.Dispose() }
    $script:scriptSetLease = $newLease
    $script:scriptSetRoot = $selected.Root
    $script:buildScript = Join-Path $scriptSetRoot 'build/Invoke-ScoutBuild.ps1'
    $script:selectedScriptVersion = $selected.Version
    if ($selected.Warning) { Write-Log ('Using installed baseline: ' + $selected.Warning) }
}

function Show-ScriptUpdateOffer([string]$version) {
    $offer = New-Object Windows.Forms.Form
    $offer.Text = 'Script update'
    $offer.Size = New-Object Drawing.Size(380, 150)
    $offer.StartPosition = 'CenterParent'
    $offer.Controls.Add((New-Label ('Scripts ' + $version + ' available') 15 15))
    $apply = New-Button 'Apply' 130 55 100
    $later = New-Button 'Later' 240 55 100
    $apply.DialogResult = 'OK'; $later.DialogResult = 'Cancel'
    $offer.Controls.AddRange(@($apply, $later))
    $offer.CancelButton = $later
    try { $offer.ShowDialog($form) -eq 'OK' } finally { $offer.Dispose() }
}

function Start-ScriptUpdateCheck {
    if ($script:scriptUpdateProcess) { return }
    $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
        (Join-Path $buildRoot 'Invoke-ScoutScriptSetUpdate.ps1'), '-Action', 'Check')
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
    $info.Arguments = ConvertTo-ScoutProcessArgumentString $arguments
    $info.UseShellExecute = $false; $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true; $info.RedirectStandardError = $true
    $script:scriptUpdateApplying = $false
    try {
        $script:scriptUpdateProcess = [Diagnostics.Process]::Start($info)
        $script:scriptUpdateOutput = $script:scriptUpdateProcess.StandardOutput.ReadToEndAsync()
        $script:scriptUpdateError = $script:scriptUpdateProcess.StandardError.ReadToEndAsync()
        $script:scriptUpdateStarted = [DateTime]::UtcNow
        Set-Busy $true
        $scriptUpdateTimer.Start()
    }
    catch { Write-Log ('Script check unavailable: ' + $_.Exception.Message); Complete-ScriptUpdate }
}

function Complete-ScriptUpdate {
    $script:scriptUpdateProcess = $null
    $scriptUpdateTimer.Stop()
    Update-Prerequisite
    Set-Busy $false
    if ($null -ne $script:pendingBuild) {
        $review = [bool]$script:pendingBuild
        $script:pendingBuild = $null
        Start-BuildProcess $review $true
    }
}

function Receive-ScriptUpdate {
    if ($script:scriptUpdateHandling) { return }
    $proc = $script:scriptUpdateProcess
    if (-not $proc) { return }
    if (-not $script:scriptUpdateApplying -and ([DateTime]::UtcNow - $script:scriptUpdateStarted).TotalSeconds -gt 240) { $proc.Kill() }
    if (-not $proc.HasExited) { return }
    # ShowDialog and elevation both pump Windows messages. Stop polling before
    # either can re-enter this handler for the same completed check worker.
    $script:scriptUpdateHandling = $true
    $scriptUpdateTimer.Stop()
    try {
        if ($script:scriptUpdateApplying) {
            if ($proc.ExitCode -ne 0) { Write-Log 'Script update was not applied. Keeping the local set.' }
        }
        else {
            if ($proc.ExitCode -ne 0) { throw 'The script check worker stopped.' }
            $result = $script:scriptUpdateOutput.GetAwaiter().GetResult() | ConvertFrom-Json
            Write-Log $result.Message
            if ($result.Status -eq 'Available' -and (Show-ScriptUpdateOffer $result.Version)) {
                $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
                    (Join-Path $buildRoot 'Invoke-ScoutScriptSetUpdate.ps1'), '-Action', 'Apply', '-Version', $result.Version)
                $script:scriptUpdateApplying = $true
                $script:scriptUpdateProcess = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe') -Verb RunAs -WindowStyle Hidden -PassThru -ArgumentList (ConvertTo-ScoutProcessArgumentString $arguments)
                $scriptUpdateTimer.Start()
                return
            }
        }
    }
    catch { Write-Log ('Script check/update unavailable: ' + $_.Exception.Message) }
    finally { $proc.Dispose(); $script:scriptUpdateHandling = $false }
    Complete-ScriptUpdate
}

$scriptUpdateTimer = New-Object Windows.Forms.Timer
$scriptUpdateTimer.Interval = 200
$scriptUpdateTimer.Add_Tick({ Receive-ScriptUpdate })

$form.Add_Shown({
        Update-Prerequisite; Update-UsbList
        if ($SetupPrerequisites -and -not $script:prereq.Ready) { Start-AdkSetup }
        else { Start-BuilderUpdate 'Check' }
        if ($layout.IsInstalled) { Start-ScriptUpdateCheck }
    })

if ($SmokeTest) {
    Update-Prerequisite
    $form.Dispose()
    $timer.Dispose()
    $updateTimer.Dispose()
    $adkSetupTimer.Dispose()
    $scriptUpdateTimer.Dispose()
    if ($script:scriptSetLease) { $script:scriptSetLease.Dispose() }
    return
}

# Let Windows Installer detect the open Builder when a manually downloaded MSI
# replaces it. Release the file when the window closes so the upgrade can proceed.
$builderSourceLease = [IO.File]::Open($PSCommandPath, 'Open', 'Read', 'Read')
try { [void]$form.ShowDialog() }
finally { $builderSourceLease.Dispose() }
$timer.Dispose()
$updateTimer.Dispose()
$adkSetupTimer.Dispose()
if ($script:adkSetupProcess) {
    if (-not $script:adkSetupProcess.HasExited) { $script:adkSetupProcess.Kill() }
    $script:adkSetupProcess.Dispose()
}
if ($script:updateProcess) {
    if (-not $script:updateProcess.HasExited) { $script:updateProcess.Kill() }
    $script:updateProcess.Dispose()
}
$form.Dispose()

$scriptUpdateTimer.Dispose()
if ($script:scriptSetLease) { $script:scriptSetLease.Dispose() }
