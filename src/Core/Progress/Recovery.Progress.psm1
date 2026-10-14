#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'

function Start-RecoveryActivityHeartbeat {
    param([string]$Activity,[Collections.IDictionary]$ProgressState)
    $stop=New-Object Threading.ManualResetEvent($false)
    $worker=[PowerShell]::Create()
    try {
        [void]$worker.AddScript({
            param($Stop,$Activity,$ProgressState)
            $timer=[Diagnostics.Stopwatch]::StartNew()
            [long]$previousBytes=0
            $lastAdvance=[TimeSpan]::Zero
            while (-not $Stop.WaitOne(5000)) {
                $elapsed=$timer.Elapsed
                $detail='native progress unavailable'
                if ($null -ne $ProgressState) {
                    [long]$completed=$ProgressState.CompletedBytes
                    [long]$total=$ProgressState.TotalBytes
                    if ($completed -gt $previousBytes) {
                        $lastAdvance=$elapsed
                        $previousBytes=$completed
                    }
                    $percent=if($total -gt 0){100.0*$completed/$total}else{100.0}
                    $rate=$completed / 1MB / [Math]::Max(0.001,$elapsed.TotalSeconds)
                    $detail=('{0:N1}% | {1:N2}/{2:N2} GiB | {3:N1} MiB/s' -f $percent,($completed/1GB),($total/1GB),$rate)
                    if (($elapsed-$lastAdvance).TotalSeconds -ge 15) {
                        $detail+=' | no new bytes for '+($elapsed-$lastAdvance).ToString('hh\:mm\:ss')
                    }
                }
                # A separate runspace only displays status. The operation and
                # all storage/confirmation work stay on the calling thread.
                try { [Console]::WriteLine('[WORK] {0} | elapsed {1} | {2}', $Activity,$elapsed.ToString('hh\:mm\:ss'),$detail) }
                catch { }
            }
        }).AddArgument($stop).AddArgument($Activity).AddArgument($ProgressState)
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
    Write-Host "[WORK] $Activity"
    $heartbeat=Start-RecoveryActivityHeartbeat -Activity $Activity -ProgressState $ProgressState
    $succeeded=$false
    try {
        & $ScriptBlock @ArgumentList
        $succeeded=$true
    }
    finally {
        Stop-RecoveryActivityHeartbeat -Heartbeat $heartbeat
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
