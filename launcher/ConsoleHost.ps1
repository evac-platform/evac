function Import-PrimeLauncherNativeAssembly {
    # The launcher runs before any platform module loads, so it carries its own
    # small verifier. A prebuilt DLL is used only when its manifest matches both
    # the DLL bytes and the shipped source (SHA-256); anything else returns
    # $false and the caller compiles the source in memory as before.
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$SourcePath, [Parameter(Mandatory)][string]$DllPath)

    try {
        $manifestPath = $DllPath + '.manifest'
        if (-not ([IO.File]::Exists($DllPath) -and [IO.File]::Exists($manifestPath))) { return $false }
        $lines = [IO.File]::ReadAllLines($manifestPath)
        if ($lines.Count -ne 3 -or $lines[0] -cne 'evac-native 1 LauncherConsole') { return $false }
        $assemblyParts = $lines[1].Split(' ', 2)
        $sourceParts = $lines[2].Split(' ', 3)
        $sourceName = [IO.Path]::GetFileName($SourcePath)
        if ($assemblyParts[0] -cne 'assembly' -or $sourceParts[0] -cne 'source' -or
                $sourceParts.Count -ne 3 -or $sourceParts[2] -cne $sourceName) { return $false }
        $algorithm = [Security.Cryptography.SHA256]::Create()
        try {
            $sourceHash = ([BitConverter]::ToString($algorithm.ComputeHash([IO.File]::ReadAllBytes($SourcePath)))).Replace('-', '').ToLowerInvariant()
            if ($sourceHash -cne $sourceParts[1]) { return $false }
            # Hash and load the same in-memory bytes so the file cannot change between.
            $dllBytes = [IO.File]::ReadAllBytes($DllPath)
            $dllHash = ([BitConverter]::ToString($algorithm.ComputeHash($dllBytes))).Replace('-', '').ToLowerInvariant()
            if ($dllHash -cne $assemblyParts[1]) { return $false }
        }
        finally { $algorithm.Dispose() }
        [void][Reflection.Assembly]::Load($dllBytes)
        return $null -ne ('Prime.ConsoleNativeMethods' -as [type])
    }
    catch { return $false }
}

function Set-PrimeConsoleTitle {
    [CmdletBinding()]
    param($HostUI = $Host.UI)

    try {
        $raw = $HostUI.RawUI
        if ($null -eq $raw) { return }
        $raw.WindowTitle = 'EVAC Prime'
    }
    catch {
        Write-Verbose "Unable to set the EVAC console title: $($_.Exception.Message)"
    }
}

function Get-PrimeConsoleWindowHandle {
    [CmdletBinding()]
    param()

    try {
        $nativeType = 'Prime.ConsoleNativeMethods' -as [type]
        if ($null -eq $nativeType) {
            $sourcePath = Join-Path $PSScriptRoot 'ConsoleNativeMethods.cs'
            $dllPath = Join-Path (Join-Path $PSScriptRoot 'native') 'Prime.Launcher.Console.dll'
            if (-not (Import-PrimeLauncherNativeAssembly -SourcePath $sourcePath -DllPath $dllPath)) {
                Add-Type -Path $sourcePath -ErrorAction Stop
            }
            $nativeType = 'Prime.ConsoleNativeMethods' -as [type]
        }

        return $nativeType::GetConsoleWindow()
    }
    catch {
        Write-Verbose "Unable to get the EVAC console handle: $($_.Exception.Message)"
        return [IntPtr]::Zero
    }
}

function Set-PrimeConsoleMaximized {
    [CmdletBinding()]
    param()

    try {
        $windowHandle = Get-PrimeConsoleWindowHandle
        if ($windowHandle -eq [IntPtr]::Zero) {
            return $false
        }
        $nativeType = 'Prime.ConsoleNativeMethods' -as [type]
        [void]$nativeType::ShowWindow($windowHandle, 3)
        return $true
    }
    catch {
        Write-Verbose "Unable to maximize the EVAC console: $($_.Exception.Message)"
        return $false
    }
}
