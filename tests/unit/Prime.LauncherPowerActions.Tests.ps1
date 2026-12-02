#Requires -Version 5.1
Describe 'Launcher restore completion handoff' {
    BeforeAll {
        $root=(Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
        $testHost=(Get-Process -Id $PID).Path
    }
    It 'runs <Action> after workflow cleanup through <Launcher>' -ForEach @(
        @{Action='Reboot';Launcher='Start-Prime.ps1'},@{Action='Shutdown';Launcher='Start-Prime.ps1'},
        @{Action='Reboot';Launcher='evac.ps1'},@{Action='Shutdown';Launcher='evac.ps1'}
    ) {
        $fixture=Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
        foreach($dir in @('launcher','src/Bootstrap','src/Commands','src/Tui')){[void](New-Item -ItemType Directory -Path (Join-Path $fixture $dir) -Force)}
        Copy-Item -LiteralPath (Join-Path $root ('launcher/'+$Launcher)) -Destination (Join-Path $fixture 'launcher')
        Set-Content (Join-Path $fixture 'src/Bootstrap/Prime.Bootstrap.psd1') "@{RootModule='Stub.psm1';ModuleVersion='1.0'}"
        Set-Content (Join-Path $fixture 'src/Bootstrap/Stub.psm1') @'
function Start-PrimePlatform {param($PlatformRoot,$LauncherRoot);[pscustomobject]@{SessionId='fixture';Environment=[pscustomobject]@{IsWinPE=$true}}}
function Stop-PrimePlatform {param($Context,$Action);Add-Content $env:EVAC_TEST_POWER_TRACE ('Power:'+ $Action)}
'@
        Set-Content (Join-Path $fixture 'src/Commands/Prime.Commands.psd1') "@{RootModule='Stub.psm1';ModuleVersion='1.0'}"
        Set-Content (Join-Path $fixture 'src/Commands/Stub.psm1') 'function Get-PrimeCommandCatalog { @() }'
        Set-Content (Join-Path $fixture 'src/Tui/Prime.Tui.psd1') "@{RootModule='Stub.psm1';ModuleVersion='1.0'}"
        Set-Content (Join-Path $fixture 'src/Tui/Stub.psm1') @'
function Start-PrimeTui {param($PlatformContext);Add-Content $env:EVAC_TEST_POWER_TRACE 'Cleanup';[pscustomobject]@{ExitAction=$env:EVAC_TEST_POWER_ACTION}}
function Invoke-PrimeTuiRollout {param($PlatformContext,$Mode);Add-Content $env:EVAC_TEST_POWER_TRACE 'Cleanup';[pscustomobject]@{Status='Succeeded';ExitAction=$env:EVAC_TEST_POWER_ACTION}}
'@
        $beforeTrace=$env:EVAC_TEST_POWER_TRACE;$beforeAction=$env:EVAC_TEST_POWER_ACTION
        try {
            $env:EVAC_TEST_POWER_TRACE=Join-Path $fixture 'trace.txt';$env:EVAC_TEST_POWER_ACTION=$Action
            $arguments=@('-NoProfile','-File',(Join-Path $fixture ('launcher/'+$Launcher)))
            if($Launcher -eq 'evac.ps1'){$arguments+=@('rollout','-Mode','Vhdx')}
            $output=& $testHost @arguments 2>&1 | Out-String
            $LASTEXITCODE | Should -Be 0 -Because $output
            @(Get-Content $env:EVAC_TEST_POWER_TRACE) | Should -Be @('Cleanup',('Power:'+$Action))
        } finally {$env:EVAC_TEST_POWER_TRACE=$beforeTrace;$env:EVAC_TEST_POWER_ACTION=$beforeAction}
    }
}
