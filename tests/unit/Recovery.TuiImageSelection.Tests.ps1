#Requires -Version 5.1
Describe 'Numbered catalog image selection' {
    BeforeAll { Import-Module (Join-Path $PSScriptRoot '../../src/Tui/Recovery.Tui.psd1') -Force }
    BeforeEach {
        InModuleScope Recovery.Tui {
            $script:catalog=[pscustomobject]@{Entries=@(
                [pscustomobject]@{ImageSetId='ordinary';FriendlyName='Laptop backup';State='Available';CaptureType='WindowsVolumeCapture'}
                [pscustomobject]@{ImageSetId='broken';FriendlyName='Broken image';State='Corrupt';CaptureType='GeneralizedDeployment'}
                [pscustomobject]@{ImageSetId='generalized';FriendlyName='Windows template';State='Available';CaptureType='GeneralizedDeployment'}
            )}
            $script:answer='1'
            Mock Write-Host {}
            Mock Read-Host { $script:answer }
        }
    }
    It 'lists only available generalized images for deployment and selects by number' {
        InModuleScope Recovery.Tui {
            $image=Select-RecoveryTuiCatalogImage -Catalog $script:catalog -CaptureType GeneralizedDeployment
            $image.ImageSetId | Should -Be 'generalized'
            Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $Object -match '^1\. Windows template' }
            Should -Invoke Write-Host -Times 0 -ParameterFilter { $Object -match 'Laptop backup|Broken image' }
            Should -Invoke Read-Host -Times 1 -Exactly -ParameterFilter { $Prompt -eq 'Image number (blank to cancel)' }
        }
    }
    It 'allows explicit selection of another available catalog image' {
        InModuleScope Recovery.Tui {
            $script:answer='2'
            (Select-RecoveryTuiCatalogImage -Catalog $script:catalog).ImageSetId | Should -Be 'generalized'
        }
    }
    It 'directs ordinary captures to Restore before asking for any deployment identifiers' {
        InModuleScope Recovery.Tui {
            $script:catalog.Entries=@($script:catalog.Entries | Where-Object CaptureType -eq WindowsVolumeCapture)
            { Select-RecoveryTuiCatalogImage -Catalog $script:catalog -CaptureType GeneralizedDeployment } | Should -Throw '*Restore Windows Volume*'
            Should -Invoke Read-Host -Times 0
        }
    }
    It 'never silently selects even a single eligible image' {
        InModuleScope Recovery.Tui {
            $script:answer=''
            { Select-RecoveryTuiCatalogImage -Catalog $script:catalog -CaptureType GeneralizedDeployment } | Should -Throw '*cancelled*'
        }
    }
    It 'rejects UUID input or an out-of-range number' -ForEach @(@{Answer='generalized'},@{Answer='3'},@{Answer='0'}) {
        InModuleScope Recovery.Tui -Parameters @{Answer=$Answer} {
            param($Answer)
            $script:answer=$Answer
            { Select-RecoveryTuiCatalogImage -Catalog $script:catalog } | Should -Throw '*displayed number*'
        }
    }
}
