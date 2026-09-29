#Requires -Version 5.1

Describe 'Recovery.BootRepairExecution' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Core/Operations/Recovery.Core.psd1') -Force
        Import-Module (Join-Path $root 'src/Core/Confirmation/Recovery.Confirmation.psd1') -Force
        Import-Module (Join-Path $root 'src/BootRepair/Recovery.BootRepairPlanning.psd1') -Force
        Import-Module (Join-Path $root 'src/BootRepair/Recovery.BootRepairExecution.psd1') -Force
    }

    BeforeEach {
        $caseRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString())
        $windows = Join-Path $caseRoot 'windows'
        $system = Join-Path $caseRoot 'system'
        foreach ($file in @(
                (Join-Path $windows 'Windows/System32/Config/SYSTEM')
                (Join-Path $windows 'Windows/System32/Config/SOFTWARE')
                (Join-Path $windows 'Windows/System32/winload.efi')
            )) {
            [void][IO.Directory]::CreateDirectory((Split-Path -Parent $file))
            [IO.File]::WriteAllText($file, 'test')
        }
        [void][IO.Directory]::CreateDirectory($system)
        $layout = [pscustomobject]@{
            DiskStableId = 'disk-id'; PartitionStyle = 'GPT'; BootMode = 'UEFI'
            Partitions = @(
                [pscustomobject]@{ Role = 'Windows'; PartitionStableId = 'windows-id' }
                [pscustomobject]@{ Role = 'System'; PartitionStableId = 'system-id' }
            )
        }
        $diagnosis = Get-RecoveryBootDiagnosis `
            -DiskStableId disk-id `
            -WindowsPartitionStableId windows-id `
            -WindowsRoot $windows `
            -SystemPartitionStableId system-id `
            -SystemRoot $system `
            -LayoutSnapshot $layout
        $script:repairPlan = New-RecoveryBootRepairPlan `
            -Diagnosis $diagnosis `
            -ProviderId microsoft.bcdboot
        $script:challenge = New-RecoveryOperationConfirmationChallenge $repairPlan
        $script:inventory = [pscustomobject]@{
                Disks = @([pscustomobject]@{
                    StableId = 'disk-id'; DiskNumber = 4; PartitionStyle = 'GPT'
                    AddressableForMutation = $true
                    IsBoot = $false; IsSystem = $false
                    IsReadOnly = $false; IsOffline = $false
                })
                Partitions = @(
                    [pscustomobject]@{
                        StableId = 'windows-id'; DiskNumber = 4
                        PartitionRole = 'BasicData'
                        AddressableForMutation = $true
                        IsBoot = $false; IsSystem = $false
                        IsReadOnly = $false; IsOffline = $false
                        AccessPaths = @($script:repairPlan.Parameters.Target.WindowsRoot)
                    }
                    [pscustomobject]@{
                        StableId = 'system-id'; DiskNumber = 4
                        PartitionRole = 'EfiSystem'
                        AddressableForMutation = $true
                        IsBoot = $false; IsSystem = $false
                        IsReadOnly = $false; IsOffline = $false
                        AccessPaths = @($script:repairPlan.Parameters.Target.SystemRoot)
                    }
                )
            }
        Mock -ModuleName Recovery.BootRepairExecution Get-RecoveryStorageInventory {
            $script:inventory
        }
        Mock -ModuleName Recovery.BootRepairExecution Invoke-RecoveryBcdBoot {
            [pscustomobject]@{ WindowsPath = $WindowsRoot; SystemRoot = $SystemRoot; ExitCode = 0 }
        }
    }

    It 'executes one exactly confirmed repair and returns separate verification' {
        $result = Invoke-RecoveryUefiBootRepair `
            -Plan $repairPlan `
            -Challenge $challenge `
            -ConfirmedPlanId $repairPlan.OperationId `
            -ConfirmationText $challenge.RequiredPhrase `
            -Confirm:$false
        $result.Status | Should -Be 'SucceededWithWarnings'
        $result.Data.Journal.State | Should -Be 'Completed'
        $result.Data.VerificationPlan.OperationType | Should -Be 'VerifyUefiBootRepair'
        Should -Invoke -ModuleName Recovery.BootRepairExecution `
            Invoke-RecoveryBcdBoot -Times 1 -ParameterFilter {
                $WindowsRoot -eq $repairPlan.Parameters.Target.WindowsRoot -and
                $SystemRoot -eq $repairPlan.Parameters.Target.SystemRoot
            }
    }

    It 'rejects mutation drift and changed diagnosis before BCDBoot' {
        $repairPlan.PlannedMutations[0].Target =
            $repairPlan.Parameters.Target.WindowsRoot
        { Invoke-RecoveryUefiBootRepair `
                -Plan $repairPlan `
                -Challenge $challenge `
                -ConfirmedPlanId $repairPlan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase `
                -Confirm:$false } | Should -Throw '*does not exactly match*'
        Should -Invoke -ModuleName Recovery.BootRepairExecution Invoke-RecoveryBcdBoot -Times 0
    }

    It 'rejects stale target identity before BCDBoot' {
        Mock -ModuleName Recovery.BootRepairExecution Get-RecoveryStorageInventory {
            [pscustomobject]@{ Disks = @(); Partitions = @() }
        }
        { Invoke-RecoveryUefiBootRepair `
                -Plan $repairPlan `
                -Challenge $challenge `
                -ConfirmedPlanId $repairPlan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase `
                -Confirm:$false } | Should -Throw '*stable identity changed*'
        Should -Invoke -ModuleName Recovery.BootRepairExecution Invoke-RecoveryBcdBoot -Times 0
    }

    It 'rejects roots not attached to the selected partitions' {
        $script:inventory.Partitions[0].AccessPaths = @('Z:\')
        $script:inventory.Partitions[1].AccessPaths = @('Y:\')
        { Invoke-RecoveryUefiBootRepair `
                -Plan $repairPlan `
                -Challenge $challenge `
                -ConfirmedPlanId $repairPlan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase `
                -Confirm:$false } | Should -Throw '*not attached*'
        Should -Invoke -ModuleName Recovery.BootRepairExecution Invoke-RecoveryBcdBoot -Times 0
    }

    It 'rejects unsafe or unknown target state before BCDBoot' {
        $script:inventory.Disks[0].AddressableForMutation = $false
        { Invoke-RecoveryUefiBootRepair `
                -Plan $repairPlan `
                -Challenge $challenge `
                -ConfirmedPlanId $repairPlan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase `
                -Confirm:$false } | Should -Throw '*not explicitly addressable*'
        $script:inventory.Disks[0].AddressableForMutation = $true

        foreach ($property in @('IsBoot','IsSystem','IsReadOnly','IsOffline')) {
            $script:inventory.Partitions[0].$property = $true
            { Invoke-RecoveryUefiBootRepair `
                    -Plan $repairPlan `
                    -Challenge $challenge `
                    -ConfirmedPlanId $repairPlan.OperationId `
                    -ConfirmationText $challenge.RequiredPhrase `
                    -Confirm:$false } | Should -Throw "*$property is true*"
            $script:inventory.Partitions[0].$property = $false
        }
        $script:inventory.Partitions[1].IsOffline = 'false'
        { Invoke-RecoveryUefiBootRepair `
                -Plan $repairPlan `
                -Challenge $challenge `
                -ConfirmedPlanId $repairPlan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase `
                -Confirm:$false } | Should -Throw '*safety state is unknown*'
        Should -Invoke -ModuleName Recovery.BootRepairExecution Invoke-RecoveryBcdBoot -Times 0
    }

    It 'rejects incorrect boot-repair partition roles before BCDBoot' {
        $script:inventory.Partitions[0].PartitionRole = 'EfiSystem'
        { Invoke-RecoveryUefiBootRepair `
                -Plan $repairPlan `
                -Challenge $challenge `
                -ConfirmedPlanId $repairPlan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase `
                -Confirm:$false } | Should -Throw '*not a supported data partition*'

        $script:inventory.Partitions[0].PartitionRole = 'BasicData'
        $script:inventory.Partitions[1].PartitionRole = 'BasicData'
        { Invoke-RecoveryUefiBootRepair `
                -Plan $repairPlan `
                -Challenge $challenge `
                -ConfirmedPlanId $repairPlan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase `
                -Confirm:$false } | Should -Throw '*not an EFI system partition*'
        Should -Invoke -ModuleName Recovery.BootRepairExecution Invoke-RecoveryBcdBoot -Times 0
    }

    It 'honors cancellation before the mutation' {
        $source = New-Object Threading.CancellationTokenSource
        $source.Cancel()
        $result = Invoke-RecoveryUefiBootRepair `
            -Plan $repairPlan `
            -Challenge $challenge `
            -ConfirmedPlanId $repairPlan.OperationId `
            -ConfirmationText $challenge.RequiredPhrase `
            -CancellationToken $source.Token `
            -Confirm:$false
        $result.Status | Should -Be 'Cancelled'
        $result.Data.Journal.State | Should -Be 'Cancelled'
        Should -Invoke -ModuleName Recovery.BootRepairExecution Invoke-RecoveryBcdBoot -Times 0
    }

}

Describe 'Recovery BCDBoot adapter' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/BootRepair/Recovery.BootRepairExecution.psd1') -Force
    }

    It 'passes only explicit roots and UEFI mode to BCDBoot' {
        $windowsRoot = Join-Path $TestDrive 'native-windows'
        $systemRoot = Join-Path $TestDrive 'native-system'
        [void][IO.Directory]::CreateDirectory((Join-Path $windowsRoot 'Windows'))
        [void][IO.Directory]::CreateDirectory($systemRoot)
        InModuleScope Recovery.BootRepairExecution -Parameters @{
            TestWindows = $windowsRoot
            TestSystem = $systemRoot
        } {
            function bcdboot.exe {
                param([Parameter(ValueFromRemainingArguments = $true)][object[]]$Arguments)
            }
            Mock bcdboot.exe { $global:LASTEXITCODE = 0; 'completed' }
            $result = Invoke-RecoveryBcdBoot `
                -WindowsRoot $TestWindows `
                -SystemRoot $TestSystem
            $result.WindowsPath | Should -Be (Join-Path $TestWindows 'Windows')
            $result.SystemRoot | Should -Be $TestSystem
            $result.Firmware | Should -Be 'UEFI'
            Should -Invoke bcdboot.exe -Times 1 -ParameterFilter {
                $Arguments.Count -eq 5 -and
                $Arguments[0] -eq (Join-Path $TestWindows 'Windows') -and
                $Arguments[1] -eq '/s' -and $Arguments[2] -eq $TestSystem -and
                $Arguments[3] -eq '/f' -and $Arguments[4] -eq 'UEFI'
            }
        }
    }
}
