#Requires -Version 5.1

Describe 'Recovery.DeploymentVerification' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Core/Operations/Recovery.Core.psd1') -Force
        Import-Module (Join-Path $root 'src/Deployment/Recovery.DeploymentVerification.psd1') -Force
    }

    BeforeEach {
        $windows = Join-Path $TestDrive ([Guid]::NewGuid().ToString() + '/windows')
        $system = Join-Path $TestDrive ([Guid]::NewGuid().ToString() + '/system')
        $files = @(
            (Join-Path $windows 'Windows/System32/Config/SYSTEM')
            (Join-Path $windows 'Windows/System32/Config/SOFTWARE')
            (Join-Path $windows 'Windows/System32/ntoskrnl.exe')
            (Join-Path $windows 'Windows/System32/winload.efi')
            (Join-Path $windows 'Windows/System32/drivers/disk.sys')
            (Join-Path $windows 'Windows/System32/drivers/partmgr.sys')
            (Join-Path $windows 'Windows/System32/drivers/volmgr.sys')
            (Join-Path $system 'EFI/Microsoft/Boot/bootmgfw.efi')
            (Join-Path $system 'EFI/Microsoft/Boot/BCD')
        )
        foreach ($file in $files) {
            [void][IO.Directory]::CreateDirectory((Split-Path -Parent $file))
            [IO.File]::WriteAllText($file, 'test')
        }
        $deploymentId = [Guid]::NewGuid()
        $imageSetId = [Guid]::NewGuid()
        $fingerprint = 'a' * 64
        $sha256 = 'b' * 64
        $evidencePath = Join-Path $windows 'RecoveryPlatform/deployment-evidence.json'
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $evidencePath))
        [IO.File]::WriteAllText($evidencePath, ([pscustomobject]@{
                    SchemaId = 'winpe-recovery.deployment-evidence'
                    SchemaVersion = '1.0'
                    DeploymentOperationId = [string]$deploymentId
                    DeploymentPlanFingerprint = $fingerprint
                    ImageSetId = [string]$imageSetId
                    ImageSha256 = $sha256
                    ImageIndex = 1
                    ManifestSha256 = ('c' * 64)
                    TargetDiskStableId = 'disk-id'
                    TargetWindowsPartitionStableId = 'windows-id'
                    TargetSystemPartitionStableId = 'system-id'
                } | ConvertTo-Json))
        $script:verificationPlan = New-RecoveryOperationPlan `
            -OperationType VerifyOfflineDeployment `
            -IsMutating $false `
            -ProviderId test.apply `
            -Parameters @{
                DeploymentOperationId = $deploymentId
                DeploymentPlanFingerprint = $fingerprint
                ExpectedImageSetId = $imageSetId
                ExpectedImageSha256 = $sha256
                ExpectedImageIndex = 1
                ExpectedManifestSha256 = ('c' * 64)
                TargetDiskStableId = 'disk-id'
                TargetDiskSizeBytes = [UInt64]200000
                TargetWindowsPartitionStableId = 'windows-id'
                TargetWindowsPartitionSizeBytes = [UInt64]150000
                TargetSystemPartitionStableId = 'system-id'
                WindowsRoot = $windows
                SystemRoot = $system
                EvidencePath = $evidencePath
                SuccessAssertion = 'OfflineDeploymentVerification: Passed'
            }
        Mock -ModuleName Recovery.DeploymentVerification Get-RecoveryStorageInventory {
            [pscustomobject]@{
                Disks = @([pscustomobject]@{ StableId = 'disk-id'; DiskNumber = 3; SizeBytes = [UInt64]200000 })
                Partitions = @(
                    [pscustomobject]@{ StableId = 'windows-id'; DiskNumber = 3; SizeBytes = [UInt64]150000; AccessPaths = @($script:verificationPlan.Parameters.WindowsRoot) }
                    [pscustomobject]@{ StableId = 'system-id'; DiskNumber = 3; SizeBytes = [UInt64]10000; AccessPaths = @($script:verificationPlan.Parameters.SystemRoot) }
                )
            }
        }
    }

    It 'passes all structural checks without claiming a boot test' {
        $result = Test-RecoveryOfflineDeployment -Plan $verificationPlan
        $result.Status | Should -Be 'Succeeded'
        $result.Data.Passed | Should -BeTrue
        $result.Data.Assertion | Should -Be 'OfflineDeploymentVerification: Passed'
        $result.Data.BootTested | Should -BeFalse
        @($result.Data.Checks).Count | Should -Be 6
        @($result.Data.Checks | Where-Object { -not $_.Passed }).Count |
            Should -Be 0
    }

    It 'fails closed when evidence or boot files do not match' {
        [IO.File]::WriteAllText($verificationPlan.Parameters.EvidencePath, '{}')
        Remove-Item (Join-Path $verificationPlan.Parameters.SystemRoot 'EFI/Microsoft/Boot/BCD')
        $result = Test-RecoveryOfflineDeployment -Plan $verificationPlan
        $result.Status | Should -Be 'Failed'
        $result.Data.Passed | Should -BeFalse
        $result.Errors[0].Code | Should -Be 'Deployment.VerificationFailed'
        @($result.Data.Checks | Where-Object { -not $_.Passed }).Name |
            Should -Contain 'AppliedImageMetadata'
        @($result.Data.Checks | Where-Object { -not $_.Passed }).Name |
            Should -Contain 'UefiBootFilesAndBcd'
    }
}
