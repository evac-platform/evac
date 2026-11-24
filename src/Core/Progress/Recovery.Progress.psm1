#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

function Format-RecoveryActivityProgress {
    param([string]$Activity,[TimeSpan]$Elapsed,
        [Collections.IDictionary]$ProgressState,[int]$Tick=0,
        [ValidateRange(40,240)][int]$Width=78)
    $barWidth=16
    $percentText='working'
    if ($null -ne $ProgressState -and [long]$ProgressState.TotalBytes -gt 0) {
        $fraction=[Math]::Max(0.0,[Math]::Min(1.0,[double]$ProgressState.CompletedBytes/[double]$ProgressState.TotalBytes))
        $filled=[int][Math]::Floor($barWidth*$fraction)
        $bar=('='*$filled)+(' '*($barWidth-$filled))
        $percentText=('{0,3:N0}%' -f [Math]::Floor(100*$fraction))
    }
    else {
        # An activity bar, not an invented completion percentage.
        $offset=[Math]::Abs($Tick % ($barWidth-2))
        $bar=(' '*$offset)+'==='+(' '*($barWidth-$offset-3))
    }
    $prefix='['+$bar+'] '+$percentText+' '
    $suffix=' '+$Elapsed.ToString('hh\:mm\:ss')
    $available=[Math]::Max(0,$Width-$prefix.Length-$suffix.Length)
    $label=([string]$Activity).Replace("`r",' ').Replace("`n",' ')
    if ($label.Length -gt $available) { $label=$label.Substring(0,$available) }
    return ($prefix+$label+$suffix).PadRight($Width)
}

function Test-RecoveryActivityConsole {
    try { return -not [Console]::IsOutputRedirected -and [Console]::WindowWidth -gt 40 }
    catch { return $false }
}

function Start-RecoveryActivityHeartbeat {
    param([string]$Activity,[Collections.IDictionary]$ProgressState)
    if (-not (Test-RecoveryActivityConsole)) { return $null }
    $stop=New-Object Threading.ManualResetEvent($false)
    $worker=[PowerShell]::Create()
    try {
        $formatterSource=${function:Format-RecoveryActivityProgress}.ToString()
        [void]$worker.AddScript({
            param($Stop,$Activity,$ProgressState,$FormatterSource)
            $timer=[Diagnostics.Stopwatch]::StartNew()
            $format=[scriptblock]::Create($FormatterSource)
            $tick=0
            while (-not $Stop.WaitOne(1000)) {
                # A separate runspace only displays status. The operation and
                # all storage/confirmation work stay on the calling thread.
                try {
                    $width=[Math]::Max(40,[Math]::Min(240,[Console]::WindowWidth-1))
                    $line=& $format -Activity $Activity -Elapsed $timer.Elapsed -ProgressState $ProgressState -Tick $tick -Width $width
                    [Console]::Write("`r"+$line)
                    $tick++
                }
                catch { }
            }
        }).AddArgument($stop).AddArgument($Activity).AddArgument($ProgressState).AddArgument($formatterSource)
        $handle=$worker.BeginInvoke()
        return [pscustomobject]@{Stop=$stop;Worker=$worker;Handle=$handle}
    }
    catch {
        $worker.Dispose();$stop.Dispose()
        # Status display must never prevent the actual recovery operation.
        return $null
    }
}

function Stop-RecoveryActivityHeartbeat {
    param([AllowNull()][object]$Heartbeat)
    if ($null -eq $Heartbeat) { return }
    try {
        [void]$Heartbeat.Stop.Set()
        [void]$Heartbeat.Worker.EndInvoke($Heartbeat.Handle)
    }
    catch { }
    finally { $Heartbeat.Worker.Dispose();$Heartbeat.Stop.Dispose() }
}

function Invoke-RecoveryActivity {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Activity,
        [Parameter(Mandatory)][scriptblock]$ScriptBlock,
        [object[]]$ArgumentList=@(),
        [Collections.IDictionary]$ProgressState
    )
    $timer=[Diagnostics.Stopwatch]::StartNew()
    $interactive=Test-RecoveryActivityConsole
    if ($interactive) {
        $width=[Math]::Max(40,[Math]::Min(240,[Console]::WindowWidth-1))
        Write-Host -NoNewline (Format-RecoveryActivityProgress -Activity $Activity -Elapsed $timer.Elapsed -ProgressState $ProgressState -Width $width)
    }
    else { Write-Host "[WORK] $Activity" }
    $heartbeat=Start-RecoveryActivityHeartbeat -Activity $Activity -ProgressState $ProgressState
    $succeeded=$false
    try {
        & $ScriptBlock @ArgumentList
        $succeeded=$true
    }
    finally {
        Stop-RecoveryActivityHeartbeat -Heartbeat $heartbeat
        if ($interactive) {
            try { [Console]::Write("`r"+(' '*[Math]::Max(1,[Console]::WindowWidth-1))+"`r") } catch { }
        }
        $status=if($succeeded){'DONE'}else{'FAILED'}
        Write-Host ('[{0}] {1} | elapsed {2}' -f $status,$Activity,$timer.Elapsed.ToString('hh\:mm\:ss'))
    }
}

function Get-RecoveryFileSha256 {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$LiteralPath,[string]$Activity='Hashing')
    $stream=$null;$algorithm=$null
    try {
        $stream=[IO.File]::OpenRead($LiteralPath)
        $algorithm=[Security.Cryptography.SHA256]::Create()
        $progress=[hashtable]::Synchronized(@{CompletedBytes=[long]0;TotalBytes=[long]$stream.Length})
        $hashWork={
            param($Stream,$Algorithm,$Progress)
            $buffer=New-Object byte[] (4MB)
            while (($count=$Stream.Read($buffer,0,$buffer.Length)) -gt 0) {
                [void]$Algorithm.TransformBlock($buffer,0,$count,$null,0)
                $Progress.CompletedBytes=[long]$Progress.CompletedBytes+$count
            }
            [void]$Algorithm.TransformFinalBlock((New-Object byte[] 0),0,0)
            return ([BitConverter]::ToString($Algorithm.Hash)).Replace('-','').ToLowerInvariant()
        }
        if ($stream.Length -ge 1MB) {
            return Invoke-RecoveryActivity -Activity "$Activity $([IO.Path]::GetFileName($LiteralPath))" `
                -ScriptBlock $hashWork -ArgumentList @($stream,$algorithm,$progress) -ProgressState $progress
        }
        return & $hashWork $stream $algorithm $progress
    }
    finally {
        if ($null -ne $algorithm) { $algorithm.Dispose() }
        if ($null -ne $stream) { $stream.Dispose() }
    }
}
Export-ModuleMember -Function 'Invoke-RecoveryActivity','Get-RecoveryFileSha256'
