#Requires -Version 5.1
Describe 'evac command dispatcher' {
    BeforeAll {
        $script:root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $script:root 'src/Tui/Prime.Tui.psd1') -Force
    }

    It 'offers exactly the scan and rollout commands' {
        $text = Get-Content -LiteralPath (Join-Path $script:root 'launcher/evac.ps1') -Raw
        $text | Should -Match "ValidateSet\('Wim', 'Deployment', 'Mrimg', 'Vhdx'\)"
        $text | Should -Match "-notin @\('scan', 'rollout'\)"
        $text | Should -Not -Match '(?i)transform'
        ([regex]::Matches($text, "(?m)^\s+'(scan|rollout)' \{")).Count | Should -Be 2
    }

    It 'prints usage for an unknown command and does not start the platform' {
        $output = & pwsh -NoProfile -File (Join-Path $script:root 'launcher/evac.ps1') bogus 2>&1 | Out-String
        $LASTEXITCODE | Should -Be 2
        $output | Should -Match 'Unknown command: bogus'
        $output | Should -Match 'scan'
        $output | Should -Match 'rollout'
        $output | Should -Not -Match '(?i)transform'
    }

    It 'scan takes a fresh read-only inventory and lists Windows installations only on request' {
        InModuleScope Prime.Tui {
            Mock Write-Host {}
            Mock Prime.Commands\Invoke-PrimeCommand {
                if ($Name -eq 'storage.inventory') {
                    [pscustomobject]@{ Status = 'Succeeded'; Data = [pscustomobject]@{ Disks = @(); Partitions = @(); DetectedAtUtc = 'now' } }
                }
                else {
                    [pscustomobject]@{ Status = 'Succeeded'; Data = [pscustomobject]@{ Installations = @([pscustomobject]@{ RootPath = 'D:\'; DiskNumber = 1; PartitionNumber = 3; SizeBytes = 1GB }) } }
                }
            }
            $plain = Invoke-PrimeTuiScan -PlatformContext ([pscustomobject]@{})
            @($plain.WindowsInstallations).Count | Should -Be 0
            Should -Invoke Prime.Commands\Invoke-PrimeCommand -Times 1 -ParameterFilter { $Name -eq 'storage.inventory' }
            Should -Invoke Prime.Commands\Invoke-PrimeCommand -Times 0 -ParameterFilter { $Name -eq 'windows.installations' }
            $withWindows = Invoke-PrimeTuiScan -PlatformContext ([pscustomobject]@{}) -IncludeWindowsInstallations
            @($withWindows.WindowsInstallations).Count | Should -Be 1
        }
    }

    It 'rollout dispatches each mode to its existing guarded TUI workflow' -ForEach @(
        @{ Mode = 'Wim'; Function = 'Invoke-PrimeTuiRestorePlan' }
        @{ Mode = 'Deployment'; Function = 'Invoke-PrimeTuiDeploymentPlan' }
        @{ Mode = 'Mrimg'; Function = 'Invoke-PrimeTuiMacriumRestore' }
        @{ Mode = 'Vhdx'; Function = 'Invoke-PrimeTuiVhdxRestore' }
    ) {
        InModuleScope Prime.Tui -Parameters @{ Mode = $Mode; Function = $Function } {
            param($Mode, $Function)
            Mock Write-Host {}
            Mock New-PrimeTuiState { [pscustomobject]@{ CurrentViewModel = $null } }
            $view = [pscustomobject]@{ CurrentViewModel = [pscustomobject]@{ Title = 'T'; Status = 'Cancelled'; Lines = @() } }
            Mock Invoke-PrimeTuiRestorePlan { $script:called = 'Invoke-PrimeTuiRestorePlan'; $view }
            Mock Invoke-PrimeTuiDeploymentPlan { $script:called = 'Invoke-PrimeTuiDeploymentPlan'; $view }
            Mock Invoke-PrimeTuiMacriumRestore { $script:called = 'Invoke-PrimeTuiMacriumRestore'; $view }
            Mock Invoke-PrimeTuiVhdxRestore { $script:called = 'Invoke-PrimeTuiVhdxRestore'; $view }
            $script:called = $null
            $result = Invoke-PrimeTuiRollout -PlatformContext ([pscustomobject]@{}) -Mode $Mode
            $script:called | Should -Be $Function
            $result.Status | Should -Be 'Cancelled'
        }
    }

    It 'rollout without a mode requires an explicit numbered selection' {
        InModuleScope Prime.Tui {
            Mock Write-Host {}
            Mock Read-Host { '' }
            { Invoke-PrimeTuiRollout -PlatformContext ([pscustomobject]@{}) } | Should -Throw '*cancelled*'
        }
    }
}
