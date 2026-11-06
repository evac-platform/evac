#Requires -Version 5.1
Describe 'NTFS allocation bitmap ranges' {
    BeforeAll {
        if (-not ('Recovery.Vhdx.NtfsBitmapReader' -as [type])) {
            Add-Type -Path @('VhdxNative.cs', 'VhdxNtfsAllocation.cs', 'VhdxSparseWriter.cs').ForEach({ Join-Path $PSScriptRoot "../../src/Capture/$_" })
        }

        function New-BitmapPage([long]$Start, [long]$Remaining, [byte[]]$Bits) {
            [byte[]]$page = [BitConverter]::GetBytes($Start) + [BitConverter]::GetBytes($Remaining) + $Bits
            return ,$page
        }
    }

    It 'preserves allocated runs across pages and ignores padding beyond the volume' {
        $reader = [Recovery.Vhdx.NtfsBitmapReader]::new(1MB, 12, 4096)
        $first = New-BitmapPage 0 12 @(0xC3)
        $last = New-BitmapPage 8 4 @(0xF9)
        $reader.AddPage($first, $first.Length, $true)
        $reader.NextCluster | Should -Be 8
        $reader.AddPage($last, $last.Length, $false)
        $ranges = $reader.GetRanges()

        $ranges.Count | Should -Be 3
        $ranges[0].Offset | Should -Be 1MB
        $ranges[0].Length | Should -Be 8KB
        $ranges[1].Offset | Should -Be (1MB + 24KB)
        $ranges[1].Length | Should -Be 12KB
        $ranges[2].Offset | Should -Be (1MB + 44KB)
        $ranges[2].Length | Should -Be 4KB
    }

    It 'accepts a rounded-down start without counting the overlap twice' {
        $reader = [Recovery.Vhdx.NtfsBitmapReader]::new(0, 16, 512)
        $first = New-BitmapPage 0 16 @(0x80)
        $last = New-BitmapPage 0 16 @(0x80, 0x01)
        $reader.AddPage($first, $first.Length, $true)
        $reader.AddPage($last, $last.Length, $false)
        $ranges = $reader.GetRanges()

        $ranges.Count | Should -Be 1
        $ranges[0].Offset | Should -Be (7 * 512)
        $ranges[0].Length | Should -Be 1KB
    }

    It 'rejects gaps, changed geometry, premature success and incomplete maps' {
        $reader = [Recovery.Vhdx.NtfsBitmapReader]::new(0, 16, 512)
        $gap = New-BitmapPage 8 8 @(0xFF)
        $changed = New-BitmapPage 0 24 @(0xFF)
        $short = New-BitmapPage 0 16 @(0xFF)

        { $reader.AddPage($gap, $gap.Length, $false) } | Should -Throw '*geometry*'
        { $reader.AddPage($changed, $changed.Length, $true) } | Should -Throw '*geometry*'
        { $reader.AddPage($short, $short.Length, $false) } | Should -Throw '*incomplete*'
        { $reader.GetRanges() } | Should -Throw '*incomplete*'
    }

    It 'counts each VHDX payload block once even with separated ranges in that block' {
        $reader = [Recovery.Vhdx.NtfsBitmapReader]::new(0, 16, 512KB)
        $page = New-BitmapPage 0 16 @(0x85, 0x80)
        $reader.AddPage($page, $page.Length, $false)

        [Recovery.Vhdx.SparseWriter]::PayloadBytes(8MB, 512, $reader.GetRanges()) | Should -Be 6MB
        { [Recovery.Vhdx.SparseWriter]::PayloadBytes(6MB, 512, $reader.GetRanges()) } | Should -Throw '*exceed the disk*'
    }

    It 'omits only free interior clusters and preserves disk and volume boundaries' {
        $reader = [Recovery.Vhdx.NtfsBitmapReader]::new(2MB, 16, 512KB)
        $page = New-BitmapPage 0 16 @(0x10, 0x80)
        $reader.AddPage($page, $page.Length, $false)
        $map = $reader.GetMap()
        $ranges = [Recovery.Vhdx.SparseWriter]::PreserveDisk(12MB, 512, @($map))

        $ranges.Count | Should -Be 3
        $ranges[0].Offset | Should -Be 0
        $ranges[0].Length | Should -Be 3MB
        $ranges[1].Offset | Should -Be 4MB
        $ranges[1].Length | Should -Be 512KB
        $ranges[2].Offset | Should -Be 9MB
        $ranges[2].Length | Should -Be 3MB
        { [Recovery.Vhdx.SparseWriter]::PreserveDisk(12MB, 512, @($map,$map)) } | Should -Throw '*overlap*'
    }
}
