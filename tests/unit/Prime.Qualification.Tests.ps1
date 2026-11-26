#Requires -Version 5.1

Describe 'WinPE runtime qualification contract' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $scriptPath = Join-Path `
            $root `
            'src/Qualification/Test-PrimePlatform.ps1'
        $content = Get-Content -LiteralPath $scriptPath -Raw
    }

    It 'requires a real WinPE environment and the PowerShell capabilities' {
        $content | Should -Match 'MiniNT'
        $content | Should -Match '\$PSVersionTable'
        $content | Should -Match 'ConsoleHost'
        $content | Should -Match 'PowerShell host UI'
        $content | Should -Match 'ConsoleInput'
        $content | Should -Match 'ReadKey'
        $content | Should -Match 'ConsoleRendering'
        $content | Should -Match 'TuiFoundation'
        $content | Should -Match 'Test-PrimeTuiFoundation'
        $content | Should -Match 'FullyQualifiedErrorId'
        $content | Should -Match 'ScriptStackTrace'
        $content | Should -Not -Match 'Pages\.Count -ne 10'
        $content | Should -Not -Match 'WinFormsRuntime'
        $content | Should -Not -Match 'System\.Windows\.Forms'
        $content | Should -Match 'RuntimeBuildIdentity'
        $content | Should -Match 'build-provenance\.json'
        foreach ($commandName in @(
                'Get-Disk'
                'Get-Partition'
                'Get-Volume'
                'Clear-Disk'
                'Initialize-Disk'
                'New-Partition'
                'Remove-Partition'
                'Format-Volume'
                'Get-WindowsImage'
                'New-WindowsImage'
                'Get-WmiObject'
                'Get-CimInstance'
            )) {
            $content | Should -Match ([regex]::Escape($commandName))
        }
        foreach ($moduleName in @('Storage', 'Dism', 'Prime.Bootstrap')) {
            $content | Should -Match ([regex]::Escape($moduleName))
        }
        $content | Should -Match ([regex]::Escape('Prime.Commands'))
        $content | Should -Match ([regex]::Escape('Prime.Tui'))
        $content | Should -Match ([regex]::Escape('Prime.CaptureExecution'))
        $content | Should -Match ([regex]::Escape('Prime.DeploymentExecution'))
        $content | Should -Match ([regex]::Escape('Prime.DeploymentVerification'))
        $content | Should -Match ([regex]::Escape('Prime.BootRepairExecution'))
        $content | Should -Match ([regex]::Escape('Prime.BootRepairVerification'))
        $content | Should -Match ([regex]::Escape('Prime.LayoutExecution'))
        $content | Should -Match ([regex]::Escape('Prime.Layout.MicrosoftStorage'))
        $content | Should -Match ([regex]::Escape('Prime.LayoutVerification'))
        $content | Should -Match ([regex]::Escape('Prime.Validation'))
    }

    It 'resolves the platform root after script parameter binding' {
        $failure = $null
        try {
            & $scriptPath
        }
        catch {
            $failure = $_.Exception.Message
        }

        $failure | Should -Be 'WinPE runtime PowerShell qualification failed. Inspect the returned checks or evidence file.'
    }

    It 'returns all failed checks without throwing when NoThrow is requested' {
        $result = & $scriptPath -NoThrow

        $result.Passed | Should -BeFalse
        @($result.Checks | Where-Object Name -eq 'WinPEEnvironment').Count |
            Should -Be 1
        ($result.Checks | Where-Object Name -eq 'WinPEEnvironment').Passed |
            Should -BeFalse
        $diagnostics = ($result.Checks |
                Where-Object Name -eq 'WinPEEnvironment').Diagnostics
        $diagnostics.Exception.Type | Should -Not -BeNullOrEmpty
        $diagnostics.Exception.Message | Should -Match 'MiniNT marker'
        $diagnostics.FullyQualifiedErrorId | Should -Not -BeNullOrEmpty
        $diagnostics.CategoryInfo | Should -Not -BeNullOrEmpty
        $diagnostics.LineNumber | Should -BeGreaterThan 0
        $diagnostics.PositionMessage | Should -Not -BeNullOrEmpty
        $diagnostics.ScriptStackTrace | Should -Not -BeNullOrEmpty
    }

    It 'does not remove an initialized command module from the caller session' {
        Import-Module (Join-Path $root 'src/Commands/Prime.Commands.psd1') -Force

        $null = & $scriptPath -NoThrow

        Get-Module Prime.Commands | Should -Not -BeNullOrEmpty
        Get-Command Invoke-PrimeCommand -ErrorAction Stop |
            Should -Not -BeNullOrEmpty
    }

    It 'contains no disk or image mutation commands' {
        $tokens = $null
        $parseErrors = $null
        $ast = [Management.Automation.Language.Parser]::ParseFile(
            $scriptPath,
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
                'Add-WindowsPackage'
                'Clear-Disk'
                'Dismount-WindowsImage'
                'Format-Volume'
                'Initialize-Disk'
                'Mount-WindowsImage'
                'New-Partition'
                'Remove-Partition'
                'Set-Partition'
            )) {
            $commands | Should -Not -Contain $forbidden
        }
    }
}
