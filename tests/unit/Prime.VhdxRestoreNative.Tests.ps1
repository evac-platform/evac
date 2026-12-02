#Requires -Version 5.1
Describe 'Read-only native VHDX restore source' -Skip:($env:OS -ne 'Windows_NT') {
    BeforeAll {
        $script:canAttach=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
        if(-not ('Prime.VhdxRestore.Image' -as [type])){Add-Type -Path (Join-Path $PSScriptRoot '../../src/Restore/VhdxRestoreNative.cs')}
        if(-not ('Prime.Vhdx.SparseWriter' -as [type])){Add-Type -Path @('VhdxNative.cs','VhdxNtfsAllocation.cs','VhdxSparseWriter.cs').ForEach({Join-Path $PSScriptRoot "../../src/Capture/$_"})}
    }
    It 'reads an isolated file-created VHDX without writing the source or opening a target disk' {
        if(-not $script:canAttach){Set-ItResult -Skipped -Because 'Read-only virtual disk attachment requires administrator privileges.';return}
        $fixture=Join-Path $TestDrive 'marked-read-only-source';[void](New-Item -ItemType Directory -Path $fixture)
        'EVAC_DISPOSABLE_VHDX_READ_FIXTURE' | Set-Content (Join-Path $fixture '.evac-vhdx-fixture')
        $path=Join-Path $fixture 'fixture.vhdx'
        $bytes=New-Object byte[] (3MB);$bytes[510]=0x55;$bytes[511]=0xaa;$bytes[450]=7;$bytes[2MB]=91
        $source=[IO.MemoryStream]::new($bytes,$false)
        $range=[Activator]::CreateInstance([Prime.Vhdx.AllocatedRange],[Reflection.BindingFlags]'Instance,NonPublic',$null,[object[]]@([long]0,[long]3MB),[Globalization.CultureInfo]::InvariantCulture)
        try{[Prime.Vhdx.SparseWriter]::Create($path,$source,3MB,512,4096,[Prime.Vhdx.AllocatedRange[]]@($range))}finally{$source.Dispose()}
        $before=(Get-FileHash $path).Hash;$opened=$null
        try{
            $opened=[Prime.VhdxRestore.Image]::new($path)
            $opened.SizeBytes | Should -Be 3MB
            $opened.LogicalSectorSize | Should -Be 512
            $opened.PartitionStyle | Should -Be MBR
            $opened.Data.CanWrite | Should -BeFalse
            $opened.Data.Position=2MB
            $sector=New-Object byte[] 512
            $opened.Data.Read($sector,0,$sector.Length) | Should -Be 512
            $sector[0] | Should -Be 91
            {[IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::Write,[IO.FileShare]::ReadWrite)} | Should -Throw
        }finally{if($opened){$opened.Dispose()}}
        (Get-FileHash $path).Hash | Should -Be $before
        $exclusive=[IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None);$exclusive.Dispose()
    }
}
