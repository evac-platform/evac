#Requires -Version 5.1

Describe 'Recovery.BootRepairVerification' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Core/Operations/Recovery.Core.psd1') -Force
        Import-Module (Join-Path $root 'src/BootRepair/Recovery.BootRepairVerification.psd1') -Force
    }

    BeforeEach {
        $windows = Join-Path $TestDrive ([Guid]::NewGuid().ToString() + '/windows')
        $system = Join-Path $TestDrive ([Guid]::NewGuid().ToString() + '/system')
        foreach ($file in @(
                (Join-Path $windows 'Windows/System32/winload.efi')
                (Join-Path $system 'EFI/Microsoft/Boot/bootmgfw.efi')
                (Join-Path $system 'EFI/Microsoft/Boot/BCD')
            )) {
            [void][IO.Directory]::CreateDirectory((Split-Path -Parent $file))
            [IO.File]::WriteAllText($file, 'test')
        }
        $script:verificationPlan = New-RecoveryOperationPlan `
            -OperationType VerifyUefiBootRepair `
            -IsMutating $false `
            -ProviderId microsoft.bcdboot `
            -Parameters @{
                TargetDiskStableId = 'disk-id'
                WindowsPartitionStableId = 'windows-id'
                SystemPartitionStableId = 'system-id'
                WindowsRoot = $windows
                SystemRoot = $system
                SuccessAssertion = 'OfflineBootRepairVerification: Passed'
            }
        Mock -ModuleName Recovery.BootRepairVerification Get-RecoveryStorageInventory {
            [pscustomobject]@{
                Disks = @([pscustomobject]@{ StableId = 'disk-id'; DiskNumber = 5 })
                Partitions = @(
                    [pscustomobject]@{ StableId = 'windows-id'; DiskNumber = 5; AccessPaths = @($script:verificationPlan.Parameters.WindowsRoot) }
                    [pscustomobject]@{ StableId = 'system-id'; DiskNumber = 5; AccessPaths = @($script:verificationPlan.Parameters.SystemRoot) }
                )
            }
        }
        Mock -ModuleName Recovery.BootRepairVerification Invoke-RecoveryBcdStoreInspection {
            'path \Windows\System32\winload.efi'
        }
    }

    It 'passes read-only files, identities, and Windows loader entry checks' {
        $result = Test-RecoveryUefiBootRepair -Plan $verificationPlan
        $result.Status | Should -Be 'Succeeded'
        $result.Data.Passed | Should -BeTrue
        $result.Data.Assertion | Should -Be 'OfflineBootRepairVerification: Passed'
        $result.Data.BootTested | Should -BeFalse
        @($result.Data.Checks).Count | Should -Be 5
    }

    It 'fails closed when BCD has no Windows loader entry' {
        Mock -ModuleName Recovery.BootRepairVerification Invoke-RecoveryBcdStoreInspection {
            'no matching loader'
        }
        $result = Test-RecoveryUefiBootRepair -Plan $verificationPlan
        $result.Status | Should -Be 'Failed'
        $result.Errors[0].Code | Should -Be 'BootRepair.VerificationFailed'
        @($result.Data.Checks | Where-Object { -not $_.Passed }).Name |
            Should -Contain 'BcdWindowsLoaderEntry'
    }

}

Describe 'Recovery BCDEdit inspection adapter' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/BootRepair/Recovery.BootRepairVerification.psd1') -Force
    }

    It 'uses only read-only enumeration for an explicit BCD store' {
        $bcdPath = Join-Path $TestDrive 'inspect/BCD'
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $bcdPath))
        [IO.File]::WriteAllText($bcdPath, 'test')
        InModuleScope Recovery.BootRepairVerification -Parameters @{
            TestBcd = $bcdPath
        } {
            function bcdedit.exe {
                param([Parameter(ValueFromRemainingArguments = $true)][object[]]$Arguments)
            }
            Mock bcdedit.exe {
                $global:LASTEXITCODE = 0
                'path \Windows\System32\winload.efi'
            }
            $output = Invoke-RecoveryBcdStoreInspection -BcdPath $TestBcd
            $output | Should -Match 'winload\.efi'
            Should -Invoke bcdedit.exe -Times 1 -ParameterFilter {
                $Arguments.Count -eq 5 -and $Arguments[0] -eq '/store' -and
                $Arguments[1] -eq $TestBcd -and $Arguments[2] -eq '/enum' -and
                $Arguments[3] -eq 'all' -and $Arguments[4] -eq '/v'
            }
        }
    }
}
