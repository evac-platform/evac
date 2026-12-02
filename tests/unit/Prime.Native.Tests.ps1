#Requires -Version 7.0
BeforeAll {
    $script:Root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
    $script:ModulePath = Join-Path $script:Root 'src/Core/Native/Prime.Native.psd1'
    Import-Module $script:ModulePath -Force
    function script:Get-Sha([byte[]]$Bytes) {
        $a = [Security.Cryptography.SHA256]::Create()
        try { ([BitConverter]::ToString($a.ComputeHash($Bytes))).Replace('-', '').ToLowerInvariant() } finally { $a.Dispose() }
    }
}

Describe 'Prime.Native catalog' {
    It 'lists every native C# source the runtime compiles, each present in the tree' {
        foreach ($spec in @(Get-PrimeNativeAssemblySpec)) {
            foreach ($source in $spec.Sources) {
                Test-Path (Join-Path $script:Root "src/$($spec.Directory)/$source") | Should -BeTrue
            }
        }
    }
    It 'covers every helper assembly with distinct probe types' {
        $specs = @(Get-PrimeNativeAssemblySpec)
        $specs.Name | Sort-Object | Should -Be @('GptLayout', 'ImageReadLease', 'Macrium', 'VhdxCapture', 'VhdxRestore', 'VolumeFlags')
        @($specs.ProbeType | Select-Object -Unique).Count | Should -Be 6
    }
    It 'leaves no inline Add-Type compile in the runtime modules' {
        foreach ($file in Get-ChildItem (Join-Path $script:Root 'src') -Recurse -Include *.psm1, *.ps1 |
                Where-Object { $_.FullName -notmatch '[\\/](Qualification|Native)[\\/]' }) {
            Select-String -LiteralPath $file.FullName -Pattern 'Add-Type\s+(-TypeDefinition|-MemberDefinition|-Path)' |
                Should -BeNullOrEmpty -Because "$($file.Name) must load native code through Initialize-PrimeNativeAssembly"
        }
    }
    It 'rejects an unknown assembly name' {
        { Get-PrimeNativeAssemblySpec -Name 'Nope' } | Should -Throw
    }
}

Describe 'Prebuilt assembly verification' {
    BeforeEach {
        $script:Tmp = Join-Path ([IO.Path]::GetTempPath()) ("evac-native-" + [guid]::NewGuid().ToString('N'))
        $script:Spec = @{ Name = 'Fake'; Directory = 'Fake'; Sources = @('A.cs'); ProbeType = 'Prime.NoSuchProbeType.Fake'; ReferencedAssemblies = @() }
        $dir = Join-Path $script:Tmp 'Fake'
        [void][IO.Directory]::CreateDirectory((Join-Path $dir 'native'))
        [IO.File]::WriteAllText((Join-Path $dir 'A.cs'), 'class A {}')
        $script:DllBytes = [byte[]](1..64)
        [IO.File]::WriteAllBytes((Join-Path $dir 'native/Prime.Native.Fake.dll'), $script:DllBytes)
        $script:Write = {
            param([string]$SourceSha, [string]$DllSha, [string]$Header = 'evac-native 1 Fake')
            $lines = @($Header, "assembly $DllSha", "source $SourceSha A.cs")
            [IO.File]::WriteAllText((Join-Path $script:Tmp 'Fake/native/Prime.Native.Fake.dll.manifest'), (($lines -join "`n") + "`n"))
        }
        $script:Verify = { & (Get-Module Prime.Native) { param($s, $r) Import-PrimeVerifiedNativeAssembly -Spec $s -SrcRoot $r } $script:Spec $script:Tmp }
        $script:SourceSha = Get-Sha ([IO.File]::ReadAllBytes((Join-Path $script:Tmp 'Fake/A.cs')))
        $script:DllSha = Get-Sha $script:DllBytes
    }
    AfterEach { Remove-Item -LiteralPath $script:Tmp -Recurse -Force -ErrorAction SilentlyContinue }

    It 'refuses a DLL with no manifest' {
        & $script:Verify | Should -BeFalse
    }
    It 'refuses a manifest whose source hash no longer matches the shipped source' {
        & $script:Write ('0' * 64) $script:DllSha
        & $script:Verify | Should -BeFalse
    }
    It 'refuses a DLL whose bytes differ from the recorded hash' {
        & $script:Write $script:SourceSha ('f' * 64)
        & $script:Verify | Should -BeFalse
    }
    It 'refuses a manifest for a different assembly name' {
        & $script:Write $script:SourceSha $script:DllSha 'evac-native 1 Other'
        & $script:Verify | Should -BeFalse
    }
    It 'refuses a malformed manifest line' {
        [IO.File]::WriteAllText((Join-Path $script:Tmp 'Fake/native/Prime.Native.Fake.dll.manifest'), "evac-native 1 Fake`nbogus line here`nassembly x`n")
        & $script:Verify | Should -BeFalse
    }
    It 'refuses hash-matching bytes that are not a loadable assembly' {
        & $script:Write $script:SourceSha $script:DllSha
        & $script:Verify | Should -BeFalse
    }
}

Describe 'Prebuilt native assemblies (Windows PowerShell 5.1 round trip)' -Skip:(-not ($IsWindows -and (Test-Path (Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe')))) {
    It 'builds DLLs, loads them verified, and falls back after a source change' {
        $tmp = Join-Path ([IO.Path]::GetTempPath()) ("evac-native-rt-" + [guid]::NewGuid().ToString('N'))
        try {
            Copy-Item -LiteralPath (Join-Path $script:Root 'src') -Destination (Join-Path $tmp 'src') -Recurse
            $ps51 = Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
            $builder = Join-Path $script:Root 'build/New-ScoutNativeAssembly.ps1'
            Copy-Item -LiteralPath (Join-Path $script:Root 'launcher') -Destination (Join-Path $tmp 'launcher') -Recurse
            & $ps51 -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $builder -SrcRoot (Join-Path $tmp 'src') -LauncherRoot (Join-Path $tmp 'launcher') | Out-Null
            $LASTEXITCODE | Should -Be 0
            $probe = @'
param($Src)
Import-Module (Join-Path $Src 'Core\Native\Prime.Native.psd1') -Force
$ok = & (Get-Module Prime.Native) { param($s, $r) Import-PrimeVerifiedNativeAssembly -Spec $s -SrcRoot $r } (Get-PrimeNativeAssemblySpec -Name ImageReadLease) $Src
"verified=$ok"
Initialize-PrimeNativeAssembly -Name ImageReadLease -SrcRoot $Src
"type=$([bool]('Prime.Restore.ImageReadLease' -as [type]))"
'@
            $probePath = Join-Path $tmp 'probe.ps1'
            Set-Content -LiteralPath $probePath -Value $probe
            $out = (& $ps51 -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $probePath -Src (Join-Path $tmp 'src')) -join ';'
            $out | Should -Match 'verified=True'
            $out | Should -Match 'type=True'
            Add-Content -LiteralPath (Join-Path $tmp 'src/Restore/RestoreImageReadLease.cs') -Value '// changed'
            $out = (& $ps51 -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $probePath -Src (Join-Path $tmp 'src')) -join ';'
            $out | Should -Match 'verified=False'
            $out | Should -Match 'type=True'

            # Launcher console helper: verified load, then fallback after a source change.
            $launcherProbe = @'
param($Launcher)
$ErrorActionPreference = 'Stop'
. (Join-Path $Launcher 'ConsoleHost.ps1')
$ok = Import-PrimeLauncherNativeAssembly -SourcePath (Join-Path $Launcher 'ConsoleNativeMethods.cs') -DllPath (Join-Path $Launcher 'native\Prime.Launcher.Console.dll')
"verified=$ok"
'@
            $launcherProbePath = Join-Path $tmp 'launcher-probe.ps1'
            Set-Content -LiteralPath $launcherProbePath -Value $launcherProbe
            $out = (& $ps51 -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $launcherProbePath -Launcher (Join-Path $tmp 'launcher')) -join ';'
            $out | Should -Match 'verified=True'
            Add-Content -LiteralPath (Join-Path $tmp 'launcher/ConsoleNativeMethods.cs') -Value '// changed'
            $out = (& $ps51 -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $launcherProbePath -Launcher (Join-Path $tmp 'launcher')) -join ';'
            $out | Should -Match 'verified=False'
        } finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
