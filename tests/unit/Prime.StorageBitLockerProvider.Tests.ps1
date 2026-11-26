#Requires -Version 5.1
Describe 'Read-only BitLocker CIM assessment' -Skip:($env:OS -ne 'Windows_NT') {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '../../src/Storage/Prime.Storage.psd1') -Force
    }
    BeforeEach {
        Mock -ModuleName Prime.Storage Get-Command { $true }
        Mock -ModuleName Prime.Storage Get-Command { $null } -ParameterFilter {$Name -eq 'Get-BitLockerVolume'}
        Mock -ModuleName Prime.Storage Get-CimInstance {
            [Microsoft.Management.Infrastructure.CimInstance]::new('Win32_EncryptableVolume','root/cimv2/Security/MicrosoftVolumeEncryption')
        }
        Mock -ModuleName Prime.Storage Invoke-CimMethod {
            param($MethodName)
            switch ($MethodName) {
                GetConversionStatus { [pscustomobject]@{ReturnValue=0;ConversionStatus=0;EncryptionPercentage=0} }
                GetLockStatus { [pscustomobject]@{ReturnValue=0;LockStatus=0} }
                GetProtectionStatus { [pscustomobject]@{ReturnValue=0;ProtectionStatus=0} }
            }
        }
    }
    It 'assesses a hidden volume by exact escaped DeviceID without assigning a letter' {
        $path='\\?\Volume{a55b4d9e-8111-4222-8333-123456789abc}\'
        $assessment=Get-PrimeBitLockerAssessment -MountPoint $path
        if ($assessment.Status -eq 'AssessmentFailed') { throw $assessment.Error.Message }
        $assessment.Status | Should -Be NotEncrypted
        Should -Invoke -ModuleName Prime.Storage Get-CimInstance -Times 1 -ParameterFilter {
            $Filter -eq "DeviceID = '\\\\?\\Volume{a55b4d9e-8111-4222-8333-123456789abc}\\'"
        }
    }
    It 'does not interpret a failed or incomplete CIM response as decrypted' {
        Mock -ModuleName Prime.Storage Invoke-CimMethod {[pscustomobject]@{ReturnValue=5}}
        (Get-PrimeBitLockerAssessment -MountPoint 'Q:\').Status | Should -Be AssessmentFailed
        Mock -ModuleName Prime.Storage Invoke-CimMethod {[pscustomobject]@{ReturnValue=0}}
        (Get-PrimeBitLockerAssessment -MountPoint 'Q:\').Status | Should -Be AssessmentFailed
    }
    It 'does not assess the parent drive when given a directory mount path' {
        (Get-PrimeBitLockerAssessment -MountPoint 'Q:\MountedServerData').Status | Should -Be Unsupported
        Should -Invoke -ModuleName Prime.Storage Get-CimInstance -Times 0
    }
}
