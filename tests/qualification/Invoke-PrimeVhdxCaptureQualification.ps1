#Requires -Version 5.1
<#
Runs ONLY inside the marked disposable Hyper-V qualification VM. Initializes
explicitly selected NEW RAW fixture disks, then uses the production capture API.
Never run against a physical server or a disk containing data to preserve.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string[]]$SourceDiskStableId,
    [Parameter(Mandatory)][string]$DestinationDiskStableId,
    [Parameter(Mandatory)][string]$DestinationPartitionStableId,
    [Parameter(Mandatory)][string]$DestinationRoot,
    [Parameter(Mandatory)][switch]$DisposableInfrastructure,
    [Parameter(Mandatory)][switch]$ConfirmFixtureInitialization,
    [Parameter(Mandatory)][switch]$ConfirmCapture,
    [ValidateSet('WholeDisk','UsedSpace','UsedSpaceOffline')][string]$Mode = 'UsedSpaceOffline',
    [string]$RuntimeRoot = (Join-Path $env:SystemDrive 'EVAC')
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
if (-not $DisposableInfrastructure -or -not $ConfirmFixtureInitialization -or -not $ConfirmCapture -or
        -not (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT') -or
        (Get-CimInstance Win32_ComputerSystem).Model -ne 'Virtual Machine') {
    throw 'Explicit disposable Hyper-V/WinPE infrastructure and both fixture/capture confirmations are required.'
}
Import-Module (Join-Path $RuntimeRoot 'src/Capture/Prime.VhdxCapture.psd1') -Force
Import-Module (Join-Path $RuntimeRoot 'src/Storage/Prime.Storage.psd1') -Force
Import-Module (Join-Path $RuntimeRoot 'src/Core/Confirmation/Prime.Confirmation.psd1') -Force
$identity=Get-Content (Join-Path $RuntimeRoot 'build-provenance.json') -Raw | ConvertFrom-Json
$inventory=Get-PrimeStorageInventory
$fixtures=@()
if ($SourceDiskStableId.Count -notin @(1,2) -or @($SourceDiskStableId | Select-Object -Unique).Count -ne $SourceDiskStableId.Count) { throw 'Select one or two distinct new fixture disks.' }
foreach ($id in $SourceDiskStableId) {
    $found=@($inventory.Disks | Where-Object StableId -eq $id)
    if ($found.Count -ne 1) { throw 'Fixture identity is missing or ambiguous.' }
    $disk=$found[0]
    if ($id -eq $DestinationDiskStableId -or $disk.IsBoot -ne $false -or $disk.IsSystem -ne $false -or
            $disk.PartitionStyle -ne 'RAW' -or $disk.BusType -notin @('SCSI','SAS') -or $disk.LogicalSectorSize -ne 512 -or
            $disk.SizeBytes -notin @(256MB,512MB) -or @($inventory.Partitions | Where-Object DiskNumber -eq $disk.DiskNumber).Count -gt 0) {
        throw 'Only explicitly selected new RAW 256/512 MiB SAS/SCSI fixture disks in this disposable VM are eligible.'
    }
    $fixtures += $disk
}
Write-Host 'REVIEW: INITIALIZE DISPOSABLE FIXTURES ONLY'
foreach ($disk in $fixtures) { Write-Host ('ID {0}; disk {1}; {2} bytes. Initialize GPT (512 MiB) or MBR (256 MiB), create/format partitions, write canaries and seed one unallocated sector.' -f $disk.StableId,$disk.DiskNumber,$disk.SizeBytes) }
Write-Host 'Fixture initialization is affirmatively authorized by ConfirmFixtureInitialization. No existing data disk is eligible.'
Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class PrimeFixtureSeed {
    [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
    private static extern SafeFileHandle CreateFile(string name, uint access, uint share, IntPtr security, uint mode, uint flags, IntPtr template);
    public static void Write(string path, long offset) {
        using (SafeFileHandle h=CreateFile(path,0x40000000,3,IntPtr.Zero,3,0x80,IntPtr.Zero)) {
            if(h.IsInvalid) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            using(FileStream s=new FileStream(h,FileAccess.Write)) {
                byte[] bytes=new byte[512]; for(int i=0;i<bytes.Length;i++) bytes[i]=(byte)(i%251+1);
                s.Seek(offset,SeekOrigin.Begin);s.Write(bytes,0,bytes.Length);s.Flush(true);
            }
        }
    }
}
'@
function Get-SelectedFixture($Id) {
    $matches=@((Get-PrimeStorageInventory).Disks | Where-Object StableId -eq $Id)
    if ($matches.Count -ne 1 -or $matches[0].IsBoot -ne $false -or $matches[0].IsSystem -ne $false -or $matches[0].SizeBytes -notin @(256MB,512MB)) { throw 'Fixture identity changed.' }
    return $matches[0]
}
foreach ($fixture in $fixtures) {
    $disk=Get-SelectedFixture $fixture.StableId
    Set-Disk -Number $disk.DiskNumber -IsReadOnly $false
    $disk=Get-SelectedFixture $fixture.StableId
    Set-Disk -Number $disk.DiskNumber -IsOffline $false
    $disk=Get-SelectedFixture $fixture.StableId
    $gpt=$disk.SizeBytes -eq 512MB
    Initialize-Disk -Number $disk.DiskNumber -PartitionStyle $(if($gpt){'GPT'}else{'MBR'}) | Out-Null
    if ($gpt) {
        $disk=Get-SelectedFixture $fixture.StableId
        $efi=New-Partition -DiskNumber $disk.DiskNumber -Size 64MB -GptType '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}' -AssignDriveLetter
        $efi | Format-Volume -FileSystem FAT32 -NewFileSystemLabel 'P2V-EFI-FIXTURE' -Confirm:$false | Out-Null
        [IO.File]::WriteAllText(($efi.DriveLetter+':\efi-canary.txt'),'Disposable EFI canary')
        $disk=Get-SelectedFixture $fixture.StableId
        New-Partition -DiskNumber $disk.DiskNumber -Size 16MB -GptType '{e3c9e316-0b5c-4db8-817d-f92df00215ae}' | Out-Null
    }
    $disk=Get-SelectedFixture $fixture.StableId
    $data=New-Partition -DiskNumber $disk.DiskNumber -Size 128MB -AssignDriveLetter
    $data | Format-Volume -FileSystem NTFS -NewFileSystemLabel 'P2V-DATA-FIXTURE' -Confirm:$false | Out-Null
    if (-not $gpt) { $data | Set-Partition -IsActive $true }
    [IO.File]::WriteAllText(($data.DriveLetter+':\recovery-vhdx-qualification.fixture.json'),('{"Disposable":true,"SourceStableId":"'+$fixture.StableId+'"}'))
    if ($gpt) {
        $disk=Get-SelectedFixture $fixture.StableId
        $recovery=New-Partition -DiskNumber $disk.DiskNumber -Size 64MB -GptType '{de94bba4-06d1-4d40-a16a-bfd50179d6ac}' -AssignDriveLetter
        $recovery | Format-Volume -FileSystem NTFS -NewFileSystemLabel 'P2V-WINRE-FIXTURE' -Confirm:$false | Out-Null
        [IO.File]::WriteAllText(($recovery.DriveLetter+':\recovery-canary.txt'),'Disposable recovery canary')
        $recovery | Remove-PartitionAccessPath -AccessPath ($recovery.DriveLetter+':\')
    }
    $disk=Get-SelectedFixture $fixture.StableId
    Set-Disk -Number $disk.DiskNumber -IsOffline $true
    try { [PrimeFixtureSeed]::Write(('\\.\PhysicalDrive'+$disk.DiskNumber), ([long]$disk.SizeBytes-16MB)) }
    finally { $disk=Get-SelectedFixture $fixture.StableId; Set-Disk -Number $disk.DiskNumber -IsOffline $false }
}
$plan=New-PrimeVhdxCapturePlan -SourceDiskStableId $SourceDiskStableId -DestinationDiskStableId $DestinationDiskStableId -DestinationPartitionStableId $DestinationPartitionStableId -DestinationRoot $DestinationRoot -Name 'Disposable GPT-MBR P2V qualification' -Mode $Mode
Write-Host ($plan | ConvertTo-Json -Depth 16)
Write-Host 'Confirmed capture includes temporary flags, native clone, full logical read-back, restoration, hashes and publication.'
$challenge=New-PrimeOperationConfirmationChallenge $plan
$report=[ordered]@{SchemaId='evac.vhdx-qualification';AtUtc=[DateTime]::UtcNow.ToString('o');RuntimeIdentity=$identity;Mode=$Mode;SourceIds=$SourceDiskStableId;GenuineWindowsBootTested=$false;ApplicationChecksTested=$false}
try {
    $result=Invoke-PrimeVhdxCapture -Plan $plan -Challenge $challenge -ConfirmedPlanId $plan.OperationId -ConfirmationText Y -CleanShutdownConfirmed -RuntimeIdentity $identity
    $report.Status='Passed';$report.Result=$result
} catch { $report.Status='Failed';$report.Error=$_.Exception.ToString();$report.StagingPath=$plan.Parameters.StagingPath;throw }
finally {
    $path=Join-Path $DestinationRoot ('discovery-qualification-vhdx-'+[DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')+'.json')
    [IO.File]::WriteAllText($path,($report | ConvertTo-Json -Depth 20),(New-Object Text.UTF8Encoding($false)))
    Write-Host ('Evidence: '+$path)
}
