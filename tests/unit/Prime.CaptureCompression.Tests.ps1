#Requires -Version 5.1
Describe 'Capture priority selection' {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '../../src/Tui/Prime.Tui.psd1') -Force
    }
    It 'offers speed by default and selectable compression priorities' -ForEach @(
        @{Answer='';Expected='Speed'},@{Answer='1';Expected='Speed'},
        @{Answer='2';Expected='Balanced'},@{Answer='3';Expected='Maximum'},
        @{Answer='Q';Expected=$null}
    ) {
        InModuleScope Prime.Tui -Parameters @{Answer=$Answer;Expected=$Expected} {
            param($Answer,$Expected)
            Mock Write-Host {}
            Mock Read-Host { $Answer }
            $selected=Select-PrimeTuiCaptureCompression
            if ($null -eq $Expected) { $selected | Should -BeNullOrEmpty }
            else { $selected | Should -Be $Expected }
        }
    }
    It 'rejects invalid input instead of silently choosing compression' {
        InModuleScope Prime.Tui {
            Mock Write-Host {}
            Mock Read-Host { '4' }
            { Select-PrimeTuiCaptureCompression } | Should -Throw '*Select priority*'
        }
    }
}
