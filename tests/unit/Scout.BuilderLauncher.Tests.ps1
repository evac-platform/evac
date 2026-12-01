#Requires -Version 5.1
Describe 'Installed Builder launcher contract' {
    BeforeAll { $root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path }
    It 'points the installed shortcut at the native application without PowerShell arguments' {
        [xml]$wix = Get-Content (Join-Path $root 'installer/EvacBuilder.wxs') -Raw
        $ns = New-Object Xml.XmlNamespaceManager($wix.NameTable)
        $ns.AddNamespace('w', 'http://schemas.microsoft.com/wix/2006/wi')
        $shortcut = $wix.SelectSingleNode('//w:Shortcut[@Id="BuilderShortcut"]', $ns)
        $shortcut.Target | Should -Be '[INSTALLFOLDER]EVAC-Builder.exe'
        $shortcut.HasAttribute('Arguments') | Should -BeFalse
        $shortcut.WorkingDirectory | Should -Be 'INSTALLFOLDER'
    }
    It 'requests the current user token rather than elevation' {
        [xml]$manifest = Get-Content (Join-Path $root 'installer/BuilderLauncher.manifest') -Raw
        $ns = New-Object Xml.XmlNamespaceManager($manifest.NameTable)
        $ns.AddNamespace('v3', 'urn:schemas-microsoft-com:asm.v3')
        $level = $manifest.SelectSingleNode('//v3:requestedExecutionLevel', $ns)
        $level.level | Should -Be 'asInvoker'
        $level.uiAccess | Should -Be 'false'
    }
}

Describe 'Native Builder startup' -Skip:($env:OS -ne 'Windows_NT') {
    BeforeAll {
        $root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
        if (-not ('EvacLauncherTestWindows' -as [type])) {
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class EvacLauncherTestWindows {
    private delegate bool EnumProc(IntPtr window, IntPtr state);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumProc action, IntPtr state);
    [DllImport("user32.dll")] private static extern bool EnumChildWindows(IntPtr parent, EnumProc action, IntPtr state);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] private static extern int GetWindowText(IntPtr window, StringBuilder text, int count);
    [DllImport("user32.dll")] private static extern bool PostMessage(IntPtr window, uint message, IntPtr wParam, IntPtr lParam);
    private static string Text(IntPtr window) { var text = new StringBuilder(8192); GetWindowText(window, text, text.Capacity); return text.ToString(); }
    public static IntPtr FindError(int process) {
        IntPtr found = IntPtr.Zero;
        EnumWindows(delegate(IntPtr window, IntPtr state) {
            uint owner; GetWindowThreadProcessId(window, out owner);
            if (owner == process && Text(window) == "EVAC Builder startup error") { found=window; return false; }
            return true;
        }, IntPtr.Zero);
        return found;
    }
    public static string ErrorText(IntPtr window) {
        var text = new StringBuilder(Text(window));
        EnumChildWindows(window, delegate(IntPtr child, IntPtr state) { text.AppendLine(Text(child)); return true; }, IntPtr.Zero);
        return text.ToString();
    }
    public static void Close(IntPtr window) { PostMessage(window, 0x0010, IntPtr.Zero, IntPtr.Zero); }
}
'@
        }
        function Start-LauncherFixture([string]$Arguments = '') {
            $info = New-Object Diagnostics.ProcessStartInfo
            $info.FileName = $fixtureExe
            $info.Arguments = $Arguments
            $info.WorkingDirectory = $TestDrive
            $info.UseShellExecute = $false
            $info.EnvironmentVariables['PSModulePath'] = (Join-Path $fixtureRoot 'poisoned-parent-modules')
            $script:launcherProcess = [Diagnostics.Process]::Start($info)
        }
        function Close-LauncherFixtureError {
            $watch = [Diagnostics.Stopwatch]::StartNew()
            $window = [IntPtr]::Zero
            while ($watch.ElapsedMilliseconds -lt 15000 -and -not $script:launcherProcess.HasExited) {
                $window = [EvacLauncherTestWindows]::FindError($script:launcherProcess.Id)
                if ($window -ne [IntPtr]::Zero -and
                    ([EvacLauncherTestWindows]::ErrorText($window)).Contains('EVAC Builder could not start')) { break }
                Start-Sleep -Milliseconds 30
            }
            if ($window -eq [IntPtr]::Zero) { throw 'Expected a readable startup error dialog.' }
            $text = [EvacLauncherTestWindows]::ErrorText($window)
            [EvacLauncherTestWindows]::Close($window)
            $script:launcherProcess.WaitForExit(8000) | Should -BeTrue
            $text
        }
        function Get-LauncherFixtureLogs {
            $folder = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'EVAC/Logs'
            @(Get-ChildItem -LiteralPath $folder -Filter ('Builder-startup-' + $script:launcherProcess.Id + '-*.log') -ErrorAction SilentlyContinue |
                Where-Object { ([IO.File]::ReadAllText($_.FullName)).Contains($fixtureRoot) })
        }
    }
    BeforeEach {
        $fixtureRoot = Join-Path $TestDrive ("Installed " + [char]0x6f22 + [char]0x5b57 + " & O'Brien [Scout] " + [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory((Join-Path $fixtureRoot 'build'))
        $fixtureExe = (& (Join-Path $root 'installer/Build-EvacBuilderLauncher.ps1') -OutputDirectory $fixtureRoot -Version '1.2.5').Launcher
        $fixtureScript = Join-Path $fixtureRoot 'build/Start-EvacBuilder.ps1'
        $script:launcherProcess = $null
    }
    AfterEach {
        [IO.File]::WriteAllText((Join-Path $fixtureRoot 'stop'), 'stop')
        if ($script:launcherProcess) {
            $window = [EvacLauncherTestWindows]::FindError($script:launcherProcess.Id)
            if ($window -ne [IntPtr]::Zero) { [EvacLauncherTestWindows]::Close($window) }
            if (-not $script:launcherProcess.WaitForExit(5000)) { $script:launcherProcess.Kill() }
            foreach ($file in @(Get-LauncherFixtureLogs)) { Remove-Item -LiteralPath $file.FullName }
            $script:launcherProcess.Dispose()
        }
    }
    It 'runs as a GUI executable and starts a console-free STA Windows PowerShell child from its own path' {
        $reader = New-Object IO.BinaryReader([IO.File]::OpenRead($fixtureExe))
        try {
            $reader.BaseStream.Position = 0x3c; $pe = $reader.ReadInt32()
            $reader.BaseStream.Position = $pe + 4; $reader.ReadUInt16() | Should -Be 0x8664
            $reader.BaseStream.Position = $pe + 24 + 68; $reader.ReadUInt16() | Should -Be 2
        }
        finally { $reader.Dispose() }
        [Reflection.AssemblyName]::GetAssemblyName($fixtureExe).Version | Should -Be ([version]'1.2.5.0')
        Set-Content -LiteralPath $fixtureScript -Encoding UTF8 -Value @'
$ErrorActionPreference='Stop'
Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class LauncherFixtureConsole { [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow(); }'
$root = Split-Path $PSScriptRoot -Parent
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
$data=[pscustomobject]@{ Console=[LauncherFixtureConsole]::GetConsoleWindow().ToInt64(); Major=$PSVersionTable.PSVersion.Major; Minor=$PSVersionTable.PSVersion.Minor; Apartment=[Threading.Thread]::CurrentThread.ApartmentState.ToString(); Elevated=$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator); Script=$PSCommandPath; WorkingDirectory=[Environment]::CurrentDirectory; Arguments=$args.Count; ModulePaths=$env:PSModulePath; DataFileCommand=(Get-Command Import-PowerShellDataFile -ErrorAction Stop).Name }
[IO.File]::WriteAllText((Join-Path $root 'started.tmp'),($data | ConvertTo-Json),(New-Object Text.UTF8Encoding($false)))
[IO.File]::Move((Join-Path $root 'started.tmp'),(Join-Path $root 'started.json'))
$watch=[Diagnostics.Stopwatch]::StartNew()
while (-not (Test-Path -LiteralPath (Join-Path $root 'stop')) -and $watch.ElapsedMilliseconds -lt 30000) { Start-Sleep -Milliseconds 30 }
exit 0
'@
        Start-LauncherFixture
        $signal = Join-Path $fixtureRoot 'started.json'
        $watch = [Diagnostics.Stopwatch]::StartNew()
        while (-not (Test-Path -LiteralPath $signal) -and $watch.ElapsedMilliseconds -lt 15000) { Start-Sleep -Milliseconds 30 }
        Test-Path -LiteralPath $signal | Should -BeTrue
        $data = Get-Content -LiteralPath $signal -Raw -Encoding UTF8 | ConvertFrom-Json
        $data.Console | Should -Be 0
        $data.Major | Should -Be 5
        $data.Minor | Should -Be 1
        $data.Apartment | Should -Be 'STA'
        $data.Script | Should -Be $fixtureScript
        $data.WorkingDirectory | Should -Be $fixtureRoot
        $data.Arguments | Should -Be 0
        $data.ModulePaths | Should -Not -Match 'poisoned-parent-modules'
        $data.DataFileCommand | Should -Be 'Import-PowerShellDataFile'
        $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
        $data.Elevated | Should -Be $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        $script:launcherProcess.HasExited | Should -BeFalse
        [IO.File]::WriteAllText((Join-Path $fixtureRoot 'stop'), 'stop')
        $script:launcherProcess.WaitForExit(8000) | Should -BeTrue
        $script:launcherProcess.ExitCode | Should -Be 0
        @(Get-LauncherFixtureLogs).Count | Should -Be 0
    }
    It 'drains child output and surfaces a bounded diagnostic when startup fails' {
        Set-Content -LiteralPath $fixtureScript -Encoding UTF8 -Value @'
[Console]::Out.Write('x' * 262144)
[Console]::Error.WriteLine('e' * 20000)
[Console]::Error.WriteLine('fixture-startup-failure')
exit 17
'@
        Start-LauncherFixture
        $text = Close-LauncherFixtureError
        $text | Should -Match 'fixture-startup-failure'
        $text | Should -Match 'Details were saved'
        $script:launcherProcess.ExitCode | Should -Be 17
        $logs = @(Get-LauncherFixtureLogs)
        $logs.Count | Should -Be 1
        $logs[0].Length | Should -BeLessThan 10000
        [IO.File]::ReadAllText($logs[0].FullName) | Should -Match 'fixture-startup-failure'
    }
    It 'reports a missing installed entry point without leaving an invisible host' {
        Start-LauncherFixture
        Close-LauncherFixtureError | Should -Match 'Repair or reinstall'
        $script:launcherProcess.ExitCode | Should -Be 1
    }
    It 'refuses caller-supplied arguments instead of starting an alternate script' {
        Set-Content -LiteralPath $fixtureScript 'throw "The fixture must not start."'
        Start-LauncherFixture '-File other.ps1'
        Close-LauncherFixtureError | Should -Match 'does not accept launcher arguments'
        $script:launcherProcess.ExitCode | Should -Be 1
    }
}
