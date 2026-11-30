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
        Mock Test-ScoutElevationBrokerAvailable { $false }
        Mock Get-ScoutAdkPrerequisiteStatus {
            [pscustomobject]@{
                AdkRoot = 'C:\Program Files (x86)\Windows Kits\10\Assessment and Deployment Kit'
                DeploymentToolsFound = $false; WinPeAddonFound = $false; Ready = $false
            }
        }
        Mock Resolve-ScoutAdkEnvironment { throw 'ADK is not installed.' }
        Update-Prerequisite
        $form.Show()
        [System.Windows.Forms.Application]::DoEvents()
    }

    AfterEach {
        $form.Dispose()
        $timer.Dispose()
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
}
