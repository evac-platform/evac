#Requires -Version 5.1

Describe 'Prime.Validation' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module `
            (Join-Path $root 'src/Validation/Prime.Validation.psd1') `
            -Force
        function New-ValidationContext {
            param (
                [bool]$IsWinPE = $true,
                [string]$PowerShellVersion = '5.1.26100.1'
            )
            return [pscustomobject]@{
                Environment = [pscustomobject]@{
                    IsWinPE = $IsWinPE
                    PowerShellVersion = $PowerShellVersion
                }
                Storage = [pscustomobject]@{ Disks = @() }
                Providers = @([pscustomobject]@{
                        Constraints = [pscustomobject]@{ Available = $true }
                    })
            }
        }
    }

    It 'passes the cached supported runtime baseline' {
        $report = Test-PrimeRuntimePreflight `
            -Context (New-ValidationContext)
        $report.Passed | Should -BeTrue
        $report.Checks.Count | Should -Be 4
        @($report.Checks | Where-Object { -not $_.Passed }).Count |
            Should -Be 0
    }

    It 'reports each missing required prerequisite without throwing' {
        $context = New-ValidationContext -IsWinPE $false -PowerShellVersion 'bad'
        $context.Storage = $null
        $context.Providers = @([pscustomobject]@{
                Constraints = [pscustomobject]@{ Available = $false }
            })
        $report = Test-PrimeRuntimePreflight -Context $context

        $report.Passed | Should -BeFalse
        @($report.Checks | Where-Object { -not $_.Passed }).Count |
            Should -Be 4
        $report.Checks.Name | Should -Contain 'PowerShellBaseline'
    }

    It 'contains no discovery, network, planning, or mutation commands' {
        $source = Get-Content `
            (Join-Path $root 'src/Validation/Prime.Validation.psm1') `
            -Raw
        foreach ($command in @(
                'Get-Disk', 'Get-CimInstance', 'Test-Connection',
                'Mount-WindowsImage', 'Clear-Disk', 'New-PrimeOperationPlan'
            )) {
            $source | Should -Not -Match ([regex]::Escape($command))
        }
    }
}
