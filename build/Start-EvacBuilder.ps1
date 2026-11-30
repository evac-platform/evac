#Requires -Version 5.1
<#
.SYNOPSIS
EVAC Builder: a small window for building EVAC Scout from the installed
Windows ADK WinPE add-on.

.DESCRIPTION
The window collects options, then runs build/Invoke-ScoutBuild.ps1 exactly as
the command line would. "Review plan" runs it with -WhatIf (nothing is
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
    [switch]$SmokeTest
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$buildRoot = $PSScriptRoot
Import-Module (Join-Path $buildRoot 'Scout.BuildValidation.psm1') -Force
Import-Module (Join-Path $buildRoot 'Scout.BuildElevationBroker.psm1') -Force
Import-Module (Join-Path $buildRoot 'Scout.BuilderModel.psm1') -Force
$buildScript = Join-Path $buildRoot 'Invoke-ScoutBuild.ps1'

$script:adkRootOverride = $null
$script:adk = $null
$script:adkFound = $false
$script:adkVersion = $null
$script:prereq = $null
$brokerReady = $false
$adkDownloadPage = 'https://learn.microsoft.com/windows-hardware/get-started/adk-install'

function Update-Prerequisite {
    $script:brokerReady = $false
    try { $script:brokerReady = [bool](Test-ScoutElevationBrokerAvailable) } catch { $script:brokerReady = $false }
    $script:prereq = if ($script:adkRootOverride) { Get-ScoutAdkPrerequisiteStatus -AdkRoot $script:adkRootOverride } else { Get-ScoutAdkPrerequisiteStatus }
    $script:adk = $null
    $script:adkVersion = $null
    try { $script:adk = Resolve-ScoutAdkEnvironment -AdkRoot $script:prereq.AdkRoot } catch { $script:adk = $null }
    if ($script:adk) { $script:adkVersion = [string]$script:adk.DetectedAdkVersion }
    $script:adkFound = $script:prereq.Ready -and ($null -ne $script:adk)
    $notes = New-Object System.Collections.Generic.List[string]
    $notes.Add('ADK folder: ' + $script:prereq.AdkRoot)
    if ($script:prereq.DeploymentToolsFound) { $notes.Add('Windows ADK (Deployment Tools): found' + $(if ($script:adkVersion) { " (version $script:adkVersion)" } else { '' }) + '.') }
    else { $notes.Add('Windows ADK (Deployment Tools): NOT found.') }
    if ($script:prereq.WinPeAddonFound) { $notes.Add('Windows PE add-on for the ADK: found.') }
    else { $notes.Add('Windows PE add-on for the ADK: NOT found. It is a separate Microsoft download that is installed after the ADK.') }
    if (-not $script:prereq.Ready) { $notes.Add('Use "Download prerequisites" to open Microsoft''s page, install both, then click "Check again".') }
    if ($script:brokerReady) { $notes.Add('Build helper (elevation broker): installed.') }
    else { $notes.Add('Build helper (elevation broker): not installed. Click "Install build helper..." (one time, asks for administrator approval), then "Check again".') }
    $status.Text = $notes -join [Environment]::NewLine
    if ($script:adkFound -and ([string]::IsNullOrWhiteSpace($txtWim.Text) -or $txtWim.Text -ne $script:adk.BaseWim)) { $txtWim.Text = $script:adk.BaseWim }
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
$form.Text = 'EVAC Builder'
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
$txtName = New-TextBox 12 198 300 (Get-ScoutBuilderDefaultBaseName -PlatformRoot (Split-Path $buildRoot -Parent))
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
$repositoryRoot = Split-Path -Parent $buildRoot
$layout = Get-ScoutBuilderDataRoot -PlatformRoot $repositoryRoot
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
$header.RowCount = 2
$header.Padding = New-Object System.Windows.Forms.Padding(12, 10, 12, 6)
[void]$header.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Absolute', 720)))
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
$btnDownload = New-Button 'Download prerequisites' 12 74 170
$btnInstall = New-Button 'I''ve downloaded it - install' 192 74 190
$btnCheck = New-Button 'Check again' 392 74 110
$btnLocate = New-Button 'Locate ADK folder...' 512 74 150
$btnBroker = New-Button 'Install build helper...' 672 74 170
foreach ($button in @($btnDownload, $btnInstall, $btnCheck, $btnLocate, $btnBroker)) {
    $button.AutoSize = $true
    $button.MinimumSize = New-Object System.Drawing.Size($button.Width, 28)
    $button.Margin = New-Object System.Windows.Forms.Padding(0, 0, 8, 6)
    [void]$actions.Controls.Add($button)
}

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
    foreach ($c in @($btnReview, $btnBuild, $btnUsbCopy, $btnUsbRefresh, $btnWim, $btnOut, $chkBrowser, $chkWireless)) {
        $c.Enabled = -not $busy
    }
    $form.UseWaitCursor = $busy
}

function Get-RequestProblem {
    $check = Test-ScoutBuilderRequest -SourceWim $txtWim.Text -OutputFolder $txtOut.Text `
        -BaseName $txtName.Text -CreateIso $chkIso.Checked -ChromiumRoot $script:chromiumRoot -WlanRoot $script:wlanRoot
    $extra = @()
    if (-not $script:prereq.Ready) { $extra += ('Missing from Microsoft: ' + ($script:prereq.Missing -join '; ')) }
    if (-not $script:brokerReady) { $extra += 'The build helper (elevation broker) is not installed.' }
    @($extra) + @($check.Problems)
}

function Start-BuildProcess([bool]$review) {
    $problems = Get-RequestProblem
    if ($problems.Count -gt 0) {
        [void][System.Windows.Forms.MessageBox]::Show(($problems -join [Environment]::NewLine), 'Cannot start', 'OK', 'Warning')
        return
    }
    if (-not (Test-Path -LiteralPath $txtOut.Text)) { [void](New-Item -ItemType Directory -Path $txtOut.Text -Force) }
    $arguments = ConvertTo-ScoutBuildArgumentList -BuildScriptPath $buildScript -SourceWim $txtWim.Text `
        -OutputFolder $txtOut.Text -BaseName $txtName.Text -CreateIso $chkIso.Checked `
        -ChromiumRoot $script:chromiumRoot -WlanRoot $script:wlanRoot -WorkRoot $layout.WorkRoot -ReplaceExisting:$chkReplace.Checked -Review:$review
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.FileName = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $info.Arguments = ConvertTo-ScoutProcessArgumentString -Argument $arguments
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $log.Clear()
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
    if ($cmbUsb.Items.Count -gt 0) { $cmbUsb.SelectedIndex = 0 }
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
        $bundle = Get-ScoutOptionalBundle -Kind Browser -RepositoryRoot $repositoryRoot
        if ($bundle.Found) { $script:chromiumRoot = $bundle.Path; Write-Log "Portable browser: using $($bundle.Path)"; return }
        [void][System.Windows.Forms.MessageBox]::Show(
            ("No prepared portable browser was found at:`r`n{0}`r`n`r`nEVAC never downloads a browser. Place the pinned browser ZIP and its license files in the work folder and prepare it with tools\Prepare-ScoutChromium.ps1 (see docs\portable-chromium.md), then tick this box again." -f $bundle.DefaultPath),
            'Portable browser not prepared', 'OK', 'Information')
        $chkBrowser.Checked = $false
    })
$chkWireless.Add_CheckedChanged({
        if (-not $chkWireless.Checked) { $script:wlanRoot = ''; return }
        $bundle = Get-ScoutOptionalBundle -Kind Wireless -RepositoryRoot $repositoryRoot -DataRoot $dataRootArgument
        if (-not $bundle.Found) {
            $answer = [System.Windows.Forms.MessageBox]::Show(
                "Wireless support has not been prepared yet.`r`n`r`nPrepare it now? This copies the Wi-Fi service files from this PC's own Windows installation into the project's ignored work folder. They stay on this PC and are never committed or shared.",
                'Prepare wireless support', 'YesNo', 'Question')
            if ($answer -ne 'Yes') { $chkWireless.Checked = $false; return }
            Write-Log 'Preparing wireless support from this PC...'
            $form.Refresh()
            $prep = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') `
                -ArgumentList (ConvertTo-ScoutProcessArgumentString -Argument @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $repositoryRoot 'tools\Prepare-ScoutWlan.ps1')) + $(if ($layout.IsInstalled) { @('-Destination', $layout.WlanDestination) } else { @() })) `
                -WindowStyle Hidden -Wait -PassThru
            $bundle = Get-ScoutOptionalBundle -Kind Wireless -RepositoryRoot $repositoryRoot -DataRoot $dataRootArgument
            if ($prep.ExitCode -ne 0 -or -not $bundle.Found) {
                [void][System.Windows.Forms.MessageBox]::Show('Wireless support could not be prepared. Run tools\Prepare-ScoutWlan.ps1 in a PowerShell window to see why.', 'Not prepared', 'OK', 'Warning')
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
        Start-Process $adkDownloadPage
        Write-Log 'Opened Microsoft''s ADK page. Download and install "Windows ADK", then the "Windows PE add-on for the ADK". EVAC does not download or bundle them.'
    })
$btnCheck.Add_Click({ Update-Prerequisite })
$btnBroker.Add_Click({
        $script = Join-Path $repositoryRoot 'broker\Install-EvacScoutElevationBroker.ps1'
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

$form.Add_FormClosing({
        param($sender, $e)
        if ($script:process -and -not $script:process.HasExited) {
            $e.Cancel = $true
            [void][System.Windows.Forms.MessageBox]::Show('A build is running. Wait for it to finish before closing.', 'Build running', 'OK', 'Information')
        }
    })

$form.Add_Shown({ Update-Prerequisite; Update-UsbList })

if ($SmokeTest) {
    Update-Prerequisite
    $form.Dispose()
    $timer.Dispose()
    return
}

[void]$form.ShowDialog()
$timer.Dispose()
$form.Dispose()
