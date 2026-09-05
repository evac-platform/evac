#Requires -Version 5.1

Describe 'WinPE runtime qualification contract' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $scriptPath = Join-Path `
            $root `
            'src/Qualification/Test-RecoveryPlatform.ps1'
        $content = Get-Content -LiteralPath $scriptPath -Raw
    }

    It 'requires a real WinPE environment and the PowerShell capabilities' {
        $content | Should -Match 'MiniNT'
        $content | Should -Match '\$PSVersionTable'
        $content | Should -Match 'WinFormsRuntime'
        $content | Should -Match 'Add-Type -AssemblyName System.Windows.Forms'
        $content | Should -Match 'System.Windows.Forms.Form'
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
                'Get-WmiObject'
                'Get-CimInstance'
            )) {
            $content | Should -Match ([regex]::Escape($commandName))
        }
        foreach ($moduleName in @('Storage', 'Dism', 'Recovery.Bootstrap')) {
            $content | Should -Match ([regex]::Escape($moduleName))
        }
        $content | Should -Match ([regex]::Escape('Recovery.Commands'))
        $content | Should -Match ([regex]::Escape('Recovery.CaptureExecution'))
        $content | Should -Match ([regex]::Escape('Recovery.DeploymentExecution'))
        $content | Should -Match ([regex]::Escape('Recovery.DeploymentVerification'))
        $content | Should -Match ([regex]::Escape('Recovery.BootRepairExecution'))
        $content | Should -Match ([regex]::Escape('Recovery.BootRepairVerification'))
        $content | Should -Match ([regex]::Escape('Recovery.LayoutExecution'))
        $content | Should -Match ([regex]::Escape('Recovery.Layout.MicrosoftStorage'))
        $content | Should -Match ([regex]::Escape('Recovery.LayoutVerification'))
        $content | Should -Match ([regex]::Escape('Recovery.Validation'))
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
