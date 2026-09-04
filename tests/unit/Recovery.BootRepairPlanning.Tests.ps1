#Requires -Version 5.1

Describe 'Recovery.BootRepairPlanning' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path `
            $root `
            'src/BootRepair/Recovery.BootRepairPlanning.psd1'
        Import-Module (Join-Path $root 'src/Core/Operations/Recovery.Core.psd1') -Force
    }

    BeforeEach {
        Remove-Module Recovery.BootRepairPlanning -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force

        $caseRoot = Join-Path $TestDrive ([Guid]::NewGuid().ToString())
        $windowsRoot = Join-Path $caseRoot 'windows-partition'
        $systemRoot = Join-Path $caseRoot 'system-partition'
        $configRoot = Join-Path $windowsRoot 'Windows/System32/Config'
        $loaderRoot = Join-Path $windowsRoot 'Windows/System32'
        [void][System.IO.Directory]::CreateDirectory($configRoot)
        [void][System.IO.Directory]::CreateDirectory($systemRoot)
        [System.IO.File]::WriteAllText(
            (Join-Path $configRoot 'SYSTEM'),
            'system hive'
        )
        [System.IO.File]::WriteAllText(
            (Join-Path $configRoot 'SOFTWARE'),
            'software hive'
        )
        [System.IO.File]::WriteAllText(
            (Join-Path $loaderRoot 'winload.efi'),
            'loader'
        )

        $layout = [pscustomobject]@{
            DiskStableId = 'target-disk-id'
            PartitionStyle = 'GPT'
            BootMode = 'UEFI'
            Partitions = @(
                [pscustomobject]@{
                    Role = 'System'
                    PartitionStableId = 'system-partition-id'
                }
                [pscustomobject]@{
                    Role = 'Windows'
                    PartitionStableId = 'windows-partition-id'
                }
            )
        }
        $diagnosisParameters = @{
            DiskStableId = 'target-disk-id'
            WindowsPartitionStableId = 'windows-partition-id'
            WindowsRoot = $windowsRoot
            SystemPartitionStableId = 'system-partition-id'
            SystemRoot = $systemRoot
            LayoutSnapshot = $layout
        }
    }

    AfterEach {
        Remove-Module Recovery.BootRepairPlanning -ErrorAction SilentlyContinue
    }

    It 'diagnoses missing UEFI boot artifacts as repairable without mutation' {
        $before = @(Get-ChildItem -LiteralPath $caseRoot -Recurse -File |
            Select-Object -ExpandProperty FullName)

        $diagnosis = Get-RecoveryBootDiagnosis @diagnosisParameters

        $diagnosis.SchemaId | Should -Be 'winpe-recovery.boot-diagnosis'
        $diagnosis.SchemaVersion | Should -Be '1.0'
        $diagnosis.State | Should -Be 'Repairable'
        $diagnosis.RecommendedAction | Should -Be 'RebuildUefiBootFiles'
        $diagnosis.Evidence.BcdStorePresent | Should -BeFalse
        $diagnosis.EvidenceFingerprint | Should -Match '^[a-f0-9]{64}$'
        $after = @(Get-ChildItem -LiteralPath $caseRoot -Recurse -File |
            Select-Object -ExpandProperty FullName)
        $after | Should -Be $before
    }

    It 'reports bounded artifact presence without claiming boot health' {
        $bootRoot = Join-Path $systemRoot 'EFI/Microsoft/Boot'
        [void][System.IO.Directory]::CreateDirectory($bootRoot)
        [System.IO.File]::WriteAllText((Join-Path $bootRoot 'BCD'), 'bcd')
        [System.IO.File]::WriteAllText(
            (Join-Path $bootRoot 'bootmgfw.efi'),
            'boot manager'
        )

        $diagnosis = Get-RecoveryBootDiagnosis @diagnosisParameters

        $diagnosis.State | Should -Be 'ArtifactsPresent'
        $diagnosis.RecommendedAction | Should -Be 'None'
    }

    It 'reports unsupported for an incomplete offline Windows installation' {
        [System.IO.File]::Delete(
            (Join-Path $windowsRoot 'Windows/System32/winload.efi')
        )

        $diagnosis = Get-RecoveryBootDiagnosis @diagnosisParameters

        $diagnosis.State | Should -Be 'Unsupported'
        $diagnosis.RecommendedAction | Should -Be 'None'
    }

    It 'rejects disk numbers and drive letters as stable identities' {
        foreach ($unsafe in @('0', 'C:')) {
            $parameters = $diagnosisParameters.Clone()
            $parameters.DiskStableId = $unsafe
            { Get-RecoveryBootDiagnosis @parameters } |
                Should -Throw '*must be a stable identity*'
        }
    }

    It 'requires the layout to bind the selected GPT UEFI partitions' {
        $parameters = $diagnosisParameters.Clone()
        $parameters.LayoutSnapshot = [pscustomobject]@{
            DiskStableId = 'another-disk-id'
            PartitionStyle = 'GPT'
            BootMode = 'UEFI'
            Partitions = @()
        }
        { Get-RecoveryBootDiagnosis @parameters } |
            Should -Throw '*explicitly selected disk identity*'

        $parameters.LayoutSnapshot.DiskStableId = 'target-disk-id'
        $parameters.LayoutSnapshot.BootMode = 'BIOS'
        { Get-RecoveryBootDiagnosis @parameters } |
            Should -Throw '*only an explicit GPT/UEFI layout*'
    }

    It 'creates a target-bound repair plan with one declared mutation' {
        $diagnosis = Get-RecoveryBootDiagnosis @diagnosisParameters
        $plan = New-RecoveryBootRepairPlan `
            -Diagnosis $diagnosis `
            -ProviderId microsoft.bcdboot

        $plan.OperationType | Should -Be 'RepairUefiBootFiles'
        $plan.IsMutating | Should -BeTrue
        $plan.ProviderId | Should -Be 'microsoft.bcdboot'
        $plan.Parameters.DiagnosisId | Should -Be $diagnosis.DiagnosisId
        $plan.Parameters.RequiredConfirmation |
            Should -Be 'REPAIR BOOT target-disk-id'
        $plan.Parameters.RepartitionDisk | Should -BeFalse
        $plan.Parameters.FormatPartitions | Should -BeFalse
        $plan.PlannedMutations.Count | Should -Be 1
        $plan.PlannedMutations[0].Action |
            Should -Be 'CreateOrReplaceUefiBootFiles'
        $plan.PlannedMutations[0].TargetPartitionStableId |
            Should -Be 'system-partition-id'
    }

    It 'refuses non-repairable or changed diagnosis evidence' {
        $diagnosis = Get-RecoveryBootDiagnosis @diagnosisParameters
        $diagnosis.Evidence.SystemRoot = Join-Path $caseRoot 'changed'
        {
            New-RecoveryBootRepairPlan `
                -Diagnosis $diagnosis `
                -ProviderId microsoft.bcdboot
        } | Should -Throw '*evidence changed*'

        $changedLayout = Get-RecoveryBootDiagnosis @diagnosisParameters
        $changedLayout.LayoutSnapshot = $changedLayout.LayoutSnapshot |
            ConvertTo-Json -Depth 8 |
            ConvertFrom-Json
        $changedLayout.LayoutSnapshot.BootMode = 'BIOS'
        {
            New-RecoveryBootRepairPlan `
                -Diagnosis $changedLayout `
                -ProviderId microsoft.bcdboot
        } | Should -Throw '*only an explicit GPT/UEFI layout*'

        $bootRoot = Join-Path $systemRoot 'EFI/Microsoft/Boot'
        [void][System.IO.Directory]::CreateDirectory($bootRoot)
        [System.IO.File]::WriteAllText((Join-Path $bootRoot 'BCD'), 'bcd')
        [System.IO.File]::WriteAllText(
            (Join-Path $bootRoot 'bootmgfw.efi'),
            'boot manager'
        )
        $artifactsPresent = Get-RecoveryBootDiagnosis @diagnosisParameters
        {
            New-RecoveryBootRepairPlan `
                -Diagnosis $artifactsPresent `
                -ProviderId microsoft.bcdboot
        } | Should -Throw '*only from a repairable diagnosis*'
    }

    It 'requires acknowledgement before replacing an existing BCD store' {
        $bootRoot = Join-Path $systemRoot 'EFI/Microsoft/Boot'
        [void][System.IO.Directory]::CreateDirectory($bootRoot)
        [System.IO.File]::WriteAllText((Join-Path $bootRoot 'BCD'), 'bcd')
        $diagnosis = Get-RecoveryBootDiagnosis @diagnosisParameters

        {
            New-RecoveryBootRepairPlan `
                -Diagnosis $diagnosis `
                -ProviderId microsoft.bcdboot
        } | Should -Throw '*requires explicit acknowledgement*'

        $plan = New-RecoveryBootRepairPlan `
            -Diagnosis $diagnosis `
            -ProviderId microsoft.bcdboot `
            -AcknowledgeBootConfigurationReplacement
        $plan.Parameters.ExistingBcdReplacementAcknowledged |
            Should -BeTrue
    }

    It 'creates a separate read-only boot-repair verification plan' {
        $diagnosis = Get-RecoveryBootDiagnosis @diagnosisParameters
        $repairPlan = New-RecoveryBootRepairPlan `
            -Diagnosis $diagnosis `
            -ProviderId microsoft.bcdboot
        $verification = New-RecoveryBootRepairVerificationPlan `
            -BootRepairPlan $repairPlan

        $verification.OperationType | Should -Be 'VerifyUefiBootRepair'
        $verification.IsMutating | Should -BeFalse
        $verification.PlannedMutations.Count | Should -Be 0
        $verification.Parameters.Checks | Should -Contain `
            'BcdWindowsLoaderEntry'
        $verification.Parameters.SuccessAssertion |
            Should -Be 'OfflineBootRepairVerification: Passed'
        $verification.Parameters.BootRepairPlanFingerprint |
            Should -Be (Get-RecoveryOperationPlanFingerprint $repairPlan)
    }

    It 'contains no boot or storage mutation implementation' {
        $tokens = $null
        $parseErrors = $null
        $ast = [Management.Automation.Language.Parser]::ParseFile(
            (Join-Path `
                (Split-Path -Parent $modulePath) `
                'Recovery.BootRepairPlanning.psm1'),
            [ref]$tokens,
            [ref]$parseErrors
        )
        $commands = @($ast.FindAll(
                {
                    param($node)
                    $node -is [Management.Automation.Language.CommandAst]
                },
                $true
            ) | ForEach-Object { $_.GetCommandName() })

        $parseErrors.Count | Should -Be 0
        foreach ($forbidden in @(
                'bcdboot.exe'
                'bcdedit.exe'
                'Clear-Disk'
                'Format-Volume'
                'New-Partition'
                'Remove-Item'
                'Set-Partition'
            )) {
            $commands | Should -Not -Contain $forbidden
        }
    }
}
