#Requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][string]$PayloadRoot, [Parameter(Mandatory)][string]$LauncherPath)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
Import-Module (Join-Path $PayloadRoot 'Scout.BuilderModel.psm1') -Force
Import-Module (Join-Path $PayloadRoot 'Scout.AdkSetup.psm1') -Force
$session = Join-Path (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'EVAC\SetupSessions') ([guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($session)
$script:phase = 'Options'; $script:worker = $null; $script:result = $null; $script:replaceAdk = $false
$clock = New-Object Diagnostics.Stopwatch
$form = New-Object Windows.Forms.Form
$form.Text = 'EVAC Setup ' + (Get-Content (Join-Path $PayloadRoot 'version.txt') -Raw).Trim()
$form.Size = New-Object Drawing.Size(780, 690); $form.MinimumSize = New-Object Drawing.Size(700, 620)
$form.StartPosition = 'CenterScreen'; $form.Font = New-Object Drawing.Font('Segoe UI', 10)
$layout = New-Object Windows.Forms.TableLayoutPanel
$layout.Dock = 'Fill'; $layout.Padding = New-Object Windows.Forms.Padding(18); $layout.ColumnCount = 1; $layout.RowCount = 8
[void]$layout.ColumnStyles.Add((New-Object Windows.Forms.ColumnStyle('Percent',100)))
foreach ($style in @('AutoSize','AutoSize','AutoSize','Percent','AutoSize','AutoSize','AutoSize','AutoSize')) { [void]$layout.RowStyles.Add((New-Object Windows.Forms.RowStyle($style,100))) }
function New-SetupLabel($text) { $label=New-Object Windows.Forms.Label; $label.Text=$text; $label.AutoSize=$true; $label.Margin=New-Object Windows.Forms.Padding(0,0,0,10); $label }
$heading=New-SetupLabel 'Install EVAC Builder'; $heading.Font=New-Object Drawing.Font('Segoe UI',16,[Drawing.FontStyle]::Bold); $layout.Controls.Add($heading,0,0)
$intro=New-SetupLabel 'Choose the components to set up. EVAC Builder is always installed.'; $layout.Controls.Add($intro,0,1)
$options=New-Object Windows.Forms.FlowLayoutPanel; $options.AutoSize=$true; $options.Dock='Top'; $options.FlowDirection='TopDown'; $options.WrapContents=$false
$adk=New-Object Windows.Forms.CheckBox; $adk.Text='Install Windows ADK and WinPE'; $adk.AutoSize=$true; $adk.Checked=$true
$helper=New-Object Windows.Forms.CheckBox; $helper.Text='Install the build helper (avoids repeated administrator prompts)'; $helper.AutoSize=$true; $helper.Checked=$true
$open=New-Object Windows.Forms.CheckBox; $open.Text='Open EVAC Builder when setup finishes'; $open.AutoSize=$true; $open.Checked=$true
$options.Controls.AddRange(@($adk,$helper,$open)); $layout.Controls.Add($options,0,2)
$terms=New-Object Windows.Forms.RichTextBox; $terms.ReadOnly=$true; $terms.Dock='Fill'; $terms.BackColor=[Drawing.Color]::White
$evacLicense=Get-Content (Join-Path $PayloadRoot 'LICENSE') -Raw; $terms.Text=$evacLicense; $layout.Controls.Add($terms,0,3)
$accept=New-Object Windows.Forms.CheckBox; $accept.Text='I accept the EVAC GPL-3.0 license terms shown above.'; $accept.AutoSize=$true; $layout.Controls.Add($accept,0,4)
$stage=New-SetupLabel 'Ready to install'; $stage.Font=New-Object Drawing.Font('Segoe UI',11,[Drawing.FontStyle]::Bold); $layout.Controls.Add($stage,0,5)
$bar=New-Object Windows.Forms.ProgressBar; $bar.Dock='Top'; $bar.Height=20; $bar.Visible=$false; $layout.Controls.Add($bar,0,6)
$buttons=New-Object Windows.Forms.FlowLayoutPanel; $buttons.AutoSize=$true; $buttons.Dock='Top'; $buttons.FlowDirection='RightToLeft'
$install=New-Object Windows.Forms.Button; $install.Text='Install'; $install.AutoSize=$true; $install.Enabled=$false
$cancel=New-Object Windows.Forms.Button; $cancel.Text='Cancel'; $cancel.AutoSize=$true
$logs=New-Object Windows.Forms.Button; $logs.Text='View setup logs'; $logs.AutoSize=$true; $logs.Visible=$false
$buttons.Controls.AddRange(@($install,$cancel,$logs)); $layout.Controls.Add($buttons,0,7); $form.Controls.Add($layout)
$accept.Add_CheckedChanged({ $install.Enabled=$accept.Checked })
$logs.Add_Click({ Start-Process $session })
$timer=New-Object Windows.Forms.Timer; $timer.Interval=300
function Set-SetupStage($text,[bool]$running) {
    $stage.Text=$text; $stage.ForeColor=[Drawing.SystemColors]::ControlText
    $bar.Visible=$true; $bar.Style=if($running){'Marquee'}else{'Continuous'}; $bar.MarqueeAnimationSpeed=30
    $form.PerformLayout()
}
function Start-SetupApply([bool]$microsoftAccepted) {
    $selection=[pscustomobject]@{InstallAdk=$adk.Checked;InstallHelper=$helper.Checked;ReplaceAdk=$script:replaceAdk;AcceptEvac=$true;AcceptMicrosoft=$microsoftAccepted;TechnicianAccount=[Security.Principal.WindowsIdentity]::GetCurrent().Name}
    [IO.File]::WriteAllText((Join-Path $session 'selection.json'),($selection|ConvertTo-Json),(New-Object Text.UTF8Encoding($false)))
    Write-ScoutSetupProgress $session 'Waiting for administrator approval' 'Windows needs approval to install the selected components.'
    Set-SetupStage 'Waiting for administrator approval...' $true
    $script:worker=Start-Process -FilePath $LauncherPath -ArgumentList (ConvertTo-ScoutProcessArgumentString @('--apply',$session)) -Verb RunAs -WindowStyle Hidden -PassThru -ErrorAction Stop
    $script:phase='Install'; $clock.Restart(); $accept.Visible=$false; $install.Enabled=$false; $cancel.Enabled=$false; $logs.Visible=$true
    $heading.Text='Installing your selected components'
    $terms.Text="EVAC Builder`r`n`r`nWindows ADK and WinPE: $(if($adk.Checked){if($script:replaceAdk){'Selected; the existing ADK and WinPE add-on will be uninstalled and replaced.'}else{'Selected; installed components are skipped.'}}else{'Not selected.'})`r`n`r`nBuild helper: $(if($helper.Checked){'Selected.'}else{'Not selected.'})`r`n`r`nKeep this window open. Microsoft setup may take several minutes."
    $timer.Start()
}
function Restore-SetupOptions {
    $script:phase='Options'; $script:replaceAdk=$false; $adk.Enabled=$true; $helper.Enabled=$true; $accept.Visible=$true; $accept.Checked=$false
    $accept.Text='I accept the EVAC GPL-3.0 license terms shown above.'; $terms.Text=$evacLicense
    $heading.Text='Install EVAC Builder'; $install.Text='Install'; $install.Enabled=$false; $cancel.Text='Cancel'; $cancel.Enabled=$true
    $clock.Stop(); $bar.Style='Continuous'; $bar.Value=0
}
$install.Add_Click({
    try {
        if($script:phase -eq 'Done') {
            if($script:result.Success -and $open.Checked) { Start-Process (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -WindowStyle Hidden -ArgumentList (ConvertTo-ScoutProcessArgumentString @('-NoProfile','-ExecutionPolicy','Bypass','-WindowStyle','Hidden','-File',(Join-Path $script:result.InstalledRoot 'build\Start-EvacBuilder.ps1'))) }
            $form.Close(); return
        }
        if(-not $accept.Checked){return}
        if($script:phase -eq 'Microsoft'){Start-SetupApply $true;return}
        $adk.Enabled=$false; $helper.Enabled=$false; $install.Enabled=$false
        if(-not $adk.Checked){Start-SetupApply $false;return}
        $adkState=Get-ScoutAdkVersionState
        if($adkState.State -eq 'Mismatch'){
            $answer=[Windows.Forms.MessageBox]::Show("Windows ADK $($adkState.InstalledVersion) is installed, but EVAC Builder requires ADK $($adkState.SupportedVersion). Builds fail with any other version.`r`n`r`nUninstall the current Windows ADK and WinPE add-on, then install the required version?`r`n`r`nYes: uninstall and update.`r`nNo: keep the current ADK and install only EVAC (builds will not work until the ADK is updated).`r`nCancel: go back.",'Update Windows ADK','YesNoCancel','Question')
            if($answer -eq 'Cancel'){$adk.Enabled=$true;$helper.Enabled=$true;$install.Enabled=$true;return}
            if($answer -eq 'No'){$adk.Checked=$false;Start-SetupApply $false;return}
            $script:replaceAdk=$true
        }
        $info=New-Object Diagnostics.ProcessStartInfo
        $info.FileName=Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $prepareArguments=@('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $PayloadRoot 'Invoke-ScoutAdkSetup.ps1'),'-Action','Prepare','-SessionRoot',$session)
        if($script:replaceAdk){$prepareArguments+='-ReplaceExisting'}
        $info.Arguments=ConvertTo-ScoutProcessArgumentString $prepareArguments
        $info.UseShellExecute=$false; $info.CreateNoWindow=$true; $info.RedirectStandardOutput=$true; $info.RedirectStandardError=$true
        $script:worker=[Diagnostics.Process]::Start($info); $script:output=$script:worker.StandardOutput.ReadToEndAsync(); $script:errors=$script:worker.StandardError.ReadToEndAsync()
        $script:phase='Prepare'; $clock.Restart(); Set-SetupStage 'Preparing Microsoft setup...' $true; $timer.Start()
    }
    catch { Restore-SetupOptions; $stage.Text=$_.Exception.Message; $stage.ForeColor=[Drawing.Color]::DarkRed }
})
$cancel.Add_Click({if($script:phase -eq 'Microsoft'){Restore-SetupOptions}else{$form.Close()}})
$timer.Add_Tick({
    try {
        $progressPath=Join-Path $session 'progress.json'
        if(Test-Path $progressPath){try{$p=Get-Content $progressPath -Raw|ConvertFrom-Json;$stage.Text=$p.Stage+' | elapsed '+$clock.Elapsed.ToString('hh\:mm\:ss')}catch{}}
        if(-not $script:worker -or -not $script:worker.HasExited){return}
        if($script:phase -eq 'Prepare' -and (-not $script:output.IsCompleted -or -not $script:errors.IsCompleted)){return}
        $timer.Stop(); $clock.Stop(); $script:worker.Dispose(); $script:worker=$null
        if($script:phase -eq 'Prepare') {
            $prepared=$script:output.Result|ConvertFrom-Json
            if(-not $prepared.Success){throw [string]$prepared.Error}
            if(@($prepared.Data.Packages).Count -eq 0){Start-SetupApply $false;return}
            $terms.LoadFile($prepared.Data.Packages[0].LicensePath); $heading.Text='Microsoft license terms'
            $accept.Text='I accept Microsoft''s license terms for Windows ADK and WinPE.'; $accept.Checked=$false
            $script:phase='Microsoft'; $install.Text='Accept and install'; $cancel.Text='Back'
            Set-SetupStage 'Review the Microsoft license terms to continue.' $false
        }
        else {
            $script:result=Get-Content (Join-Path $session 'setup-result.json') -Raw|ConvertFrom-Json
            $script:phase='Done'; $install.Text='Finish'; $install.Enabled=$true; $cancel.Visible=$false; $bar.Style='Continuous'
            if($script:result.Success){$bar.Value=100;$heading.Text='Installation complete';$stage.Text=if($script:result.RestartRequired){'Restart Windows before building recovery media.'}else{'Your selected components are ready.'}}
            else{$heading.Text='Installation needs attention';$stage.Text=$script:result.Error;$stage.ForeColor=[Drawing.Color]::DarkRed}
        }
    }
    catch { $timer.Stop(); Restore-SetupOptions; $stage.Text=$_.Exception.Message; $stage.ForeColor=[Drawing.Color]::DarkRed; $logs.Visible=$true }
})
function Update-SetupLayout {
    $width=[Math]::Max(1,$form.ClientSize.Width-48)
    foreach($label in @($stage,$intro,$accept,$adk,$helper,$open)){$label.MaximumSize=New-Object Drawing.Size($width,0)}
    $form.PerformLayout()
}
$form.Add_Resize({Update-SetupLayout})
Update-SetupLayout
$form.Add_FormClosing({param($sender,$e) if($script:phase -eq 'Install'){$e.Cancel=$true;[void][Windows.Forms.MessageBox]::Show('Wait for the selected components to finish installing.','EVAC Setup')}})
try{[void]$form.ShowDialog()}finally{$timer.Dispose();if($script:worker){if(-not $script:worker.HasExited){$script:worker.Kill()};$script:worker.Dispose()};$form.Dispose()}
