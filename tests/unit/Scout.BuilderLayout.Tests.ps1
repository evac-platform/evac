#Requires -Version 5.1

Describe 'Scout Builder prerequisite layout' -Skip:($env:OS -ne 'Windows_NT') {
    BeforeAll {
        $root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
        $source = Get-Content (Join-Path $root 'build/Start-EvacBuilder.ps1') -Raw
        # Construct the real UI and handlers without entering the modal loop or
        # discovering host USB devices. Prerequisite discovery is mocked below.
        $source = $source.Substring(0, $source.IndexOf('$form.Add_Shown('))
        $source = $source.Replace('$buildRoot = $PSScriptRoot', ('$buildRoot = ''' + $root.Replace("'", "''") + '/build'''))
        $script:builderUi = [scriptblock]::Create($source)
    }

    BeforeEach {
        . $script:builderUi
        Mock Get-ScoutAdkPrerequisiteStatus {
            [pscustomobject]@{
                AdkRoot = 'C:\Program Files (x86)\Windows Kits\10\Assessment and Deployment Kit'
                DeploymentToolsFound = $false; WinPeAddonFound = $false; Ready = $false
            }
        }
        Mock Invoke-ScoutBuilderInspection {
            [pscustomobject]@{
                Prerequisite = Get-ScoutAdkPrerequisiteStatus
                Adk = $null; BrokerReady = $false; BaseName = 'EVAC-Scout-1.2.0'
            }
        }
        Update-Prerequisite
        $form.Show()
        [System.Windows.Forms.Application]::DoEvents()
    }

    AfterEach {
        $form.Dispose()
        $timer.Dispose()
        $updateTimer.Dispose()
        $adkSetupTimer.Dispose()
        $scriptUpdateTimer.Dispose()
        if ($script:scriptSetLease) { $script:scriptSetLease.Dispose() }
    }

    It 'keeps all prerequisite actions visible below the complete missing-ADK message' {
        $status.Text | Should -Match 'NOT found'
        $status.Text | Should -Match 'not installed'
        $status.Bottom | Should -BeLessOrEqual $actions.Top
        foreach ($button in $actions.Controls) {
            $button.Visible | Should -BeTrue
            $actions.ClientRectangle.Contains($button.Bounds) | Should -BeTrue
        }
        $header.Bottom | Should -BeLessOrEqual $body.Top
        $header.ClientRectangle.Contains($actions.Bounds) | Should -BeTrue
        $btnDownload.Enabled | Should -BeTrue
    }

    It 'wraps prerequisite actions at the minimum window width without overlap' {
        $form.Size = $form.MinimumSize
        [System.Windows.Forms.Application]::DoEvents()
        $status.Bottom | Should -BeLessOrEqual $actions.Top
        foreach ($button in $actions.Controls) {
            $actions.ClientRectangle.Contains($button.Bounds) | Should -BeTrue
        }
        ($actions.Controls | Select-Object -ExpandProperty Top -Unique).Count | Should -BeGreaterThan 1
        $header.Bottom | Should -BeLessOrEqual $body.Top
        $header.ClientRectangle.Contains($actions.Bounds) | Should -BeTrue
        $body.AutoScroll | Should -BeTrue
    }

    It 'reflows long ADK paths and installed status after a recheck and resize' {
        $status.Text = ('ADK folder: C:\' + ('Long folder name\' * 20)) + "`r`nWindows ADK: NOT found.`r`nWindows PE add-on: NOT found."
        $form.Width = $form.MinimumSize.Width
        [System.Windows.Forms.Application]::DoEvents()
        $status.Bottom | Should -BeLessOrEqual $actions.Top
        $missingHeight = $header.Height
        $status.Text = "Windows ADK: found.`r`nWindows PE add-on: found.`r`nBuild helper: installed."
        $form.Width = 1100
        [System.Windows.Forms.Application]::DoEvents()
        $header.Height | Should -BeLessThan $missingHeight
        $status.Bottom | Should -BeLessOrEqual $actions.Top
        foreach ($button in $actions.Controls) {
            $actions.ClientRectangle.Contains($button.Bounds) | Should -BeTrue
        }
        $header.ClientRectangle.Contains($actions.Bounds) | Should -BeTrue
    }

    It 'keeps the actions accessible with larger text at the minimum width' {
        $form.Font = New-Object System.Drawing.Font('Segoe UI', 14)
        $form.Size = $form.MinimumSize
        Update-BuilderLayout
        [System.Windows.Forms.Application]::DoEvents()
        $status.Bottom | Should -BeLessOrEqual $actions.Top
        foreach ($button in $actions.Controls) {
            $actions.ClientRectangle.Contains($button.Bounds) | Should -BeTrue
        }
        $header.ClientRectangle.Contains($actions.Bounds) | Should -BeTrue
        $header.Bottom | Should -BeLessOrEqual $body.Top
    }

    It 'keeps update controls visible and disables installation during a build' {
        $btnUpdateInstall.Visible | Should -BeFalse
        $form.Size = $form.MinimumSize
        Update-BuilderLayout
        $header.ClientRectangle.Contains($updateActions.Bounds) | Should -BeTrue
        foreach ($button in @($btnUpdateCheck, $btnUpdateInstall)) {
            $updateActions.ClientRectangle.Contains($button.Bounds) | Should -BeTrue
        }
        $script:availableUpdate = [pscustomobject]@{ Version = '9.0.0' }
        Set-Busy $true
        $btnUpdateCheck.Enabled | Should -BeFalse
        $btnUpdateInstall.Enabled | Should -BeFalse
        Set-Busy $false
        $btnUpdateCheck.Enabled | Should -BeTrue
        $btnUpdateInstall.Enabled | Should -BeTrue
        $btnUpdateInstall.Visible | Should -BeTrue
    }

    It 'discovers Chromium from the Builder root and selects native Wi-Fi without legacy prep' {
        $builderRoot = Join-Path $TestDrive 'bundle-shell'
        $scriptSetRoot = Join-Path $TestDrive 'bundle-payload'
        foreach ($location in @($builderRoot, $scriptSetRoot)) {
            foreach ($bundle in @(
                @{ Path = 'bundles/portable-chromium'; Manifest = 'chromium-package.json' },
                @{ Path = 'work/wlan-package/bundle'; Manifest = 'wlan-package.json' }
            )) {
                $directory = Join-Path $location $bundle.Path
                [void][IO.Directory]::CreateDirectory($directory)
                Set-Content (Join-Path $directory $bundle.Manifest) '{}'
            }
        }
        $chkBrowser.Checked = $true
        $chkWireless.Checked = $true
        $script:chromiumRoot | Should -Be (Join-Path $builderRoot 'bundles/portable-chromium')
        $chkWireless.Checked | Should -BeTrue
        $script:wlanRoot | Should -BeNullOrEmpty
    }

    It 'disables building after inspection fails instead of retaining stale readiness' {
        Mock Invoke-ScoutBuilderInspection { throw 'fixture worker failure' }
        $script:adkFound = $true
        $script:brokerReady = $true
        Update-Prerequisite
        $script:adkFound | Should -BeFalse
        $script:brokerReady | Should -BeFalse
        $status.Text | Should -Match 'fixture worker failure'
        $status.Visible | Should -BeTrue
        (Get-RequestProblem) -join ' ' | Should -Match 'could not resolve'
    }

    It 'hides completed ADK actions and leaves only missing helper setup' {
        Mock Get-ScoutAdkPrerequisiteStatus {
            [pscustomobject]@{ AdkRoot = 'C:\ADK'; DeploymentToolsFound = $true; WinPeAddonFound = $true; Ready = $true }
        }
        Mock Invoke-ScoutBuilderInspection {
            [pscustomobject]@{
                Prerequisite = Get-ScoutAdkPrerequisiteStatus
                Adk = [pscustomobject]@{ BaseWim = 'C:\ADK\winpe.wim'; DetectedAdkVersion = '10.1.26100.2454' }
                BrokerReady = $false; BaseName = 'EVAC-Scout-1.2.0'
            }
        }
        Update-Prerequisite
        $btnDownload.Visible | Should -BeFalse
        $btnInstall.Visible | Should -BeFalse
        $btnLocate.Visible | Should -BeFalse
        $btnBroker.Visible | Should -BeTrue
        $btnCheck.Visible | Should -BeTrue
    }

    It 'keeps installation disabled until the user accepts the displayed license' {
        $licensePath = Join-Path $TestDrive 'license.rtf'
        Set-Content -LiteralPath $licensePath -Value '{\rtf1\ansi Test license terms.}'
        $script:licenseState = $null
        $licenseTimer = New-Object System.Windows.Forms.Timer
        $licenseTimer.Interval = 100
        $licenseTimer.Add_Tick({
            $licenseDialog = @([System.Windows.Forms.Application]::OpenForms | Where-Object Text -eq 'Microsoft license terms')[0]
            if ($licenseDialog) {
                $licenseLayout = $licenseDialog.Controls[0]
                $script:licenseState = [pscustomobject]@{ Checked = $licenseLayout.Controls[2].Checked; Enabled = $licenseLayout.Controls[3].Controls[0].Enabled; Text = $licenseLayout.Controls[1].Text }
                $licenseDialog.DialogResult = 'Cancel'
                $licenseDialog.Close()
            }
        })
        try {
            $licenseTimer.Start()
            $accepted = Show-AdkLicense @([pscustomobject]@{ Name = 'Windows ADK'; LicensePath = $licensePath })
            $accepted | Should -BeFalse
            $script:licenseState.Checked | Should -BeFalse
            $script:licenseState.Enabled | Should -BeFalse
            $script:licenseState.Text | Should -Match 'Test license terms'
        }
        finally { $licenseTimer.Stop(); $licenseTimer.Dispose() }
    }

    It 'disables builds and updates while prerequisite setup is in progress' {
        $script:adkSetupProcess = [pscustomobject]@{ Id = 123 }
        try {
            Set-Busy $false
            $btnBuild.Enabled | Should -BeFalse
            $btnDownload.Enabled | Should -BeFalse
            $btnUpdateCheck.Enabled | Should -BeFalse
        }
        finally { $script:adkSetupProcess = $null }
    }

    It 'requires an explicit Apply choice and lets Later decline the script offer' {
        foreach ($choice in @('Later', 'Apply')) {
            $script:offerChoice = $choice
            $script:offerLabel = $null
            $offerTimer = New-Object System.Windows.Forms.Timer
            $offerTimer.Interval = 100
            $offerTimer.Add_Tick({
                $dialog = @([Windows.Forms.Application]::OpenForms | Where-Object Text -eq 'Script update')
                if ($dialog.Count -eq 0) { return }
                $script:offerLabel = $dialog[0].Controls[0].Text
                $button = @($dialog[0].Controls | Where-Object Text -eq $script:offerChoice)[0]
                $button.PerformClick()
            })
            try {
                $offerTimer.Start()
                $accepted = Show-ScriptUpdateOffer '1.2.1'
                $accepted | Should -Be ($choice -eq 'Apply')
                $script:offerLabel | Should -Be 'Scripts 1.2.1 available'
            }
            finally { $offerTimer.Stop(); $offerTimer.Dispose() }
        }
    }

    It 'keeps one real update offer open across multiple polling intervals' {
        $script:scriptUpdateApplying = $false
        $script:scriptUpdateStarted = [DateTime]::UtcNow
        $script:checkDisposals = 0
        $worker = [pscustomobject]@{ HasExited=$true; ExitCode=0 }
        $worker | Add-Member ScriptMethod Dispose { $script:checkDisposals++ }
        $script:scriptUpdateProcess = $worker
        $completion = New-Object 'Threading.Tasks.TaskCompletionSource[string]'
        $completion.SetResult('{"Status":"Available","Version":"1.2.1.1","Message":"Scripts 1.2.1.1 available"}')
        $script:scriptUpdateOutput = $completion.Task
        $script:maxOffers = 0
        $script:pollingDuringOffer = $false
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $observer = New-Object Windows.Forms.Timer
        $observer.Interval = 50
        $observer.Add_Tick({
            $dialogs = @([Windows.Forms.Application]::OpenForms | Where-Object Text -eq 'Script update')
            $script:maxOffers = [Math]::Max($script:maxOffers, $dialogs.Count)
            if ($dialogs.Count -gt 0 -and $scriptUpdateTimer.Enabled) { $script:pollingDuringOffer = $true }
            # A broken handler is bounded at two dialogs rather than flooding
            # the desktop. Otherwise leave the real dialog open for many ticks.
            if ($dialogs.Count -ge 2 -or $watch.ElapsedMilliseconds -gt 1000) {
                [array]::Reverse($dialogs)
                foreach ($dialog in $dialogs) { $dialog.DialogResult = 'Cancel'; $dialog.Close() }
            }
        })
        try {
            $observer.Start()
            $scriptUpdateTimer.Start()
            while ($script:scriptUpdateProcess -and $watch.ElapsedMilliseconds -lt 5000) {
                [Windows.Forms.Application]::DoEvents()
                Start-Sleep -Milliseconds 10
            }
            $script:maxOffers | Should -Be 1
            $script:pollingDuringOffer | Should -BeFalse
            $script:checkDisposals | Should -Be 1
            $script:scriptUpdateProcess | Should -BeNullOrEmpty
            $scriptUpdateTimer.Enabled | Should -BeFalse
            $script:scriptUpdateHandling | Should -BeFalse
        }
        finally { $observer.Stop(); $observer.Dispose(); $watch.Stop(); $scriptUpdateTimer.Stop() }
    }

    It 'resumes polling only for the accepted Apply worker and completes it once' {
        $script:scriptUpdateApplying = $false
        $script:scriptUpdateStarted = [DateTime]::UtcNow
        $worker = [pscustomobject]@{ HasExited=$true; ExitCode=0 }
        $worker | Add-Member ScriptMethod Dispose { }
        $script:scriptUpdateProcess = $worker
        $completion = New-Object 'Threading.Tasks.TaskCompletionSource[string]'
        $completion.SetResult('{"Status":"Available","Version":"1.2.1.1","Message":"Scripts available"}')
        $script:scriptUpdateOutput = $completion.Task
        $script:applyDisposals = 0
        $script:applyWorker = [pscustomobject]@{ HasExited=$false; ExitCode=0 }
        $script:applyWorker | Add-Member ScriptMethod Dispose { $script:applyDisposals++ }
        Mock Show-ScriptUpdateOffer {
            $scriptUpdateTimer.Enabled | Should -BeFalse
            $script:scriptUpdateHandling | Should -BeTrue
            # Simulate a queued callback during the modal message loop.
            Receive-ScriptUpdate
            return $true
        }
        Mock Start-Process {
            $scriptUpdateTimer.Enabled | Should -BeFalse
            $script:scriptUpdateHandling | Should -BeTrue
            Receive-ScriptUpdate
            $script:applyWorker
        }
        $scriptUpdateTimer.Start()
        Receive-ScriptUpdate
        $script:scriptUpdateProcess | Should -Be $script:applyWorker
        $scriptUpdateTimer.Enabled | Should -BeTrue
        $script:scriptUpdateHandling | Should -BeFalse
        Should -Invoke Show-ScriptUpdateOffer -Exactly 1
        Should -Invoke Start-Process -Exactly 1 -ParameterFilter { $Verb -eq 'RunAs' -and $WindowStyle -eq 'Hidden' }
        $script:applyWorker.HasExited = $true
        Receive-ScriptUpdate
        $script:applyDisposals | Should -Be 1
        $script:scriptUpdateProcess | Should -BeNullOrEmpty
        $scriptUpdateTimer.Enabled | Should -BeFalse
        Should -Invoke Show-ScriptUpdateOffer -Exactly 1
    }

    It 'stops polling and returns to the local set when elevation is cancelled' {
        $script:scriptUpdateApplying = $false
        $script:scriptUpdateStarted = [DateTime]::UtcNow
        $script:checkDisposals = 0
        $worker = [pscustomobject]@{ HasExited=$true; ExitCode=0 }
        $worker | Add-Member ScriptMethod Dispose { $script:checkDisposals++ }
        $script:scriptUpdateProcess = $worker
        $completion = New-Object 'Threading.Tasks.TaskCompletionSource[string]'
        $completion.SetResult('{"Status":"Available","Version":"1.2.1.1","Message":"Scripts available"}')
        $script:scriptUpdateOutput = $completion.Task
        Mock Show-ScriptUpdateOffer { $true }
        Mock Start-Process { throw 'Elevation cancelled by user.' }
        $scriptUpdateTimer.Start()
        Receive-ScriptUpdate
        $script:checkDisposals | Should -Be 1
        $script:scriptUpdateProcess | Should -BeNullOrEmpty
        $scriptUpdateTimer.Enabled | Should -BeFalse
        $script:scriptUpdateHandling | Should -BeFalse
        $log.Text | Should -Match 'Elevation cancelled by user'
        Should -Invoke Start-Process -Exactly 1
    }

    It 'collapses prerequisite actions when everything is installed and restores them if needed' {
        Mock Get-ScoutAdkPrerequisiteStatus {
            [pscustomobject]@{ AdkRoot = 'C:\ADK'; DeploymentToolsFound = $true; WinPeAddonFound = $true; Ready = $true }
        }
        Mock Invoke-ScoutBuilderInspection {
            [pscustomobject]@{
                Prerequisite = Get-ScoutAdkPrerequisiteStatus
                Adk = [pscustomobject]@{ BaseWim = 'C:\ADK\winpe.wim'; DetectedAdkVersion = '10.1.26100.2454' }
                BrokerReady = $true; BaseName = 'EVAC-Scout-1.2.0'
            }
        }
        $missingHeight = $header.Height
        Update-Prerequisite
        [System.Windows.Forms.Application]::DoEvents()
        $status.Visible | Should -BeFalse
        $status.Text | Should -BeNullOrEmpty
        $scriptStatus.Visible | Should -BeTrue
        $actions.Visible | Should -BeFalse
        $header.Height | Should -BeLessThan $missingHeight
        $btnUpdateCheck.Visible | Should -BeTrue
        Mock Get-ScoutAdkPrerequisiteStatus {
            [pscustomobject]@{ AdkRoot = 'C:\ADK'; DeploymentToolsFound = $true; WinPeAddonFound = $false; Ready = $false }
        }
        Mock Invoke-ScoutBuilderInspection {
            [pscustomobject]@{ Prerequisite = Get-ScoutAdkPrerequisiteStatus; Adk = $null; BrokerReady = $true; BaseName = 'EVAC-Scout-1.2.0' }
        }
        Update-Prerequisite
        $actions.Visible | Should -BeTrue
        $btnDownload.Visible | Should -BeTrue
        $btnInstall.Visible | Should -BeTrue
        $btnBroker.Visible | Should -BeFalse
        $status.Visible | Should -BeTrue
        $status.Text | Should -Match 'NOT found'
        $status.Text | Should -Not -Match 'ADK folder:|: found|: installed'
    }
}
