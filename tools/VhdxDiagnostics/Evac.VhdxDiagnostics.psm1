#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-EvacDiagnosticValue {
    param($Object, [string]$Name)
    if ($null -ne $Object -and $null -ne $Object.PSObject.Properties[$Name]) { return $Object.$Name }
    return $null
}

function ConvertTo-EvacDiagnosticError {
    param($Record)
    $exceptions = @(); $exception = $Record.Exception
    while ($null -ne $exception) {
        $exceptions += [pscustomobject]@{
            Type=$exception.GetType().FullName; Message=$exception.Message; HResult=$exception.HResult
            NativeErrorCode=(Get-EvacDiagnosticValue $exception 'NativeErrorCode')
            StatusCode=([string](Get-EvacDiagnosticValue $exception 'StatusCode'))
        }
        $exception = $exception.InnerException
    }
    [pscustomobject]@{FullyQualifiedErrorId=$Record.FullyQualifiedErrorId
        Category=[string]$Record.CategoryInfo.Category; Details=[string]$Record.ErrorDetails
        Exceptions=$exceptions}
}

function Get-EvacDiagnosticDisks {
    @(Get-Disk -ErrorAction Stop | Sort-Object Number | Select-Object Number,FriendlyName,
        UniqueId,SerialNumber,Size,LogicalSectorSize,PhysicalSectorSize,PartitionStyle,
        BusType,IsBoot,IsSystem,IsOffline,IsReadOnly,OfflineReason,OperationalStatus,HealthStatus,Path,Location)
}

function Assert-EvacDiagnosticSource {
    param([Parameter(Mandatory)]$Source)
    if ([string]::IsNullOrWhiteSpace([string]$Source.UniqueId)) { throw 'Source lacks a stable UniqueId.' }
    $matches = @(Get-EvacDiagnosticDisks | Where-Object UniqueId -CEQ $Source.UniqueId)
    if ($matches.Count -ne 1) { throw 'Selected source identity is missing or ambiguous.' }
    $disk = $matches[0]
    foreach ($field in @('Number','UniqueId','SerialNumber','Size','LogicalSectorSize','PhysicalSectorSize','PartitionStyle','BusType')) {
        if ([string]$disk.$field -cne [string]$Source.$field) { throw "Selected source changed: $field." }
    }
    return $disk
}

function Test-EvacDiagnosticWinPE {
    Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT'
}

function Get-EvacDiagnosticScriptDisk {
    if ($PSScriptRoot -notmatch '^([A-Za-z]):\\') { throw 'Diagnostic script location is not a local drive.' }
    $letter=$Matches[1]
    try {
        $partition=Get-Partition -DriveLetter $letter -ErrorAction Stop
        return Get-Disk -Number $partition.DiskNumber -ErrorAction Stop
    } catch {
        # A kit explicitly copied to WinPE's RAM filesystem has no physical disk.
        if ($PSScriptRoot.StartsWith($env:SystemRoot+'\',[StringComparison]::OrdinalIgnoreCase)) { return $null }
        throw 'Cannot establish which physical disk holds the diagnostic kit.'
    }
}

function Assert-EvacDiagnosticProbeAllowed {
    param($Source)
    if (-not (Test-EvacDiagnosticWinPE)) { throw 'Protection probes require WinPE. Discovery is available on ordinary Windows.' }
    $disk = Assert-EvacDiagnosticSource $Source
    $scriptDisk=Get-EvacDiagnosticScriptDisk
    if ($null -ne $scriptDisk -and [string]$scriptDisk.UniqueId -ceq [string]$disk.UniqueId) {
        throw 'The diagnostic/recovery media cannot be the source of a protection probe.'
    }
    # Unknown flags do not establish that the disk is safe to temporarily change.
    if ($disk.IsBoot -ne $false -or $disk.IsSystem -ne $false -or
        $disk.IsOffline -notin @($true,$false) -or $disk.IsReadOnly -notin @($true,$false)) {
        throw 'Source is reported boot/system, or its protection flags are unknown. Collected discovery explains the refusal; no probe was run.'
    }
    return $disk
}

function Set-EvacDiagnosticFlag {
    param($Source, [ValidateSet('IsReadOnly','IsOffline')][string]$Flag, [bool]$Value)
    $disk = Assert-EvacDiagnosticProbeAllowed $Source
    $arguments = @{Number=$disk.Number;ErrorAction='Stop'}; $arguments[$Flag] = $Value
    Set-Disk @arguments
    $after = Assert-EvacDiagnosticSource $Source
    if ($after.$Flag -ne $Value) { throw "Windows did not establish $Flag=$Value." }
    return $after.PSObject.Copy()
}

function Invoke-EvacDiagnosticFlagProbe {
    param([Parameter(Mandatory)]$Source, [Parameter(Mandatory)][bool]$Confirmed)
    if (-not $Confirmed) { throw 'Temporary disk-flag probes require an affirmative review.' }
    $original = (Assert-EvacDiagnosticProbeAllowed $Source).PSObject.Copy()
    $steps = New-Object 'System.Collections.Generic.List[object]'
    foreach ($flag in @('IsReadOnly','IsOffline')) {
        $before = (Assert-EvacDiagnosticProbeAllowed $Source).PSObject.Copy()
        $step = [ordered]@{Flag=$flag;Before=$before;After=$null;Error=$null;RestoreErrors=@();Status='SkippedAlreadySet'}
        if ($before.$flag -eq $true) { $steps.Add([pscustomobject]$step); continue }
        try {
            $step.After = Set-EvacDiagnosticFlag $Source $flag $true
            $step.Status = 'Succeeded'
        } catch { $step.Error=ConvertTo-EvacDiagnosticError $_; $step.Status='Failed' }
        finally {
            # Re-resolve the stable identity even if the failed setter partially changed state.
            try {
                foreach ($restoreFlag in @('IsOffline','IsReadOnly')) {
                    $current = Assert-EvacDiagnosticSource $Source
                    if ($current.$restoreFlag -ne $before.$restoreFlag) { [void](Set-EvacDiagnosticFlag $Source $restoreFlag ([bool]$before.$restoreFlag)) }
                }
                $current = Assert-EvacDiagnosticSource $Source
                if ($current.IsReadOnly -ne $before.IsReadOnly -or $current.IsOffline -ne $before.IsOffline) {
                    throw 'Disk flags differ from the pre-probe state.'
                }
            } catch { $step.RestoreErrors=@(ConvertTo-EvacDiagnosticError $_); $step.Status='RestorationFailed' }
        }
        $steps.Add([pscustomobject]$step)
        if ($step.RestoreErrors.Count -gt 0) { break }
    }
    $after=$null; $afterError=$null
    try { $after=Assert-EvacDiagnosticSource $Source } catch { $afterError=ConvertTo-EvacDiagnosticError $_ }
    [pscustomobject]@{Kind='IndependentDiskFlagTests';Original=$original;Steps=$steps.ToArray()
        After=$after;AfterError=$afterError}
}

function Get-EvacDiagnosticPartitions {
    param($Source)
    $disk = Assert-EvacDiagnosticSource $Source
    @(Get-Partition -DiskNumber $disk.Number -ErrorAction Stop | Sort-Object PartitionNumber |
        Select-Object DiskNumber,PartitionNumber,Guid,Offset,Size,Type,GptType,MbrType,
            DriveLetter,AccessPaths,IsBoot,IsSystem,IsOffline,IsReadOnly,IsHidden)
}

function New-EvacDiagnosticVolumeLock { New-Object Evac.Diagnostics.VolumeLockProbe }

function Invoke-EvacDiagnosticLockProbe {
    param([Parameter(Mandatory)]$Source, [Parameter(Mandatory)][bool]$Confirmed)
    if (-not $Confirmed) { throw 'Volume-lock probes require an affirmative review.' }
    $disk = Assert-EvacDiagnosticProbeAllowed $Source
    if ($disk.IsOffline -ne $false) { throw 'Volume-lock discovery requires an already-online source. No disk was brought online.' }
    $partitions = @(Get-EvacDiagnosticPartitions $Source)
    $paths = @($partitions.AccessPaths | Where-Object { $_ -match '^\\\\\?\\Volume\{[0-9a-fA-F-]{36}\}\\?$' } | Select-Object -Unique)
    if ($paths.Count -eq 0) { throw 'No source volume GUID paths were discovered.' }
    $handles = New-Object 'System.Collections.Generic.List[object]'
    $results = New-Object 'System.Collections.Generic.List[object]'
    try {
        foreach ($path in $paths) {
            [void](Assert-EvacDiagnosticProbeAllowed $Source)
            $freshPaths = @((Get-EvacDiagnosticPartitions $Source).AccessPaths)
            if ($path -notin $freshPaths) { throw 'Selected source volume binding changed before lock.' }
            $result = [ordered]@{Volume=$path;Locked=$false;Error=$null;ReleaseError=$null}
            $probe = $null
            try {
                $probe = New-EvacDiagnosticVolumeLock
                $handles.Add([pscustomobject]@{Probe=$probe;Result=$result})
                $probe.Acquire($path); $result.Locked=$true
            } catch { $result.Error=ConvertTo-EvacDiagnosticError $_ }
            $results.Add([pscustomobject]$result)
            if (-not $result.Locked) { break }
        }
        $allLocked = $results.Count -eq $paths.Count -and @($results | Where-Object { -not $_.Locked }).Count -eq 0
    } finally {
        for ($i=$handles.Count-1; $i -ge 0; $i--) {
            try { $handles[$i].Probe.Release() }
            catch {
                $errorData=ConvertTo-EvacDiagnosticError $_
                foreach ($result in $results) {
                    if ($result.Volume -eq $handles[$i].Result.Volume) { $result.ReleaseError=$errorData }
                }
            }
        }
    }
    [pscustomobject]@{Kind='SimultaneousVolumeLocks';AllVolumesLocked=$allLocked;Volumes=$results.ToArray()
        Note='Brief lock test only; it does not qualify a capture or disk-wide write exclusion.'}
}

function Get-EvacDiagnosticSnapshot {
    param($Source)
    $disk = Assert-EvacDiagnosticSource $Source
    $parts = @(Get-EvacDiagnosticPartitions $Source)
    $volumes = @(); $volumeErrors = @()
    foreach ($part in $parts) {
        try {
            $volumes += @(Get-Partition -DiskNumber $disk.Number -PartitionNumber $part.PartitionNumber -ErrorAction Stop |
                Get-Volume -ErrorAction Stop | Select-Object DriveLetter,FileSystemLabel,FileSystem,Path,
                    Size,SizeRemaining,HealthStatus,OperationalStatus)
        } catch { $volumeErrors += ConvertTo-EvacDiagnosticError $_ }
    }
    $pageFiles=@(); $pageFileError=$null
    try { $pageFiles=@(Get-CimInstance Win32_PageFileUsage -ErrorAction Stop | Select-Object Name,AllocatedBaseSize,CurrentUsage,TempPageFile) }
    catch { $pageFileError=ConvertTo-EvacDiagnosticError $_ }
    $operatingSystem=$null; $osError=$null
    try {
        $operatingSystem=Get-CimInstance Win32_OperatingSystem -ErrorAction Stop |
            Select-Object Version,BuildNumber,BootDevice,SystemDrive,WindowsDirectory
    } catch { $osError=ConvertTo-EvacDiagnosticError $_ }
    [pscustomobject]@{AtUtc=[DateTime]::UtcNow.ToString('o');Disk=$disk;Partitions=$parts
        Volumes=$volumes;VolumeErrors=$volumeErrors;PageFiles=$pageFiles;PageFileError=$pageFileError
        OperatingSystem=$operatingSystem;OperatingSystemError=$osError}
}

function Read-EvacDiagnosticCaptureRecords {
    param([string[]]$Roots)
    $records=@()
    foreach ($root in $Roots) {
        $captureRoot=Join-Path $root 'EvacVhdxCaptures'
        if (-not (Test-Path -LiteralPath $captureRoot -PathType Container)) { continue }
        if ((Get-Item -LiteralPath $captureRoot -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        foreach ($dir in @(Get-ChildItem -LiteralPath $captureRoot -Directory -Force -ErrorAction Stop |
            Where-Object Name -Like '.vhdx-*.partial' | Sort-Object LastWriteTime -Descending | Select-Object -First 10)) {
            # No recursion and no image-content reads. Redirected directories are excluded.
            if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            $entry=[ordered]@{Staging=$dir.FullName;Plan=$null;Failure=$null;ReadErrors=@()}
            foreach ($file in @('plan.json','failure.json')) {
                $path=Join-Path $dir.FullName $file
                if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
                try {
                    $info=Get-Item -LiteralPath $path -Force
                    if ($info.Length -gt 2MB -or ($info.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Record exceeds size limit or redirects.' }
                    $value=Get-Content -LiteralPath $path -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
                    if ($file -eq 'plan.json') { $entry.Plan=$value } else { $entry.Failure=$value }
                } catch { $entry.ReadErrors+=ConvertTo-EvacDiagnosticError $_ }
            }
            $records += [pscustomobject]$entry
        }
    }
    return $records
}

function Save-EvacDiagnosticReport {
    param($Report, $Destination, [string]$ReportPath, $Source)
    # A source disconnect must not prevent saving the failure. Revalidate only
    # the destination here, and exclude the source's saved stable identity.
    $part=Get-Partition -DriveLetter $Destination.DriveLetter -ErrorAction Stop
    $destDisk=Get-Disk -Number $part.DiskNumber -ErrorAction Stop
    foreach ($field in @('Offset','Size','PartitionNumber')) {
        if ([string]$part.$field -cne [string]$Destination.$field) { throw 'Report destination partition changed.' }
    }
    if ([string]$destDisk.UniqueId -ceq [string]$Source.UniqueId -or [string]$destDisk.UniqueId -cne [string]$Destination.DiskUniqueId -or
        [string]$destDisk.SerialNumber -cne [string]$Destination.DiskSerialNumber -or
        [string]$destDisk.Size -cne [string]$Destination.DiskSize -or $destDisk.IsReadOnly -ne $false) {
        throw 'Report destination changed or is the selected source.'
    }
    $root=([string]$Destination.DriveLetter)+':\'
    $full=[IO.Path]::GetFullPath($ReportPath)
    if (-not $full.StartsWith($root,[StringComparison]::OrdinalIgnoreCase) -or
        $full.Substring(2).Contains(':')) { throw 'Report path is outside the selected destination.' }
    $parent=[IO.Path]::GetDirectoryName($full)
    $probe=$parent
    while ($probe) {
        if (Test-Path -LiteralPath $probe) {
            if ((Get-Item -LiteralPath $probe -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Report path redirects.' }
        }
        $probe=[IO.Path]::GetDirectoryName($probe.TrimEnd('\'))
    }
    if (Test-Path -LiteralPath $full) {
        if ((Get-Item -LiteralPath $full -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Report file redirects.' }
    }
    [void][IO.Directory]::CreateDirectory($parent)
    [IO.File]::WriteAllText($full,($Report | ConvertTo-Json -Depth 40)+[Environment]::NewLine,(New-Object Text.UTF8Encoding($false)))
}

Export-ModuleMember -Function Get-EvacDiagnosticDisks,Get-EvacDiagnosticSnapshot,
    Read-EvacDiagnosticCaptureRecords,Invoke-EvacDiagnosticFlagProbe,
    Invoke-EvacDiagnosticLockProbe,Save-EvacDiagnosticReport
