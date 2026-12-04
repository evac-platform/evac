#Requires -Version 5.1
<#
Disposable ordinary-file comparison; run after other builds/I/O finish:
  powershell.exe -NoProfile -File tests/qualification/Measure-VhdxRestoreFileIo.ps1 -SizeMiB 512 -Repetitions 3
Compare medians grouped by WriteMiB/VerifyMiB, against 1/1. Hold one size at
1 to isolate the other phase. WriteSeconds includes source SHA-256 and durable
flush/boot-prefix commit; VerifySeconds includes ordered read-back SHA-256.
Stage boundaries are sampled (~1 ms plus scheduling), not device telemetry.
Null phase timings mean the phase transition was missed; increase file size.
This is buffered file I/O with warm caches, not raw-disk/WinPE qualification.
No cache purge, elevation, mount, device discovery, or existing-file writes.
#>
[CmdletBinding()]
param(
    [ValidateSet(1,4,8)][int[]]$WriteMiB=@(1,4,8),
    [ValidateSet(1,4,8)][int[]]$VerifyMiB=@(1,4,8),
    [ValidateRange(3,4096)][int]$SizeMiB=128,
    [ValidateRange(1,10)][int]$Repetitions=1
)
$ErrorActionPreference='Stop'
if(-not ('Prime.VhdxRestore.CopyJob' -as [type])){Add-Type -Path (Join-Path $PSScriptRoot '../../src/Restore/VhdxRestoreNative.cs')}
$directory=Join-Path ([IO.Path]::GetTempPath()) ('evac-io-'+[Guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($directory)
$sourcePath=Join-Path $directory 'source.bin';$targetPath=Join-Path $directory 'target.bin'
try {
    $file=[IO.File]::Open($sourcePath,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try {
        $buffer=New-Object byte[] (1MB);$random=[Random]::new(731)
        for($i=0;$i -lt $SizeMiB;$i++){$random.NextBytes($buffer);$file.Write($buffer,0,$buffer.Length)}
        $file.Flush($true)
    } finally {$file.Dispose()}
    $digest=(Get-FileHash -LiteralPath $sourcePath -Algorithm SHA256).Hash.ToLowerInvariant()
    for($run=1;$run -le $Repetitions;$run++){
        # Alternate order to expose some ordering/cache bias across repetitions.
        $writes=@($WriteMiB);$reads=@($VerifyMiB)
        if($run%2 -eq 0){[Array]::Reverse($writes);[Array]::Reverse($reads)}
        foreach($w in $writes){foreach($v in $reads){
            $inputStream=$null;$outputStream=$null;$job=$null
            try {
                $inputStream=[IO.FileStream]::new($sourcePath,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read,1)
                $outputStream=[IO.FileStream]::new($targetPath,[IO.FileMode]::CreateNew,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None,1)
                $outputStream.SetLength([long]$SizeMiB*1MB)
                $job=[Prime.VhdxRestore.CopyJob]::new($w,$v)
                $verifyAt=$null;$watch=[Diagnostics.Stopwatch]::StartNew()
                $job.Start($inputStream,$outputStream,$inputStream.Length,$digest)
                while(-not $job.Complete){
                    if($null -eq $verifyAt -and $job.Stage -eq 'Verifying'){$verifyAt=$watch.Elapsed.TotalSeconds}
                    Start-Sleep -Milliseconds 1
                }
                $elapsed=$watch.Elapsed.TotalSeconds;$job.CheckResult()
                [pscustomobject]@{
                    Run=$run;WriteMiB=$w;VerifyMiB=$v;SizeMiB=$SizeMiB
                    WriteSeconds=$verifyAt
                    VerifySeconds=$(if($null -ne $verifyAt){$elapsed-$verifyAt}else{$null})
                    TotalSeconds=$elapsed;VerifiedSha256=$job.VerifiedSha256
                }
            } finally {
                if($job){$job.Dispose()};if($inputStream){$inputStream.Dispose()};if($outputStream){$outputStream.Dispose()}
                if([IO.File]::Exists($targetPath)){[IO.File]::Delete($targetPath)}
            }
        }}
    }
} finally {
    # Delete only the two paths created here, then the now-empty unique folder.
    if([IO.File]::Exists($sourcePath)){[IO.File]::Delete($sourcePath)}
    [IO.Directory]::Delete($directory,$false)
}
