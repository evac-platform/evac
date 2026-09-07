#Requires -Version 5.1

Describe 'Recovery.QualificationComparison' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path $root `
            'src/Qualification/Recovery.QualificationComparison.psd1'
    }
    BeforeEach {
        Remove-Module Recovery.QualificationComparison -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
    }
    AfterEach {
        Remove-Module Recovery.QualificationComparison -ErrorAction SilentlyContinue
    }

    It 'compares capabilities warnings providers timing safety and timestamp trust' {
        $reference = [pscustomobject]@{
            Time=[pscustomobject]@{
                TimestampsTrusted=$true; TimeSource='NetworkTime'
                TimeSourceConfidence='Trusted'; Warnings=@('old warning')
            }
            Discovery=[pscustomobject]@{
                RuntimeQualification=[pscustomobject]@{ Checks=@(
                    [pscustomobject]@{ Name='Storage'; Passed=$true }
                    [pscustomobject]@{ Name='Legacy'; Passed=$true }
                ) }
                StorageInventory=[pscustomobject]@{ Disks=@(
                    [pscustomobject]@{
                        StableId='disk-a'; AddressableForMutation=$true
                        ProtectedReasons=@('InternalDisk'); SafetyFlags=@()
                    }
                ); Partitions=@() }
                CollectionDurationSeconds=1.0
            }
            CommandOutputs=@(
                [pscustomobject]@{
                    Name='imaging.providers'; Status='Succeeded'; Data=@(
                        [pscustomobject]@{ ProviderId='dism'; Version='1.0' }
                    )
                }
            )
        }
        $candidate = [pscustomobject]@{
            Time=[pscustomobject]@{
                TimestampsTrusted=$false; TimeSource='FirmwareOrRuntimeClock'
                TimeSourceConfidence='Unvalidated'; Warnings=@('new warning')
            }
            Discovery=[pscustomobject]@{
                RuntimeQualification=[pscustomobject]@{ Checks=@(
                    [pscustomobject]@{ Name='Storage'; Passed=$false }
                    [pscustomobject]@{ Name='NewCapability'; Passed=$true }
                ) }
                StorageInventory=[pscustomobject]@{ Disks=@(
                    [pscustomobject]@{
                        StableId='disk-a'; AddressableForMutation=$false
                        ProtectedReasons=@(); SafetyFlags=@('Offline')
                    }
                ); Partitions=@() }
                CollectionDurationSeconds=2.0
            }
            CommandOutputs=@(
                [pscustomobject]@{
                    Name='imaging.providers'; Status='Succeeded'; Data=@(
                        [pscustomobject]@{ ProviderId='dism'; Version='2.0' }
                    )
                }
            )
        }

        $result = Compare-RecoveryQualificationEvidence `
            -ReferenceEvidence $reference -CandidateEvidence $candidate

        $result.Capabilities.Added | Should -Contain 'Runtime/NewCapability'
        $result.Capabilities.Removed | Should -Contain 'Runtime/Legacy'
        $result.Capabilities.Changed.Name | Should -Contain 'Runtime/Storage'
        $result.Warnings.Added | Should -Contain 'Time: new warning'
        $result.Warnings.Removed | Should -Contain 'Time: old warning'
        $result.Providers.Changed.Name | Should -Contain 'Imaging/dism'
        $result.TimingRegressions.Count | Should -Be 1
        $result.SafetyStateRegressions.Count | Should -Be 1
        $result.SafetyStateRegressions[0].RemovedProtectedReasons |
            Should -Contain 'InternalDisk'
        $result.TimestampTrustChange.Changed | Should -BeTrue
        $result.TimestampTrustChange.CandidateTrusted | Should -BeFalse
    }

    It 'accepts JSON evidence paths without changing them' {
        $path = Join-Path $TestDrive 'evidence.json'
        [IO.File]::WriteAllText($path, (@{
                    Time=@{ TimestampsTrusted=$false; TimeSource='Clock' }
                    RuntimeQualification=@{ Checks=@() }
                    StorageInventory=@{ Disks=@(); Partitions=@() }
                } | ConvertTo-Json -Depth 8))

        $result = Compare-RecoveryQualificationEvidence `
            -ReferenceEvidence $path -CandidateEvidence $path

        $result.Capabilities.Added.Count | Should -Be 0
        $result.SafetyStateRegressions.Count | Should -Be 0
        $result.TimestampTrustChange.Changed | Should -BeFalse
    }
}
