#Requires -Version 5.1
[CmdletBinding()]
param([switch]$ListOnly)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'Evac.VhdxDiagnostics.psm1') -Force

function Select-DiagnosticItem {
    param([array]$Items,[string]$Prompt)
    if ($Items.Count -eq 0) { throw 'No eligible choices were discovered.' }
    $answer=([string](Read-Host "$Prompt (blank cancels)")).Trim()
    if (-not $answer) { throw [OperationCanceledException]::new('Cancelled.') }
    [int]$index=0
    if (-not [int]::TryParse($answer,[ref]$index) -or $index -lt 1 -or $index -gt $Items.Count) { throw 'Choose one of the displayed numbers.' }
    return $Items[$index-1]
}

try {
    Write-Host 'EVAC VHDX SOURCE DIAGNOSTICS'
    $disks=@(Get-EvacDiagnosticDisks)
    for ($i=0;$i -lt $disks.Count;$i++) {
        $d=$disks[$i]
        Write-Host ('{0}. Disk {1}: {2}; {3:N2} GiB; {4}; boot={5}; system={6}; offline={7}; read-only={8}; ID={9}' -f
            ($i+1),$d.Number,$d.FriendlyName,($d.Size/1GB),$d.BusType,$d.IsBoot,$d.IsSystem,$d.IsOffline,$d.IsReadOnly,$d.UniqueId)
    }
    if ($ListOnly) { return }
    $source=Select-DiagnosticItem $disks 'Select the disk you tried to capture'
    $snapshot=Get-EvacDiagnosticSnapshot $source
    $destinations=@()
    foreach ($volume in @(Get-Volume -ErrorAction Stop | Where-Object { $_.DriveLetter -and $_.FileSystem -in @('NTFS','exFAT','FAT32') })) {
        try {
            $p=Get-Partition -DriveLetter $volume.DriveLetter -ErrorAction Stop
            $d=Get-Disk -Number $p.DiskNumber -ErrorAction Stop
            if ($d.Number -eq $source.Number -or $d.IsReadOnly -ne $false -or $d.IsOffline -ne $false -or $volume.SizeRemaining -lt 10MB) { continue }
            $destinations += [pscustomobject]@{DriveLetter=[string]$volume.DriveLetter;Label=$volume.FileSystemLabel
                DiskUniqueId=[string]$d.UniqueId;DiskSerialNumber=[string]$d.SerialNumber;DiskSize=$d.Size
                Offset=$p.Offset;Size=$p.Size;PartitionNumber=$p.PartitionNumber}
        } catch { Write-Host ('Skipping unavailable report destination: '+$_.Exception.Message) }
    }
    for ($i=0;$i -lt $destinations.Count;$i++) { Write-Host ('{0}. {1}: {2}' -f ($i+1),$destinations[$i].DriveLetter,$destinations[$i].Label) }
    $destination=Select-DiagnosticItem $destinations 'Select a separate drive for the diagnostic report'
    $reportPath=Join-Path ($destination.DriveLetter+':\EvacEvidence\EvacVhdxDiagnostics') ('diagnostic-'+[DateTime]::Now.ToString('yyyyMMdd-HHmmss')+'-'+[Guid]::NewGuid().ToString('N').Substring(0,8)+'.json')
    $winpe=Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT'
    $report=[ordered]@{SchemaId='evac.vhdx-diagnostic';SchemaVersion='1.0';AtUtc=[DateTime]::UtcNow.ToString('o')
        Environment=[ordered]@{WinPE=$winpe;PowerShell=[string]$PSVersionTable.PSVersion;SystemRoot=$env:SystemRoot;PEBootType=$null}
        Baseline=$snapshot;RuntimeBuild=$null;CaptureRecords=@();Probe=$null;ProbeError=$null;After=$null}
    try { $report.Environment.PEBootType=(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control' -Name PEBootType -ErrorAction Stop).PEBootType } catch { }
    try {
        $runtimePath=Join-Path ($env:SystemDrive+'\') 'EVAC\build-provenance.json'
        if ((Test-Path -LiteralPath $runtimePath -PathType Leaf) -and (Get-Item -LiteralPath $runtimePath).Length -le 2MB) {
            $report.RuntimeBuild=Get-Content -LiteralPath $runtimePath -Raw | ConvertFrom-Json
        }
    } catch { $report.ProbeError='Runtime build record: '+$_.Exception.Message }
    # Save before any optional state test so baseline survives an interrupted probe.
    Save-EvacDiagnosticReport $report $destination $reportPath $source
    try {
        $roots=@($destinations | ForEach-Object { $_.DriveLetter+':\' })
        $report.CaptureRecords=@(Read-EvacDiagnosticCaptureRecords $roots)
    } catch { $report.ProbeError=$_.Exception.Message }
    Save-EvacDiagnosticReport $report $destination $reportPath $source
    Write-Host 'Baseline saved. Choose a check:'
    Write-Host '1. Finish with read-only discovery'
    Write-Host '2. Test read-only and offline flags independently, restoring each afterward'
    Write-Host '3. Test holding source volume locks together, then release them'
    Write-Host '4. Both checks: disk flags first, then volume locks after successful cleanup'
    $mode=Select-DiagnosticItem @(1,2,3,4) 'Check number'
    if ($mode -ne 1) {
        Write-Host ('SOURCE: Disk {0}, ID {1}, {2:N2} GiB' -f $source.Number,$source.UniqueId,($source.Size/1GB))
        if ($mode -in @(2,4)) {
            Write-Host 'REVIEW: attempt read-only=true, restore it; then offline=true, restore it. Access may be interrupted briefly.'
        }
        if ($mode -in @(3,4)) {
            Write-Host 'REVIEW: flush and lock the discovered source volumes together, then release every handle. Volume access is blocked briefly.'
            foreach ($partition in $snapshot.Partitions) {
                Write-Host ('  Source partition {0}: {1:N2} GiB; {2}' -f $partition.PartitionNumber,($partition.Size/1GB),($partition.AccessPaths -join ', '))
            }
        }
        Write-Host ('Report writes: '+$reportPath)
        $confirmed=([string](Read-Host 'Was Windows shut down cleanly, and should this temporary test proceed? Y to start')).Trim() -ieq 'Y'
        if ($confirmed) {
            try {
                if ($mode -eq 4) {
                    $report.Probe=[ordered]@{DiskFlags=$null;VolumeLocks=$null;VolumeLocksSkippedReason=$null}
                    $report.Probe.DiskFlags=Invoke-EvacDiagnosticFlagProbe $source $true
                    $failedCleanup=@($report.Probe.DiskFlags.Steps | Where-Object { $_.RestoreErrors.Count -gt 0 })
                    if ($failedCleanup.Count -gt 0 -or $null -ne $report.Probe.DiskFlags.AfterError) {
                        $report.Probe.VolumeLocksSkippedReason='Source cleanup/identity was not established; no further state test was run.'
                    } else {
                        Save-EvacDiagnosticReport $report $destination $reportPath $source
                        if (-not ('Evac.Diagnostics.VolumeLockProbe' -as [type])) { Add-Type -Path (Join-Path $PSScriptRoot 'VolumeLockProbe.cs') }
                        $report.Probe.VolumeLocks=Invoke-EvacDiagnosticLockProbe $source $true
                    }
                } elseif ($mode -eq 2) { $report.Probe=Invoke-EvacDiagnosticFlagProbe $source $true }
                else {
                    if (-not ('Evac.Diagnostics.VolumeLockProbe' -as [type])) { Add-Type -Path (Join-Path $PSScriptRoot 'VolumeLockProbe.cs') }
                    $report.Probe=Invoke-EvacDiagnosticLockProbe $source $true
                }
            } catch { $report.ProbeError=$_.Exception.ToString() }
            finally {
                try { $report.After=Get-EvacDiagnosticSnapshot $source } catch { $report.ProbeError=[string]$report.ProbeError+'; after-state: '+$_.Exception.Message }
                Save-EvacDiagnosticReport $report $destination $reportPath $source
            }
        }
    }
    Write-Host ('Diagnostic report: '+$reportPath)
    if ($null -ne $report.Probe) { Write-Host ($report.Probe | ConvertTo-Json -Depth 12) }
    if ($report.ProbeError) { Write-Host ('Probe error: '+$report.ProbeError) }
} catch {
    Write-Host ('Diagnostics stopped: '+$_.Exception.Message)
    if (Get-Variable reportPath -ErrorAction SilentlyContinue) { Write-Host ('Previously saved report: '+$reportPath) }
    exit 1
}
