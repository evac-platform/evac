function Set-RecoveryConsoleMaximized {
    [CmdletBinding()]
    param()

    try {
        $nativeType = 'RecoveryPlatform.ConsoleNativeMethods' -as [type]
        if ($null -eq $nativeType) {
            $nativeType = Add-Type -Namespace RecoveryPlatform `
                -Name ConsoleNativeMethods `
                -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("kernel32.dll")]
public static extern System.IntPtr GetConsoleWindow();

[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern bool ShowWindow(System.IntPtr windowHandle, int command);
'@ `
                -PassThru `
                -ErrorAction Stop
        }

        $windowHandle = $nativeType::GetConsoleWindow()
        if ($windowHandle -eq [IntPtr]::Zero) {
            return $false
        }
        [void]$nativeType::ShowWindow($windowHandle, 3)
        return $true
    }
    catch {
        Write-Verbose "Unable to maximize the recovery console: $($_.Exception.Message)"
        return $false
    }
}
