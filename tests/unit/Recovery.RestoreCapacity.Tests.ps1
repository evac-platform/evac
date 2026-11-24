#Requires -Version 5.1
Describe 'Restore expanded image capacity arithmetic' {
    BeforeAll { Import-Module (Join-Path $PSScriptRoot '../../src/Restore/Recovery.RestoreInspection.psd1') -Force }
    BeforeEach {
        $script:expanded=[UInt64]68871147700
        Mock Invoke-RecoveryImagingOperation -ModuleName Recovery.RestoreInspection {
            [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{
                MetadataAvailable=$true
                Images=@([pscustomobject]@{ImageIndex=1;ImageSizeBytes=$script:expanded;Architecture='amd64'})
            }}
        }
    }
    It 'handles the reported 6887114770-byte margin without Int32 overflow' {
        $result=Get-RecoveryVolumeRestoreRequirements -ImagePath 'R:\image.wim' -ProviderId microsoft.dism
        $result.NativeImageSizeBytes | Should -Be ([UInt64]68871147700)
        $result.RequiredFreeBytes | Should -Be ([UInt64]75758262470)
    }
    It 'retains the one-GiB minimum margin for small images' {
        $script:expanded=[UInt64]1GB
        (Get-RecoveryVolumeRestoreRequirements -ImagePath 'R:\image.wim' -ProviderId microsoft.dism).RequiredFreeBytes | Should -Be 2GB
    }
    It 'rejects a requirement beyond UInt64 capacity before any restore can be planned' {
        $script:expanded=[UInt64]::MaxValue
        { Get-RecoveryVolumeRestoreRequirements -ImagePath 'R:\image.wim' -ProviderId microsoft.dism } | Should -Throw '*Expanded image size is invalid*'
    }
}
