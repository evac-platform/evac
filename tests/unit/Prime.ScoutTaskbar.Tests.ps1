#Requires -Version 5.1
Describe 'Scout taskbar startup handoff' -Skip:($env:OS -ne 'Windows_NT') {
    BeforeAll {
        $root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
        $windowsPowerShell = Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
    }

    It 'orders the first splash and TUI frame for <Name>' -ForEach @(
        @{ Name='WinPE flag opt-in'; WinPE=$true; OptIn=$true; Config=$false; NoTui=$false; Fail=$false; Expected='Maximized,Splash,Handle,Launch,Painted,ReservedFit,Bootstrap,Tui' },
        @{ Name='WinPE image opt-in'; WinPE=$true; OptIn=$false; Config=$true; NoTui=$false; Fail=$false; Expected='Maximized,Splash,Handle,Launch,Painted,ReservedFit,Bootstrap,Tui' },
        @{ Name='WinPE without opt-in'; WinPE=$true; OptIn=$false; Config=$false; NoTui=$false; Fail=$false; Expected='Maximized,Splash,Bootstrap,Tui' },
        @{ Name='normal Windows image opt-in'; WinPE=$false; OptIn=$false; Config=$true; NoTui=$false; Fail=$false; Expected='Maximized,Splash,Bootstrap,Tui' },
        @{ Name='normal Windows flag opt-in'; WinPE=$false; OptIn=$true; Config=$false; NoTui=$false; Fail=$false; Expected='Maximized,Splash,Bootstrap,Launch,Tui' },
        @{ Name='failed sidecar'; WinPE=$true; OptIn=$true; Config=$false; NoTui=$false; Fail=$true; Expected='Maximized,Splash,Handle,Launch,SidecarFailed,Bootstrap,Tui' },
        @{ Name='WinPE NoTui overrides every opt-in'; WinPE=$true; OptIn=$true; Config=$true; NoTui=$true; Fail=$false; Expected='Maximized,Bootstrap' }
    ) {
        $fixture = Join-Path $TestDrive ([Guid]::NewGuid().ToString('N'))
        foreach ($directory in @('launcher','src/Bootstrap','src/Commands','src/Tui')) {
            [void](New-Item -ItemType Directory -Path (Join-Path $fixture $directory) -Force)
        }
        Copy-Item (Join-Path $root 'launcher/Start-Prime.ps1') (Join-Path $fixture 'launcher')
        # No real console, work-area, storage or platform APIs are called.
        Set-Content (Join-Path $fixture 'launcher/ConsoleHost.ps1') @'
function Set-PrimeConsoleTitle {}
function Test-Path {
    param([string]$LiteralPath,[string]$PathType)
    if ($LiteralPath -like 'HKLM:*MiniNT') { return ($env:EVAC_TASKBAR_TEST_WINPE -eq 'True') }
    if ($PathType) { return Microsoft.PowerShell.Management\Test-Path -LiteralPath $LiteralPath -PathType $PathType }
    return Microsoft.PowerShell.Management\Test-Path -LiteralPath $LiteralPath
}
function Get-PrimeConsoleWindowHandle { Add-Content $env:EVAC_TASKBAR_TEST_TRACE 'Handle'; [IntPtr]1 }
function Set-PrimeConsoleMaximized { Add-Content $env:EVAC_TASKBAR_TEST_TRACE 'Maximized'; $false }
function Start-Process {
    [CmdletBinding()]
    param($FilePath,$ArgumentList,$WindowStyle,[switch]$PassThru)
    Add-Content $env:EVAC_TASKBAR_TEST_TRACE 'Launch'
    Microsoft.PowerShell.Management\Start-Process @PSBoundParameters
}
'@
        Set-Content (Join-Path $fixture 'launcher/config.psd1') ('@{Platform=@{ScoutToolsBar=$' + [string]$Config + '}}')
        Set-Content (Join-Path $fixture 'launcher/StartupDisplay.ps1') @'
function New-PrimeStartupDisplay {
    param($RawUI)
    Add-Content $env:EVAC_TASKBAR_TEST_TRACE 'Splash'
    [pscustomobject]@{ Fixture=$true }
}
function Show-PrimeStartupStep { param($Display,$Completed,$Label) }
function Close-PrimeStartupDisplay { param($Display) }
'@
        foreach ($module in @('Bootstrap','Commands','Tui')) {
            Set-Content (Join-Path $fixture ('src/'+$module+'/Prime.'+$module+'.psd1')) "@{RootModule='Stub.psm1';ModuleVersion='1.0'}"
        }
        Set-Content (Join-Path $fixture 'src/Bootstrap/Stub.psm1') @'
function Start-PrimePlatform {
    param($PlatformRoot,$LauncherRoot,$StartupProgress)
    Add-Content $env:EVAC_TASKBAR_TEST_TRACE 'Bootstrap'
    [pscustomobject]@{SessionId='fixture';Environment=[pscustomobject]@{IsWinPE=($env:EVAC_TASKBAR_TEST_WINPE -eq 'True')}}
}
'@
        Set-Content (Join-Path $fixture 'src/Commands/Stub.psm1') 'function Get-PrimeCommandCatalog { @() }'
        Set-Content (Join-Path $fixture 'src/Tui/Stub.psm1') @'
function Start-PrimeTui { param($PlatformContext); Add-Content $env:EVAC_TASKBAR_TEST_TRACE 'Tui' }
'@
        Set-Content (Join-Path $fixture 'launcher/Start-ScoutToolsBar.ps1') @'
param([long]$ConsoleHandle,[string]$ReadyEventName,[string]$StopEventName)
if (-not $ReadyEventName) { exit 0 }
if ($env:EVAC_TASKBAR_TEST_FAIL -eq 'True') {
    Add-Content $env:EVAC_TASKBAR_TEST_TRACE 'SidecarFailed'
    exit 1
}
$ready = [Threading.EventWaitHandle]::OpenExisting($ReadyEventName)
$stop = [Threading.EventWaitHandle]::OpenExisting($StopEventName)
try {
    Start-Sleep -Milliseconds 200
    Add-Content $env:EVAC_TASKBAR_TEST_TRACE 'Painted'
    Add-Content $env:EVAC_TASKBAR_TEST_TRACE 'ReservedFit'
    [void]$ready.Set()
    if (-not $stop.WaitOne(5000)) { exit 2 }
} finally { $ready.Dispose(); $stop.Dispose() }
'@
        # Permit only these disposable fixture scripts in the child processes.
        $savedPolicy = $env:PSExecutionPolicyPreference
        try {
            $env:PSExecutionPolicyPreference = 'Bypass'
            $env:EVAC_TASKBAR_TEST_WINPE = [string]$WinPE
            $env:EVAC_TASKBAR_TEST_FAIL = [string]$Fail
            $env:EVAC_TASKBAR_TEST_TRACE = Join-Path $fixture 'trace.txt'
            $arguments = @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $fixture 'launcher/Start-Prime.ps1'))
            if ($OptIn) { $arguments += '-ToolsBar' }
            if ($NoTui) { $arguments += '-NoTui' }
            $output = & $windowsPowerShell @arguments 2>&1 | Out-String
            $LASTEXITCODE | Should -Be 0 -Because $output
            ((Get-Content $env:EVAC_TASKBAR_TEST_TRACE) -join ',') | Should -BeExactly $Expected
            if ($Fail) { $output | Should -Match 'startup did not complete' }
        }
        finally {
            $env:PSExecutionPolicyPreference = $savedPolicy
            Remove-Item Env:EVAC_TASKBAR_TEST_WINPE,Env:EVAC_TASKBAR_TEST_FAIL,Env:EVAC_TASKBAR_TEST_TRACE -ErrorAction SilentlyContinue
        }
    }
}
