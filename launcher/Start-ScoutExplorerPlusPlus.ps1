#Requires -Version 5.1
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
if (-not (Test-Path -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT')) {
    throw 'Scout Explorer++ is only launched from the WinPE desktop.'
}
$folder = Join-Path (Split-Path -Parent $PSScriptRoot) 'tools/explorerplusplus'
$exe = Join-Path $folder 'Explorer++.exe'
if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) {
    throw 'Explorer++ was not bundled in this Scout image.'
}
# A visible GUI is intentional. The old hidden child launch in WinPE
# sometimes kept the process alive without a usable window.
Start-Process -FilePath $exe -WorkingDirectory $folder -WindowStyle Normal -ErrorAction Stop
