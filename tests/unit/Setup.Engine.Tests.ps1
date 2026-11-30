#Requires -Version 5.1
BeforeDiscovery { Import-Module (Join-Path $PSScriptRoot '../../installer/Setup.Engine.psm1') -Force }
Describe 'Unified installer component selections' {
    InModuleScope Setup.Engine {
        BeforeEach {
            $savedSystemRoot=$env:SystemRoot; $env:SystemRoot=$TestDrive
            $selection=[pscustomobject]@{InstallAdk=$true;InstallHelper=$true;AcceptEvac=$true;AcceptMicrosoft=$true;TechnicianAccount='EXAMPLE\User'}
            $script:trace=New-Object 'System.Collections.Generic.List[string]'
            $script:msiExit=0
            Mock Get-ScoutAdkPrerequisiteStatus {[pscustomobject]@{Ready=$false;AdkRoot=$TestDrive}}
            Mock Invoke-ScoutAdkSetupInstall {$script:trace.Add('ADK');[pscustomobject]@{RestartRequired=$false}}
            Mock Start-Process {$script:trace.Add('Builder');$p=[pscustomobject]@{ExitCode=$script:msiExit};$p|Add-Member ScriptMethod Dispose {}; $p}
            Mock Get-EvacInstalledRoot {$TestDrive}
            Mock Install-EvacSetupHelper {$script:trace.Add('Helper')}
            Mock Write-ScoutSetupProgress {}
        }
        AfterEach {$env:SystemRoot=$savedSystemRoot}
        It 'installs the selected prerequisites, Builder and helper in order' {
            $result=Invoke-EvacSetupSelection $selection 'builder.msi' $TestDrive
            $result.Success|Should -BeTrue
            ($script:trace -join ',')|Should -Be 'ADK,Builder,Helper'
            Should -Invoke Install-EvacSetupHelper -Times 1 -Exactly -ParameterFilter {$TechnicianAccount -eq 'EXAMPLE\User'}
            Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter {$ArgumentList -like '*/qn /norestart*'}
        }
        It 'honors both independent opt-outs without discovering or installing prerequisites' {
            $selection.InstallAdk=$false;$selection.InstallHelper=$false
            [void](Invoke-EvacSetupSelection $selection 'builder.msi' $TestDrive)
            ($script:trace -join ',')|Should -Be 'Builder'
            Should -Invoke Get-ScoutAdkPrerequisiteStatus -Times 0 -Exactly
            Should -Invoke Install-EvacSetupHelper -Times 0 -Exactly
        }
        It 'can install only the helper with Builder' {
            $selection.InstallAdk=$false
            [void](Invoke-EvacSetupSelection $selection 'builder.msi' $TestDrive)
            ($script:trace -join ',')|Should -Be 'Builder,Helper'
        }
        It 'can install ADK without the helper and skips an already ready ADK' {
            $selection.InstallHelper=$false
            [void](Invoke-EvacSetupSelection $selection 'builder.msi' $TestDrive)
            ($script:trace -join ',')|Should -Be 'ADK,Builder'
            Mock Get-ScoutAdkPrerequisiteStatus {[pscustomobject]@{Ready=$true}}
            [void](Invoke-EvacSetupSelection $selection 'builder.msi' $TestDrive)
            Should -Invoke Invoke-ScoutAdkSetupInstall -Times 1 -Exactly
        }
        It 'replaces a ready but different ADK only when the user chose to' {
            Mock Get-ScoutAdkPrerequisiteStatus {[pscustomobject]@{Ready=$true;AdkRoot=$TestDrive}}
            [void](Invoke-EvacSetupSelection $selection 'builder.msi' $TestDrive)
            Should -Invoke Invoke-ScoutAdkSetupInstall -Times 0 -Exactly
            $selection|Add-Member ReplaceAdk $true
            [void](Invoke-EvacSetupSelection $selection 'builder.msi' $TestDrive)
            Should -Invoke Invoke-ScoutAdkSetupInstall -Times 1 -Exactly -ParameterFilter {$ReplaceExisting}
        }
        It 'requires EVAC consent and propagates Microsoft consent before installing anything' {
            $selection.AcceptEvac=$false
            {Invoke-EvacSetupSelection $selection 'builder.msi' $TestDrive}|Should -Throw '*EVAC license*'
            $selection.AcceptEvac=$true;$selection.AcceptMicrosoft=$false
            Mock Invoke-ScoutAdkSetupInstall {if(-not $LicensesAccepted){throw 'Microsoft license not accepted.'}}
            {Invoke-EvacSetupSelection $selection 'builder.msi' $TestDrive}|Should -Throw '*Microsoft license*'
            Should -Invoke Start-Process -Times 0 -Exactly
        }
        It 'stops the chain when ADK needs a restart or fails' {
            Mock Invoke-ScoutAdkSetupInstall {[pscustomobject]@{RestartRequired=$true}}
            {Invoke-EvacSetupSelection $selection 'builder.msi' $TestDrive}|Should -Throw '*Restart Windows*'
            Mock Invoke-ScoutAdkSetupInstall {throw 'ADK failed.'}
            {Invoke-EvacSetupSelection $selection 'builder.msi' $TestDrive}|Should -Throw '*ADK failed*'
            Should -Invoke Start-Process -Times 0 -Exactly
        }
        It 'does not install the helper if the MSI failed' {
            $script:msiExit=1603
            {Invoke-EvacSetupSelection $selection 'builder.msi' $TestDrive}|Should -Throw '*1603*'
            Should -Invoke Install-EvacSetupHelper -Times 0 -Exactly
        }
        It 'reports a requested MSI restart without restarting Windows' {
            $script:msiExit=3010
            (Invoke-EvacSetupSelection $selection 'builder.msi' $TestDrive).RestartRequired|Should -BeTrue
        }
    }
}
