#Requires -Version 5.1
Describe 'Unified setup options' -Skip:($env:OS -ne 'Windows_NT') {
    BeforeAll {
        $root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
        $source=Get-Content (Join-Path $root 'installer/Start-EvacSetup.ps1') -Raw
        $source=$source.Substring(0,$source.IndexOf('try{[void]$form.ShowDialog()}'))
        $start=$source.IndexOf('$session = ');$end=$source.IndexOf("`n",$start)
        $source=$source.Substring(0,$start)+"`$session = Join-Path `$PayloadRoot 'session'"+$source.Substring($end)
        $script:setupUi=[scriptblock]::Create($source)
    }
    BeforeEach {
        $payload=Join-Path $TestDrive ([guid]::NewGuid().ToString('N'));[void][IO.Directory]::CreateDirectory($payload)
        foreach($file in @('Scout.BuilderModel.psm1','Scout.AdkSetup.psm1')){Copy-Item (Join-Path $root ('build/'+$file)) $payload}
        Set-Content (Join-Path $payload 'LICENSE') 'EVAC test license';Set-Content (Join-Path $payload 'version.txt') '1.1.6'
        . $script:setupUi -PayloadRoot $payload -LauncherPath 'setup.exe'
        $form.Show();[Windows.Forms.Application]::DoEvents()
    }
    AfterEach {$timer.Stop();$timer.Dispose();$form.Dispose();$clock.Stop()}
    It 'defaults both prerequisite choices to yes and requires license acceptance' {
        $adk.Checked|Should -BeTrue
        $helper.Checked|Should -BeTrue
        $accept.Checked|Should -BeFalse
        $install.Enabled|Should -BeFalse
        $terms.Text|Should -Match 'EVAC test license'
    }
    It 'passes independent opt-outs to the installer without starting ADK preparation' {
        Mock Start-Process {[pscustomobject]@{HasExited=$false}}
        $adk.Checked=$false;$helper.Checked=$false;$accept.Checked=$true
        $install.PerformClick();$timer.Stop()
        $chosen=Get-Content (Join-Path $session 'selection.json') -Raw|ConvertFrom-Json
        $chosen.InstallAdk|Should -BeFalse
        $chosen.InstallHelper|Should -BeFalse
        $chosen.AcceptMicrosoft|Should -BeFalse
        $chosen.AcceptEvac|Should -BeTrue
        $script:phase|Should -Be 'Install'
        $bar.Style.ToString()|Should -Be 'Marquee'
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter {$Verb -eq 'RunAs' -and $FilePath -eq 'setup.exe'}
    }
    It 'opens the installed native Builder after successful setup without requesting elevation' {
        $script:phase='Done'
        $script:result=[pscustomobject]@{Success=$true;InstalledRoot=(Join-Path $payload 'Installed Builder')}
        $open.Checked=$true;$install.Enabled=$true
        Mock Start-Process { }
        $install.PerformClick()
        Should -Invoke Start-Process -Exactly 1 -ParameterFilter {
            $FilePath -eq (Join-Path $script:result.InstalledRoot 'EVAC-Builder.exe') -and
            $WorkingDirectory -eq $script:result.InstalledRoot -and -not $Verb -and -not $ArgumentList
        }
    }
    It 'shows a waiting indicator with elapsed time rather than a fabricated percentage' {
        Set-SetupStage 'Installing Windows PE add-on' $true
        $stage.Text|Should -Match 'Windows PE'
        $bar.Visible|Should -BeTrue
        $bar.Style.ToString()|Should -Be 'Marquee'
        $form.Size=$form.MinimumSize;Update-SetupLayout
        $layout.ClientRectangle.Contains($buttons.Bounds)|Should -BeTrue
    }
}
