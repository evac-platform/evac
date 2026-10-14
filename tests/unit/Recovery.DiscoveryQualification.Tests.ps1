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

    BeforeEach {
        $global:RecoveryDiscoveryTestInventory = [pscustomobject]@{
            DetectedAtUtc = [DateTime]::UtcNow
            StorageCmdletsAvailable = $true
            Disks = @()
            Partitions = @()
        }
        Mock -ModuleName Recovery.Commands Get-RecoveryFreshStorageInventory {
            $global:RecoveryDiscoveryTestInventory
        }
    }

    AfterEach {
        Remove-Variable RecoveryDiscoveryTestInventory -Scope Global -ErrorAction SilentlyContinue
    }

    It 'continues through independent read-only stages when runtime qualification fails' {
        $context = New-TestDiscoveryContext
        $global:RecoveryDiscoveryTestInventory = $context.Storage

        $result = & $scriptPath -PlatformContext $context -PlatformRoot $root

        $result.SessionReady | Should -BeTrue
        $result.QualificationPassed | Should -BeFalse
        $result.PreflightPassed | Should -BeFalse
        $result.DiscoveryPassed | Should -BeTrue
        $result.StorageInventory | Should -Not -BeNullOrEmpty
    }

    It 'retains addressability protection structural and derived identity evidence' {
        $context = New-TestDiscoveryContext
        $global:RecoveryDiscoveryTestInventory = [pscustomobject]@{
            DetectedAtUtc=[DateTime]::UtcNow; StorageCmdletsAvailable=$true
            Disks=@([pscustomobject]@{
                    DiskNumber=0; StableId='disk-a'; IdentityKind='UniqueId'
                    AddressableForMutation=$true
                    ProtectedReasons=@('InternalDisk'); SafetyFlags=@()
                })
            Partitions=@([pscustomobject]@{
                    DiskNumber=0; PartitionNumber=2
                    StableId='derived:mbr:sha256:test'
                    ParentDiskStableId='disk-a'
                    IdentityKind='DerivedMbrPartition'; IdentityIsNative=$false
                    PartitionRole='MicrosoftReserved'
                    VolumeSemanticState='NotApplicable'
                    AddressableForMutation=$true
                    ProtectedReasons=@('ReservedPartition'); SafetyFlags=@()
                    AccessPaths=@()
                })
        }

        $result = & $scriptPath -PlatformContext $context -PlatformRoot $root

        $result.StorageInventory.Disks[0].AddressableForMutation |
            Should -BeTrue
        $result.StorageInventory.Disks[0].ProtectedReasons |
            Should -Contain 'InternalDisk'
        $result.StorageInventory.Partitions[0].IdentityKind |
            Should -Be 'DerivedMbrPartition'
        $result.StorageInventory.Partitions[0].IdentityIsNative |
            Should -BeFalse
        $result.StorageInventory.Partitions[0].VolumeSemanticState |
            Should -Be 'NotApplicable'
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
        $global:RecoveryDiscoveryTestInventory = $context.Storage

        $result = & $scriptPath `
            -PlatformContext $context `
            -PlatformRoot $root `
            -EvidenceDirectory $evidenceDirectory

        $result.Evidence | Should -Not -BeNullOrEmpty
        Test-Path -LiteralPath $result.Evidence.JsonPath | Should -BeTrue
        Test-Path -LiteralPath $result.Evidence.TextPath | Should -BeTrue
        $rawEvidence = Get-Content -LiteralPath $result.Evidence.JsonPath -Raw
        ($rawEvidence | ConvertFrom-Json).Evidence.JsonPath |
            Should -Be $result.Evidence.JsonPath
        $rawEvidence | Should -Not -Match '/Date\('
        $rawEvidence | Should -Match '"CollectedAtUtc"\s*:\s*"[^"]+Z"'
    }

    It 'exports bounded capture failure history without rerunning capture' {
        $evidenceDirectory = Join-Path $TestDrive 'capture-analytics'
        $context = New-TestDiscoveryContext `
            -Disks @([pscustomobject]@{ DiskNumber=7; StableId='usb'; BusType='USB' }) `
            -Partitions @([pscustomobject]@{ DiskNumber=7; AccessPaths=@([IO.Path]::GetPathRoot($evidenceDirectory)) })
        $global:RecoveryDiscoveryTestInventory = $context.Storage
        $context | Add-Member CaptureHistory @(
            1..12 | ForEach-Object { [pscustomobject]@{Status='Failed';Lines=@("Capture failure $_")} }
        )
        $analyticsPath = Join-Path $root 'src/Qualification/Invoke-RecoveryAnalyticsDump.ps1'
        $result = & $analyticsPath -PlatformContext $context -PlatformRoot $root `
            -EvidenceDirectory $evidenceDirectory -CommandName @('imaging.providers')
        $result.CaptureHistory.Count | Should -Be 10
        $result.CaptureHistory[0].Lines | Should -Contain 'Capture failure 3'
        $result.CaptureHistory[9].Lines | Should -Contain 'Capture failure 12'
        $raw = Get-Content -LiteralPath $result.Evidence.JsonPath -Raw
        $raw | Should -Match 'Capture failure 12'
        $result.CommandOutputs.Name | Should -Not -Contain 'capture.execute'
    }

    It 'persists evidence to a non-system SAS disk used by Hyper-V qualification' {
        $evidenceDirectory = Join-Path $TestDrive 'hyperv-evidence'
        $context = New-TestDiscoveryContext `
            -Disks @([pscustomobject]@{
                    DiskNumber = 9
                    StableId = 'hyperv-sas-stable-id'
                    BusType = 'SAS'
                    IsBoot = $false
                    IsSystem = $false
                }) `
            -Partitions @([pscustomobject]@{
                    DiskNumber = 9
                    AccessPaths = @([IO.Path]::GetPathRoot($evidenceDirectory))
                    IsBoot = $false
                    IsSystem = $false
                })
        $global:RecoveryDiscoveryTestInventory = $context.Storage

        $result = & $scriptPath `
            -PlatformContext $context `
            -PlatformRoot $root `
            -EvidenceDirectory $evidenceDirectory

        $result.Evidence | Should -Not -BeNullOrEmpty
        Test-Path -LiteralPath $result.Evidence.JsonPath | Should -BeTrue
        Test-Path -LiteralPath $result.Evidence.TextPath | Should -BeTrue
    }

    It 'refuses evidence persistence to a SAS system disk' {
        $evidenceDirectory = Join-Path $TestDrive 'sas-system-evidence'
        $context = New-TestDiscoveryContext `
            -Disks @([pscustomobject]@{
                    DiskNumber = 9
                    StableId = 'sas-system-stable-id'
                    BusType = 'SAS'
                    IsBoot = $false
                    IsSystem = $true
                }) `
            -Partitions @([pscustomobject]@{
                    DiskNumber = 9
                    AccessPaths = @([IO.Path]::GetPathRoot($evidenceDirectory))
                    IsBoot = $false
                    IsSystem = $true
                })
        $global:RecoveryDiscoveryTestInventory = $context.Storage

        $result = & $scriptPath `
            -PlatformContext $context `
            -PlatformRoot $root `
            -EvidenceDirectory $evidenceDirectory

        $result.Evidence | Should -BeNullOrEmpty
        @($result.Errors | Where-Object Phase -eq Evidence).Count | Should -Be 1
        Test-Path -LiteralPath $evidenceDirectory | Should -BeFalse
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
        $global:RecoveryDiscoveryTestInventory = $context.Storage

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

    It 'keeps the analytics collector read-only and delegates to the discovery collector' {
        $analyticsPath = Join-Path $root `
            'src/Qualification/Invoke-RecoveryAnalyticsDump.ps1'
        $tokens = $null
        $parseErrors = $null
        $ast = [Management.Automation.Language.Parser]::ParseFile(
            $analyticsPath,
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
        $content = Get-Content -LiteralPath $analyticsPath -Raw
        $content | Should -Match 'Invoke-RecoveryDiscoveryQualification\.ps1'
        foreach ($forbidden in @(
                'bcdboot', 'bcdedit', 'Clear-Disk', 'dism', 'diskpart',
                'Format-Volume', 'Initialize-Disk', 'Mount-WindowsImage',
                'New-Partition', 'Remove-Partition', 'Set-Partition'
            )) {
            $commands | Should -Not -Contain $forbidden
        }
    }

    It 'emits a bounded versioned evidence schema with explicit identity and health fields' {
        $context = New-TestDiscoveryContext
        $context.RuntimeIdentity = [pscustomobject]@{
            SchemaId='winpe-recovery.runtime-build'; SchemaVersion='1.0'
            PlatformVersion='0.1.0'; GitCommit=('a' * 40); SourceTreeDirty=$false
            Architecture='amd64'; AdkVersion='10.1.26100.2454'; WinPEVersion='10.0.26100.1'
            BuildProfile=[pscustomobject]@{ Id='profile'; Version='1.0.0' }
        }
        $context.Storage = [pscustomobject]@{
            DetectedAtUtc=[DateTime]::UtcNow; StorageCmdletsAvailable=$true
            Disks=@([pscustomobject]@{ DiskNumber=4; StableId='disk-4'; IdentityKind='UniqueId'; FriendlyName='USB'; SizeBytes=[UInt64]250GB; BusType='USB'; OperationalStatus=@('Online'); HealthStatus='Healthy'; SafetyFlags=@(); IsEligibleForGuardedMutation=$true })
            Partitions=@([pscustomobject]@{ DiskNumber=4; PartitionNumber=1; StableId='partition-4'; ParentDiskStableId='disk-4'; IdentityKind='Guid'; AccessPaths=@('I:\'); FileSystem='NTFS'; SizeBytes=[UInt64]200GB; SizeRemainingBytes=[UInt64]150GB; VolumeHealthStatus='Healthy'; VolumeOperationalStatus=@('OK'); SafetyFlags=@(); IsEligibleForGuardedMutation=$true })
        }
        $global:RecoveryDiscoveryTestInventory = $context.Storage

        $result = & $scriptPath -PlatformContext $context -PlatformRoot $root

        $result.SchemaVersion | Should -Be '2.1'
        $result.RuntimeIdentity.BuildIdentity.GitCommit | Should -Be ('a' * 40)
        $result.StorageInventory.Disks[0].PSObject.Properties.Name | Should -Contain 'SafetyFlags'
        $result.StorageInventory.Partitions[0].PSObject.Properties.Name | Should -Contain 'VolumeHealthStatus'
        $result.StorageInventory.Partitions[0].PSObject.Properties.Name | Should -Contain 'ParentDiskStableId'
        ($result | ConvertTo-Json -Depth 30) | Should -Not -Match 'CimInstanceProperties'
    }
}
