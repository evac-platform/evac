#Requires -Version 5.1

Describe 'Read-only recovery discovery qualification' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $scriptPath = Join-Path $root `
            'src/Qualification/Invoke-RecoveryDiscoveryQualification.ps1'
        Import-Module (Join-Path $root 'src/Commands/Recovery.Commands.psd1') -Force

        function New-TestDiscoveryContext {
            param (
                [object[]]$Disks = @(),
                [object[]]$Partitions = @()
            )

            [pscustomobject]@{
                ContextVersion = '1.0'
                SessionId = [Guid]::NewGuid()
                PlatformRoot = [string]$root
                RuntimeIdentity = $null
                Environment = [pscustomobject]@{
                    IsWinPE = $false
                    PowerShellVersion = '5.1'
                }
                Storage = [pscustomobject]@{
                    Disks = $Disks
                    Partitions = $Partitions
                }
                Providers = @([pscustomobject]@{
                        Constraints = [pscustomobject]@{ Available = $true }
                    })
                Networking = @()
                Diagnostics = @()
                Modules = [pscustomobject]@{}
            }
        }
    }

    It 'continues through independent read-only stages when runtime qualification fails' {
        $context = New-TestDiscoveryContext

        $result = & $scriptPath -PlatformContext $context -PlatformRoot $root

        $result.SessionReady | Should -BeTrue
        $result.QualificationPassed | Should -BeFalse
        $result.PreflightPassed | Should -BeFalse
        $result.DiscoveryPassed | Should -BeTrue
        $result.StorageInventory | Should -Not -BeNullOrEmpty
    }

    It 'persists JSON and text only to an explicitly mapped external disk' {
        $evidenceDirectory = Join-Path $TestDrive 'evidence'
        $context = New-TestDiscoveryContext `
            -Disks @([pscustomobject]@{
                    DiskNumber = 7
                    StableId = 'usb-disk-stable-id'
                    BusType = 'USB'
                }) `
            -Partitions @([pscustomobject]@{
                    DiskNumber = 7
                    AccessPaths = @([IO.Path]::GetPathRoot($evidenceDirectory))
                })

        $result = & $scriptPath `
            -PlatformContext $context `
            -PlatformRoot $root `
            -EvidenceDirectory $evidenceDirectory

        $result.Evidence | Should -Not -BeNullOrEmpty
        Test-Path -LiteralPath $result.Evidence.JsonPath | Should -BeTrue
        Test-Path -LiteralPath $result.Evidence.TextPath | Should -BeTrue
        (Get-Content -LiteralPath $result.Evidence.JsonPath -Raw |
                ConvertFrom-Json).Evidence.JsonPath | Should -Be $result.Evidence.JsonPath
    }

    It 'refuses evidence persistence on a disk not identified as external' {
        $evidenceDirectory = Join-Path $TestDrive 'internal-evidence'
        $context = New-TestDiscoveryContext `
            -Disks @([pscustomobject]@{
                    DiskNumber = 0
                    StableId = 'internal-disk-stable-id'
                    BusType = 'NVMe'
                }) `
            -Partitions @([pscustomobject]@{
                    DiskNumber = 0
                    AccessPaths = @([IO.Path]::GetPathRoot($evidenceDirectory))
                })

        $result = & $scriptPath `
            -PlatformContext $context `
            -PlatformRoot $root `
            -EvidenceDirectory $evidenceDirectory

        $result.Evidence | Should -BeNullOrEmpty
        @($result.Errors | Where-Object Phase -eq Evidence).Count | Should -Be 1
        Test-Path -LiteralPath $evidenceDirectory | Should -BeFalse
    }

    It 'does not write evidence without an explicit destination' {
        $content = Get-Content -LiteralPath $scriptPath -Raw
        $content | Should -Match 'IsNullOrWhiteSpace\(\$EvidenceDirectory\)'
        $content | Should -Match 'Resolve-RecoveryExternalEvidenceDirectory'
    }

    It 'contains no destructive or capture command invocation' {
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
                'Add-WindowsPackage', 'bcdboot', 'bcdedit', 'capture.execute',
                'Clear-Disk', 'deployment.execute', 'Dismount-WindowsImage',
                'diskpart', 'Format-Volume', 'Initialize-Disk',
                'layout.execute', 'Mount-WindowsImage', 'New-Partition',
                'Remove-Partition', 'Set-Partition'
            )) {
            $commands | Should -Not -Contain $forbidden
        }
        $content = Get-Content -LiteralPath $scriptPath -Raw
        $content | Should -Not -Match '-Name\s+[''\"](?:capture|deployment|layout|boot-repair)\.'
    }
}
