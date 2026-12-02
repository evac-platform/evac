# Dot-sourced by tools/Invoke-UnitTests.ps1 (and CI) so Pester can bind mocks on hosts
# without the Windows storage/DISM modules.
# These signatures exist only so Pester can bind mocks on Linux.
# The tests still replace and verify every Windows-native call; these
# shims must never execute real storage or imaging behavior.
if (-not (Get-Command Get-WindowsPackage -ErrorAction SilentlyContinue)) {
    function global:Get-WindowsPackage {
        param([switch]$Online, $PackagePath, $Path)
        throw 'CI shim must be mocked.'
    }
}
if (-not (Get-Command Add-WindowsPackage -ErrorAction SilentlyContinue)) {
    function global:Add-WindowsPackage {
        param($Path, $PackagePath, [switch]$NoRestart, $ErrorAction)
        throw 'CI shim must be mocked.'
    }
}
if (-not (Get-Command Get-WindowsImage -ErrorAction SilentlyContinue)) {
    function global:Get-WindowsImage {
        param($ImagePath, $Index)
        throw 'CI shim must be mocked.'
    }
}
if (-not (Get-Command New-WindowsImage -ErrorAction SilentlyContinue)) {
    function global:New-WindowsImage {
        param(
            $CapturePath, $ImagePath, $Name, $Description,
            $CompressionType, $ScratchDirectory, $LogPath, [switch]$CheckIntegrity,
            [switch]$Verify, $ErrorAction
        )
        throw 'CI shim must be mocked.'
    }
}
if (-not (Get-Command Clear-Disk -ErrorAction SilentlyContinue)) {
    function global:Clear-Disk {
        param(
            $InputObject, $Number, [switch]$RemoveData, [switch]$RemoveOEM,
            [switch]$Confirm
        )
        throw 'CI shim must be mocked.'
    }
}
if (-not (Get-Command Initialize-Disk -ErrorAction SilentlyContinue)) {
    function global:Initialize-Disk {
        param($Number, $PartitionStyle)
        throw 'CI shim must be mocked.'
    }
}
if (-not (Get-Command Remove-Partition -ErrorAction SilentlyContinue)) {
    function global:Remove-Partition {
        param($InputObject, [switch]$Confirm)
        throw 'CI shim must be mocked.'
    }
}
if (-not (Get-Command New-Partition -ErrorAction SilentlyContinue)) {
    function global:New-Partition {
        param($DiskNumber, $Size, $GptType)
        throw 'CI shim must be mocked.'
    }
}
if (-not (Get-Command Format-Volume -ErrorAction SilentlyContinue)) {
    function global:Format-Volume {
        param(
            $Partition, $FileSystem, [switch]$Force,
            [switch]$Confirm
        )
        throw 'CI shim must be mocked.'
    }
}
