#Requires -Version 5.1
<#
.SYNOPSIS
Fixed host-side qualification of the read-only native VHDX restore reader.

.DESCRIPTION
Run only by the host qualification broker (as SYSTEM) from the broker's own
protected Payload folder. It takes no caller-supplied script, image, path or
disk. It creates a disposable VHDX fixture under the broker Work folder,
attaches it read-only through the restore reader, checks what was read and
that the source file was neither modified nor left locked, then deletes the
fixture. It never opens a physical disk and never writes a destination disk.

Writes one JSON object to standard output.
#>
[CmdletBinding()]
param (
    [Parameter(Mandatory)][string]$PayloadRoot,
    [Parameter(Mandatory)][string]$WorkRoot
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$checks = New-Object System.Collections.Generic.List[object]
function Add-Check([string]$Name, [bool]$Passed, [string]$Detail = '') {
    $checks.Add([pscustomobject][ordered]@{ Name = $Name; Passed = $Passed; Detail = $Detail })
}

$fixture = $null
$opened = $null
try {
    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw 'Read-only virtual disk attachment requires administrator privileges.' }

    $payload = [IO.Path]::GetFullPath($PayloadRoot).TrimEnd('\')
    $work = [IO.Path]::GetFullPath($WorkRoot).TrimEnd('\')
    $fixture = Join-Path $work ('fixture-' + [guid]::NewGuid().ToString('N'))
    if (-not $fixture.StartsWith($work + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Fixture path escaped the broker work folder.' }
    [void][IO.Directory]::CreateDirectory($fixture)
    'EVAC_DISPOSABLE_VHDX_READ_FIXTURE' | Set-Content -LiteralPath (Join-Path $fixture '.evac-vhdx-fixture')

    # Same compile order as tests/unit/Prime.VhdxRestoreNative.Tests.ps1.
    if (-not ('Prime.VhdxRestore.Image' -as [type])) { Add-Type -Path (Join-Path $payload 'VhdxRestoreNative.cs') }
    if (-not ('Prime.Vhdx.SparseWriter' -as [type])) {
        Add-Type -Path @('VhdxNative.cs', 'VhdxNtfsAllocation.cs', 'VhdxSparseWriter.cs').ForEach({ Join-Path $payload $_ })
    }

    $path = Join-Path $fixture 'fixture.vhdx'
    $bytes = New-Object byte[] (3MB)
    $bytes[510] = 0x55; $bytes[511] = 0xaa; $bytes[450] = 7; $bytes[2MB] = 91
    $source = [IO.MemoryStream]::new($bytes, $false)
    $range = [Activator]::CreateInstance([Prime.Vhdx.AllocatedRange], [Reflection.BindingFlags]'Instance,NonPublic', $null, [object[]]@([long]0, [long]3MB), [Globalization.CultureInfo]::InvariantCulture)
    try { [Prime.Vhdx.SparseWriter]::Create($path, $source, 3MB, 512, 4096, [Prime.Vhdx.AllocatedRange[]]@($range)) }
    finally { $source.Dispose() }
    $before = (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash

    $opened = [Prime.VhdxRestore.Image]::new($path)
    Add-Check 'SizeBytes' ($opened.SizeBytes -eq 3MB) ([string]$opened.SizeBytes)
    Add-Check 'LogicalSectorSize' ($opened.LogicalSectorSize -eq 512) ([string]$opened.LogicalSectorSize)
    Add-Check 'PartitionStyle' ([string]$opened.PartitionStyle -eq 'MBR') ([string]$opened.PartitionStyle)
    Add-Check 'StreamNotWritable' (-not $opened.Data.CanWrite)
    $opened.Data.Position = 2MB
    $sector = New-Object byte[] 512
    $read = $opened.Data.Read($sector, 0, $sector.Length)
    Add-Check 'FullSectorRead' ($read -eq 512 -and $sector[0] -eq 91) "read=$read first=$($sector[0])"
    $writeBlocked = $false
    try { [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::Write, [IO.FileShare]::ReadWrite).Dispose() } catch { $writeBlocked = $true }
    Add-Check 'SourceWriteRefusedWhileOpen' $writeBlocked
    $opened.Dispose(); $opened = $null

    Add-Check 'SourceHashUnchanged' ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -eq $before)
    $released = $true
    try { [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None).Dispose() } catch { $released = $false }
    Add-Check 'SourceReleasedAfterDispose' $released
}
catch { Add-Check 'Fixture' $false $_.Exception.Message }
finally {
    if ($opened) { try { $opened.Dispose() } catch { } }
    if ($fixture -and (Test-Path -LiteralPath $fixture)) { Remove-Item -LiteralPath $fixture -Recurse -Force -ErrorAction SilentlyContinue }
}

$summary = [ordered]@{
    Test = 'Test-VhdxReader'
    Passed = (@($checks | Where-Object { -not $_.Passed }).Count -eq 0 -and $checks.Count -gt 0)
    Checks = $checks.ToArray()
    TouchedPhysicalDisk = $false
}
$summary | ConvertTo-Json -Depth 6 -Compress
