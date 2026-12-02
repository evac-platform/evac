#Requires -Version 7.2
<#
.SYNOPSIS
Runs the Pester unit suite sharded across parallel pwsh processes.

.DESCRIPTION
Each shard is a separate process with its own module/global state, so tests that
mock host commands cannot interfere with one another. Every test file runs
exactly once; any failure, container failure or crashed shard fails the run.
The mock-binding shims in tests/CiShims.ps1 are loaded in every shard and never
perform real storage or imaging work.
#>
[CmdletBinding()]
param(
    [string] $Path = (Join-Path $PSScriptRoot '..' 'tests' 'unit'),
    [ValidateRange(1, 64)]
    [int] $Shards = [Math]::Min(8, [Math]::Max(1, [Environment]::ProcessorCount))
)

$ErrorActionPreference = 'Stop'
$shimPath = (Resolve-Path (Join-Path $PSScriptRoot '..' 'tests' 'CiShims.ps1')).Path
$files = @(Get-ChildItem -LiteralPath $Path -Recurse -File -Filter '*.Tests.ps1' |
    Sort-Object Length -Descending)
if ($files.Count -eq 0) { throw "No test files found under $Path." }

# Longest-first greedy balancing by file size as a cost proxy.
$count = [Math]::Min($Shards, $files.Count)
$buckets = 0..($count - 1) | ForEach-Object { [pscustomobject]@{ Size = 0L; Files = [System.Collections.Generic.List[string]]::new() } }
foreach ($file in $files) {
    $target = $buckets | Sort-Object Size | Select-Object -First 1
    $target.Size += $file.Length
    $target.Files.Add($file.FullName)
}

$watch = [System.Diagnostics.Stopwatch]::StartNew()
$results = $buckets | ForEach-Object -ThrottleLimit $count -Parallel {
    $shard = $_
    $shim = $using:shimPath
    $list = $shard.Files.ToArray() | ConvertTo-Json -Compress
    $script = @'
param($Shim, $ListJson)
$ErrorActionPreference = 'Stop'
. $Shim
Import-Module Pester -MinimumVersion 5.5.0
# ProcessStartInfo-based Windows PowerShell workers inherit PSModulePath as-is.
# Keep this host's bundled PowerShell 7 modules out of their search path; the
# current process already loaded its utility commands and Pester above.
if ($env:OS -eq 'Windows_NT') {
    $hostModules = Join-Path $PSHOME 'Modules'
    $env:PSModulePath = ($env:PSModulePath -split [IO.Path]::PathSeparator |
        Where-Object { $_.TrimEnd('\', '/') -ne $hostModules.TrimEnd('\', '/') }) -join [IO.Path]::PathSeparator
}
$files = @($ListJson | ConvertFrom-Json)
$cfg = New-PesterConfiguration
$cfg.Run.Path = $files
$cfg.Run.PassThru = $true
$cfg.Run.Exit = $false
$cfg.Output.Verbosity = 'None'
$r = Invoke-Pester -Configuration $cfg
[pscustomobject]@{ Total = $r.TotalCount; Passed = $r.PassedCount; Failed = $r.FailedCount; Containers = $r.FailedContainersCount; Result = $r.Result;
    FailedTests = @($r.Failed | ForEach-Object { $_.ExpandedPath }) } | ConvertTo-Json -Compress
'@
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("evac-shard-" + [guid]::NewGuid().ToString('N') + '.ps1')
    Set-Content -LiteralPath $tmp -Value $script -Encoding UTF8
    try {
        $out = & pwsh -NoProfile -NonInteractive -File $tmp -Shim $shim -ListJson $list 2>&1
        $json = $out | Where-Object { $_ -is [string] -and $_.StartsWith('{') } | Select-Object -Last 1
        [pscustomobject]@{ ExitCode = $LASTEXITCODE; Summary = $json; Output = ($out | Out-String) }
    } finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    }
}
$watch.Stop()

$total = 0; $passed = 0; $failed = 0; $bad = $false
foreach ($r in $results) {
    if ($r.ExitCode -ne 0) {
        $bad = $true
        Write-Host "Shard process exited with code $($r.ExitCode)."
        Write-Host $r.Output
        continue
    }
    if (-not $r.Summary) { $bad = $true; Write-Host $r.Output; continue }
    $s = $r.Summary | ConvertFrom-Json
    $total += $s.Total; $passed += $s.Passed; $failed += $s.Failed
    if ($s.Failed -gt 0 -or $s.Containers -gt 0 -or $s.Result -ne 'Passed') {
        $bad = $true
        $s.FailedTests | ForEach-Object { Write-Host "FAILED: $_" }
        if ($s.Containers -gt 0) { Write-Host $r.Output }
    }
}
Write-Host ("Pester: {0} tests, {1} passed, {2} failed across {3} shard(s) in {4:n1}s." -f $total, $passed, $failed, $count, $watch.Elapsed.TotalSeconds)
if ($bad -or $failed -gt 0) { exit 1 }
