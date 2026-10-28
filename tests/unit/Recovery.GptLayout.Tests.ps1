#Requires -Version 5.1
Describe 'Read-only native GPT layout inspection' {
    BeforeDiscovery {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Storage/Recovery.GptLayout.psd1') -Force
    }
    InModuleScope Recovery.GptLayout {
        BeforeAll {
            function Set-LayoutBytes([byte[]]$Buffer,[int]$Offset,[byte[]]$Value) {
                [Array]::Copy($Value,0,$Buffer,$Offset,$Value.Length)
            }
            function New-LayoutFixture([int]$Count=3) {
                $buffer=New-Object byte[] (48+144*$Count)
                Set-LayoutBytes $buffer 0 ([BitConverter]::GetBytes([UInt32]1))
                Set-LayoutBytes $buffer 4 ([BitConverter]::GetBytes([UInt32]$Count))
                Set-LayoutBytes $buffer 8 ([Guid]'11111111-1111-1111-1111-111111111111').ToByteArray()
                Set-LayoutBytes $buffer 24 ([BitConverter]::GetBytes([Int64]1MB))
                Set-LayoutBytes $buffer 32 ([BitConverter]::GetBytes([Int64]78GB))
                Set-LayoutBytes $buffer 40 ([BitConverter]::GetBytes([UInt32]128))
                $types=@('c12a7328-f81f-11d2-ba4b-00a0c93ec93b','e3c9e316-0b5c-4db8-817d-f92df00215ae','ebd0a0a2-b9e5-4433-87c0-68b6b72699c7')
                $offsets=@([Int64]1MB,[Int64]261MB,[Int64]277MB)
                $sizes=@([Int64]260MB,[Int64]16MB,[Int64]70GB)
                for($i=0;$i -lt $Count;$i++) {
                    $entry=48+144*$i
                    Set-LayoutBytes $buffer $entry ([BitConverter]::GetBytes([UInt32]1))
                    Set-LayoutBytes $buffer ($entry+8) ([BitConverter]::GetBytes($offsets[$i]))
                    Set-LayoutBytes $buffer ($entry+16) ([BitConverter]::GetBytes($sizes[$i]))
                    Set-LayoutBytes $buffer ($entry+24) ([BitConverter]::GetBytes([UInt32]($i+1)))
                    Set-LayoutBytes $buffer ($entry+32) ([Guid]$types[$i]).ToByteArray()
                    Set-LayoutBytes $buffer ($entry+48) ([Guid]('00000000-0000-0000-0000-{0:d12}' -f ($i+1))).ToByteArray()
                    Set-LayoutBytes $buffer ($entry+72) ([Text.Encoding]::Unicode.GetBytes(('Partition {0}' -f ($i+1))))
                }
                return ,$buffer
            }
            function New-LayoutInventory {
                [pscustomobject]@{
                    Disks=@([pscustomobject]@{
                        StableId='selected-disk'; DiskNumber=7; PartitionStyle='GPT'; SizeBytes=[UInt64]80GB
                        Guid='{11111111-1111-1111-1111-111111111111}'; LogicalSectorSize=512; PhysicalSectorSize=4096
                    })
                    Partitions=@(
                        [pscustomobject]@{StableId='{00000000-0000-0000-0000-000000000001}'; DiskNumber=7; PartitionNumber=1; IdentityIsNative=$true; OffsetBytes=[UInt64]1MB; SizeBytes=[UInt64]260MB; GptType='{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'}
                        [pscustomobject]@{StableId='{00000000-0000-0000-0000-000000000002}'; DiskNumber=7; PartitionNumber=2; IdentityIsNative=$true; OffsetBytes=[UInt64]261MB; SizeBytes=[UInt64]16MB; GptType='{e3c9e316-0b5c-4db8-817d-f92df00215ae}'}
                        [pscustomobject]@{StableId='{00000000-0000-0000-0000-000000000003}'; DiskNumber=7; PartitionNumber=3; IdentityIsNative=$true; OffsetBytes=[UInt64]277MB; SizeBytes=[UInt64]70GB; GptType='{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}'}
                    )
                }
            }
        }
        BeforeEach {
            $script:buffer=New-LayoutFixture
            $script:before=New-LayoutInventory
            $script:after=New-LayoutInventory
            $script:queries=0
            Mock Get-RecoveryStorageInventory {
                $script:queries++
                if($script:queries -eq 1) { $script:before } else { $script:after }
            }
            Mock Invoke-RecoveryGptLayoutQuery { return ,$script:buffer }
        }
        It 'binds exact native metadata to two discovery snapshots without exposing a write operation' {
            $result=Get-RecoveryGptDiskLayout -DiskStableId selected-disk
            $result.SchemaId | Should -Be 'winpe-recovery.gpt-disk-layout'
            $result.DiskStableId | Should -Be selected-disk
            $result.DiskGuid | Should -Be '11111111-1111-1111-1111-111111111111'
            $result.StartingUsableOffsetBytes | Should -Be ([UInt64]1MB)
            $result.UsableLengthBytes | Should -Be ([UInt64]78GB)
            $result.MaximumPartitionCount | Should -Be 128
            $result.Partitions.Count | Should -Be 3
            $result.Partitions[0].Name | Should -Be 'Partition 1'
            $result.Partitions[2].SizeBytes | Should -Be ([UInt64]70GB)
            $result.AuthorizesMutation | Should -BeFalse
            $result.ContentVerified | Should -BeFalse
            Should -Invoke Get-RecoveryStorageInventory -Times 2
            Should -Invoke Invoke-RecoveryGptLayoutQuery -Times 1 -ParameterFilter {$DiskNumber -eq 7}
        }
        It 'preserves all 64 attribute bits in a fixed-width string across JSON serialization' {
            $attributes=[UInt64]::Parse('8000000000000001',[Globalization.NumberStyles]::HexNumber)
            Set-LayoutBytes $script:buffer (48+64) ([BitConverter]::GetBytes($attributes))
            $result=Get-RecoveryGptDiskLayout -DiskStableId selected-disk
            $result.Partitions[0].GptAttributes | Should -Be '0x8000000000000001'
            ($result | ConvertTo-Json -Depth 12 | ConvertFrom-Json).Partitions[0].GptAttributes | Should -Be '0x8000000000000001'
        }
        It 'preserves a full 36-code-unit Unicode partition name without a terminator' {
            $name=([string][char]0x754c)*36
            Set-LayoutBytes $script:buffer (48+72) ([Text.Encoding]::Unicode.GetBytes($name))
            (Get-RecoveryGptDiskLayout -DiskStableId selected-disk).Partitions[0].Name | Should -Be $name
        }
        It 'handles one partition in Windows PowerShell 5.1 without scalar Count assumptions' {
            $script:buffer=New-LayoutFixture 1
            $script:before.Partitions=@($script:before.Partitions[0])
            $script:after.Partitions=@($script:after.Partitions[0])
            @((Get-RecoveryGptDiskLayout -DiskStableId selected-disk).Partitions).Count | Should -Be 1
        }
        It 'supports an empty GPT disk without inventing a partition' {
            $script:buffer=New-LayoutFixture 0
            $script:before.Partitions=@(); $script:after.Partitions=@()
            @((Get-RecoveryGptDiskLayout -DiskStableId selected-disk).Partitions).Count | Should -Be 0
        }
        It 'skips only a demonstrably unused GPT slot' {
            [Array]::Clear($script:buffer,48+144*2,144)
            Set-LayoutBytes $script:buffer (48+144*2) ([BitConverter]::GetBytes([UInt32]1))
            $script:before.Partitions=@($script:before.Partitions | Select-Object -First 2)
            $script:after.Partitions=@($script:after.Partitions | Select-Object -First 2)
            $result=Get-RecoveryGptDiskLayout -DiskStableId selected-disk
            $result.ReportedEntryCount | Should -Be 3
            $result.Partitions.Count | Should -Be 2
        }
        It 'rejects an unused type GUID with nonempty metadata instead of dropping content' {
            [Array]::Clear($script:buffer,48+32,16)
            { Get-RecoveryGptDiskLayout -DiskStableId selected-disk } | Should -Throw '*unused GPT slot*'
        }
        It 'rejects truncated or excessive native responses' -ForEach @(
            @{Length=0},@{Length=47},@{Length=48},@{Length=479},@{Length=1048577}
        ) {
            $short=New-Object byte[] $Length
            [Array]::Copy($script:buffer,$short,[Math]::Min($Length,$script:buffer.Length))
            $script:buffer=$short
            { Get-RecoveryGptDiskLayout -DiskStableId selected-disk } | Should -Throw
        }
        It 'rejects unsupported partition styles' -ForEach @(@{Style=0},@{Style=2}) {
            Set-LayoutBytes $script:buffer 0 ([BitConverter]::GetBytes([UInt32]$Style))
            { Get-RecoveryGptDiskLayout -DiskStableId selected-disk } | Should -Throw '*not GPT*'
        }
        It 'rejects excessive or inconsistent partition counts' -ForEach @(
            @{Count=4097;Maximum=4097},@{Count=3;Maximum=2},@{Count=3;Maximum=0}
        ) {
            Set-LayoutBytes $script:buffer 4 ([BitConverter]::GetBytes([UInt32]$Count))
            Set-LayoutBytes $script:buffer 40 ([BitConverter]::GetBytes([UInt32]$Maximum))
            { Get-RecoveryGptDiskLayout -DiskStableId selected-disk } | Should -Throw '*partition count*'
        }
        It 'rejects negative or impossible usable bounds' {
            Set-LayoutBytes $script:buffer 24 ([BitConverter]::GetBytes([Int64]-1))
            { Get-RecoveryGptDiskLayout -DiskStableId selected-disk } | Should -Throw '*usable bounds*'
        }
        It 'rejects overlapping or out-of-bounds partitions' -ForEach @(
            @{Offset=[Int64]260MB},@{Offset=[Int64]79GB}
        ) {
            Set-LayoutBytes $script:buffer (48+144*2+8) ([BitConverter]::GetBytes($Offset))
            { Get-RecoveryGptDiskLayout -DiskStableId selected-disk } | Should -Throw
        }
        It 'rejects missing or duplicate native partition identities' {
            Set-LayoutBytes $script:buffer (48+144+48) ([Guid]'00000000-0000-0000-0000-000000000001').ToByteArray()
            { Get-RecoveryGptDiskLayout -DiskStableId selected-disk } | Should -Throw '*ambiguous*'
        }
        It 'rejects malformed UTF-16 names instead of silently losing metadata' {
            Set-LayoutBytes $script:buffer (48+72) ([BitConverter]::GetBytes([UInt16]0xd800))
            Set-LayoutBytes $script:buffer (48+74) ([BitConverter]::GetBytes([UInt16]0))
            { Get-RecoveryGptDiskLayout -DiskStableId selected-disk } | Should -Throw
        }
        It 'rejects ambiguous or missing selected disk identities before querying native storage' {
            $script:before.Disks += $script:before.Disks[0].PSObject.Copy()
            { Get-RecoveryGptDiskLayout -DiskStableId selected-disk } | Should -Throw '*identity*ambiguous*'
            Should -Invoke Invoke-RecoveryGptLayoutQuery -Times 0
        }
        It 'does not substitute a disk number or drive letter for a stable identity' -ForEach @(@{Id='7'},@{Id='W:\'}) {
            { Get-RecoveryGptDiskLayout -DiskStableId $Id } | Should -Throw
            Should -Invoke Invoke-RecoveryGptLayoutQuery -Times 0
        }
        It 'allows an explicitly discovered numeric hardware identity' {
            $script:before.Disks[0].StableId='123456789';$script:after.Disks[0].StableId='123456789'
            (Get-RecoveryGptDiskLayout -DiskStableId '123456789').DiskStableId | Should -Be '123456789'
        }
        It 'rejects a swapped native disk even if its disk number was reused' {
            Set-LayoutBytes $script:buffer 8 ([Guid]'22222222-2222-2222-2222-222222222222').ToByteArray()
            { Get-RecoveryGptDiskLayout -DiskStableId selected-disk } | Should -Throw '*disk GUID*'
        }
        It 'rejects rediscovered disk-number and sector-geometry changes' -ForEach @(
            @{Property='DiskNumber';Value=8},@{Property='SizeBytes';Value=[UInt64]81GB},
            @{Property='LogicalSectorSize';Value=4096},@{Property='PhysicalSectorSize';Value=512}
        ) {
            $script:after.Disks[0].$Property=$Value
            { Get-RecoveryGptDiskLayout -DiskStableId selected-disk } | Should -Throw '*changed during*'
        }
        It 'rejects changed partition identities, offsets, sizes or GPT types after the query' -ForEach @(
            @{Property='StableId';Value='00000000-0000-0000-0000-000000000099'},
            @{Property='OffsetBytes';Value=[UInt64]2MB},@{Property='SizeBytes';Value=[UInt64]1MB},
            @{Property='GptType';Value='00000000-0000-0000-0000-000000000099'}
        ) {
            $script:after.Partitions[0].$Property=$Value
            { Get-RecoveryGptDiskLayout -DiskStableId selected-disk } | Should -Throw
        }
        It 'propagates query failures without falling back to inferred metadata' {
            Mock Invoke-RecoveryGptLayoutQuery { throw 'Access denied' }
            { Get-RecoveryGptDiskLayout -DiskStableId selected-disk } | Should -Throw '*Access denied*'
            Should -Invoke Get-RecoveryStorageInventory -Times 1
        }
        It 'rejects partition GUID aliases that are ambiguous across disks' {
            $alias=$script:before.Partitions[0].PSObject.Copy()
            $alias.StableId=$alias.StableId.Trim('{}'); $alias.DiskNumber=8
            $script:before.Partitions += $alias
            { Get-RecoveryGptDiskLayout -DiskStableId selected-disk } | Should -Throw '*ambiguous across*'
        }
        It 'changes its fingerprint when high attribute bits or partition names change' {
            $first=Get-RecoveryGptDiskLayout -DiskStableId selected-disk
            $first.LayoutFingerprint | Should -Match '^[0-9a-f]{64}$'
            Set-LayoutBytes $script:buffer (48+64) ([BitConverter]::GetBytes([UInt64]::MaxValue))
            $second=Get-RecoveryGptDiskLayout -DiskStableId selected-disk
            $second.LayoutFingerprint | Should -Not -Be $first.LayoutFingerprint
            Set-LayoutBytes $script:buffer (48+72) ([Text.Encoding]::Unicode.GetBytes('Changed'))
            (Get-RecoveryGptDiskLayout -DiskStableId selected-disk).LayoutFingerprint | Should -Not -Be $second.LayoutFingerprint
        }
        It 'validates serialized GPT evidence against the schema on PowerShell 7' {
            if($PSVersionTable.PSVersion.Major -lt 7) { return }
            $schema=Join-Path $PSScriptRoot '../../schemas/gpt-disk-layout.schema.json'
            ((Get-RecoveryGptDiskLayout -DiskStableId selected-disk) | ConvertTo-Json -Depth 12 | Test-Json -SchemaFile $schema) | Should -BeTrue
        }
        It 'compiles the original interop declarations without opening a device' {
            Initialize-RecoveryGptLayoutNative
            $type='RecoveryPlatform.GptLayoutReaderV1' -as [type]
            $type.GetMethod('ReadLayout').GetParameters().Count | Should -Be 1
            { [RecoveryPlatform.GptLayoutReaderV1]::ReadLayout(-1) } | Should -Throw
            Should -Invoke Invoke-RecoveryGptLayoutQuery -Times 0
        }
    }
}
