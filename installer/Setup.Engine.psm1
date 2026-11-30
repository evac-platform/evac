#Requires -Version 5.1
Set-StrictMode -Version Latest
$dependencies=if(Test-Path (Join-Path $PSScriptRoot 'Scout.BuilderModel.psm1')){$PSScriptRoot}else{Join-Path (Split-Path $PSScriptRoot -Parent) 'build'}
Import-Module (Join-Path $dependencies 'Scout.BuilderModel.psm1')
Import-Module (Join-Path $dependencies 'Scout.AdkSetup.psm1')
function Get-EvacInstalledRoot($MsiPath) {
    $installer=New-Object -ComObject WindowsInstaller.Installer
    $database=$installer.OpenDatabase($MsiPath,0)
    $view=$database.OpenView('SELECT `Value` FROM `Property` WHERE `Property` = ''ProductCode''')
    [void]$view.Execute();$record=$view.Fetch();$productCode=$record.StringData(1);[void]$view.Close()
    Split-Path -Parent ($installer.ComponentPath($productCode,'{B63A2B05-0432-23FF-D30C-CB741418E9C0}'))
}
function Install-EvacSetupHelper($InstalledRoot,$TechnicianAccount) {
    & (Join-Path $InstalledRoot 'broker\Install-EvacScoutElevationBroker.ps1') -TechnicianAccount $TechnicianAccount -Confirm:$false
}
function Invoke-EvacSetupSelection {
    [CmdletBinding()]
    param([Parameter(Mandatory)]$Selection,[Parameter(Mandatory)][string]$MsiPath,[Parameter(Mandatory)][string]$SessionRoot)
    if(-not $Selection.AcceptEvac){throw 'Accept the EVAC license before installation.'}
    if($Selection.InstallAdk){
        $status=Get-ScoutAdkPrerequisiteStatus
        $replace=[bool]($Selection.PSObject.Properties['ReplaceAdk'] -and $Selection.ReplaceAdk)
        if($replace -or -not $status.Ready){
            $adk=Invoke-ScoutAdkSetupInstall -SessionRoot $SessionRoot -AdkRoot $status.AdkRoot -LicensesAccepted:$Selection.AcceptMicrosoft -ReplaceExisting:$replace
            if($adk.RestartRequired){throw 'Restart Windows to finish ADK setup, then run this installer again. Windows was not restarted.'}
        }
    }
    Write-ScoutSetupProgress $SessionRoot 'Installing EVAC Builder' 'Installing the application and its bundled tools.'
    $arguments=@('/i',$MsiPath,'/qn','/norestart','/L*v',(Join-Path $SessionRoot 'builder-install.log'))
    $process=Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\msiexec.exe') -ArgumentList (ConvertTo-ScoutProcessArgumentString $arguments) -Wait -PassThru -ErrorAction Stop
    try {
        if($process.ExitCode -notin @(0,3010)){throw "EVAC installation failed (exit $($process.ExitCode)). See builder-install.log."}
        $restart=$process.ExitCode -eq 3010
    }
    finally{$process.Dispose()}
    $installedRoot=Get-EvacInstalledRoot $MsiPath
    if($Selection.InstallHelper){
        Write-ScoutSetupProgress $SessionRoot 'Installing the build helper' 'Setting up administrator-only build operations for your Windows account.'
        [void](Install-EvacSetupHelper $installedRoot $Selection.TechnicianAccount)
    }
    [pscustomobject]@{Success=$true;InstalledRoot=$installedRoot;RestartRequired=$restart;Error=$null}
}
Export-ModuleMember -Function Invoke-EvacSetupSelection
