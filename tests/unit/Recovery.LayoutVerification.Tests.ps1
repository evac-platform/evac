#Requires -Version 5.1

Describe 'Recovery.LayoutVerification' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Core/Operations/Recovery.Core.psd1') -Force
        Import-Module (Join-Path $root 'src/Layout/Recovery.LayoutVerification.psd1') -Force
    }

    BeforeEach {
        $script:expected = @(
            [pscustomobject]@{ Order = 1; Role = 'EFI'; SizeBytes = [UInt64]100; GptType = '{efi}'; Filesystem = 'FAT32' }
            [pscustomobject]@{ Order = 2; Role = 'MSR'; SizeBytes = [UInt64]16; GptType = '{msr}'; Filesystem = $null }
            [pscustomobject]@{ Order = 3; Role = 'Windows'; SizeBytes = [UInt64]700; GptType = '{basic}'; Filesystem = 'NTFS' }
            [pscustomobject]@{ Order = 4; Role = 'WinRE'; SizeBytes = [UInt64]100; GptType = '{winre}'; Filesystem = 'NTFS' }
        )
        $script:verificationPlan = New-RecoveryOperationPlan `
            -OperationType VerifyGptDiskLayout `
            -IsMutating $false `
            -ProviderId microsoft.storage `
            -Parameters @{
                TargetDiskStableId = 'disk-id'
                ExpectedDiskSizeBytes = [UInt64]1000
                ExpectedPartitions = $expected
                SuccessAssertion = 'DiskLayoutVerification: Passed'
            }
        Mock -ModuleName Recovery.LayoutVerification Get-RecoveryStorageInventory {
            [pscustomobject]@{
                Disks = @([pscustomobject]@{
                    StableId = 'disk-id'; DiskNumber = 6
                    SizeBytes = [UInt64]1000; PartitionStyle = 'GPT'
                })
                Partitions = @(
                    [pscustomobject]@{ DiskNumber = 6; OffsetBytes = [UInt64]1; SizeBytes = [UInt64]100; GptType = '{efi}'; FileSystem = 'FAT32'; IsHidden = $false; NoDefaultDriveLetter = $false }
                    [pscustomobject]@{ DiskNumber = 6; OffsetBytes = [UInt64]101; SizeBytes = [UInt64]16; GptType = '{msr}'; FileSystem = $null; IsHidden = $false; NoDefaultDriveLetter = $false }
                    [pscustomobject]@{ DiskNumber = 6; OffsetBytes = [UInt64]117; SizeBytes = [UInt64]700; GptType = '{basic}'; FileSystem = 'NTFS'; IsHidden = $false; NoDefaultDriveLetter = $false }
                    [pscustomobject]@{ DiskNumber = 6; OffsetBytes = [UInt64]817; SizeBytes = [UInt64]100; GptType = '{winre}'; FileSystem = 'NTFS'; IsHidden = $true; NoDefaultDriveLetter = $true }
                )
            }
        }
    }

    It 'passes an exact normalized GPT layout without deployment claims' {
        $result = Test-RecoveryGptDiskLayout -Plan $verificationPlan
        $result.Status | Should -Be 'Succeeded'
        $result.Data.Passed | Should -BeTrue
        $result.Data.Assertion | Should -Be 'DiskLayoutVerification: Passed'
        $result.Errors.Count | Should -Be 0
        $result.Data.ImageDeployed | Should -BeFalse
        $result.Data.BootTested | Should -BeFalse
        @($result.Data.Checks).Count | Should -Be 6
    }

    It 'fails closed on size, type, filesystem, and WinRE attribute drift' {
        Mock -ModuleName Recovery.LayoutVerification Get-RecoveryStorageInventory {
            [pscustomobject]@{
                Disks = @([pscustomobject]@{ StableId = 'disk-id'; DiskNumber = 6; SizeBytes = [UInt64]1000; PartitionStyle = 'GPT' })
                Partitions = @(
                    [pscustomobject]@{ DiskNumber = 6; OffsetBytes = 1; SizeBytes = 99; GptType = '{wrong}'; FileSystem = 'NTFS'; IsHidden = $false; NoDefaultDriveLetter = $false }
                    [pscustomobject]@{ DiskNumber = 6; OffsetBytes = 101; SizeBytes = 16; GptType = '{msr}'; FileSystem = $null; IsHidden = $false; NoDefaultDriveLetter = $false }
                    [pscustomobject]@{ DiskNumber = 6; OffsetBytes = 117; SizeBytes = 700; GptType = '{basic}'; FileSystem = 'NTFS'; IsHidden = $false; NoDefaultDriveLetter = $false }
                    [pscustomobject]@{ DiskNumber = 6; OffsetBytes = 817; SizeBytes = 100; GptType = '{winre}'; FileSystem = 'NTFS'; IsHidden = $false; NoDefaultDriveLetter = $false }
                )
            }
        }
        $result = Test-RecoveryGptDiskLayout -Plan $verificationPlan
        $result.Status | Should -Be 'Failed'
        $result.Errors[0].Code | Should -Be 'Layout.VerificationFailed'
        $failed = @($result.Data.Checks | Where-Object { -not $_.Passed }).Name
        $failed | Should -Contain 'PartitionOrderRolesAndSizes'
        $failed | Should -Contain 'PartitionTypeGuids'
        $failed | Should -Contain 'Filesystems'
        $failed | Should -Contain 'WinReAttributes'
    }
}
