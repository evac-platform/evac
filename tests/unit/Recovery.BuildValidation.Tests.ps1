#Requires -Version 5.1

Describe 'Recovery.BuildValidation' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $validationModulePath = Join-Path `
            $root `
            'build/Recovery.BuildValidation.psm1'
        $preflightScriptPath = Join-Path `
            $root `
            'build/Test-RecoveryBuildPrerequisite.ps1'
        $artifactScriptPath = Join-Path `
            $root `
            'build/Test-RecoveryBuildArtifact.ps1'
        $integrationScriptPath = Join-Path `
            $root `
            'tests/integration/Invoke-RecoveryImageBuildIntegration.ps1'
    }

    BeforeEach {
        Remove-Module Recovery.BuildValidation -ErrorAction SilentlyContinue
        Import-Module $validationModulePath -Force
    }

    AfterEach {
        Remove-Module Recovery.BuildValidation -ErrorAction SilentlyContinue
    }

    It 'accepts an explicitly supplied WIM from an arbitrary user location' {
        $userDirectory = Join-Path $TestDrive 'operator-images'
        [void] (New-Item -Path $userDirectory -ItemType Directory)
        $userWim = Join-Path $userDirectory 'my-custom-boot.wim'
        [System.IO.File]::WriteAllText($userWim, 'user supplied image')

        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationWindows { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationAdministrator { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationCommand { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Get-RecoveryBuildValidationSourceMetadata {
                [pscustomobject]@{
                    Path = $userWim
                    Sha256 = 'source-hash'
                    MetadataAvailable = $true
                    Images = @([pscustomobject]@{ ImageIndex = 3 })
                }
            }

        $result = Test-RecoveryBuildPrerequisite `
            -SourceWim $userWim `
            -ImageIndex 3

        $result.Ready | Should -BeTrue
        $result.IsReadOnly | Should -BeTrue
        $result.SourceWim | Should -Be $userWim
        $result.SourceMetadata.Sha256 | Should -Be 'source-hash'
        (Get-Content -LiteralPath $userWim -Raw) |
            Should -Be 'user supplied image'
    }

    It 'reports failed preflight checks without creating a missing source' {
        $missingWim = Join-Path $TestDrive 'missing.wim'

        $result = Test-RecoveryBuildPrerequisite `
            -SourceWim $missingWim `
            -ImageIndex 1

        $result.Ready | Should -BeFalse
        $result.Checks.Name | Should -Contain 'SourceWimExists'
        ($result.Checks |
                Where-Object { $_.Name -eq 'SourceWimExists' }).Passed |
            Should -BeFalse
        Test-Path -LiteralPath $missingWim | Should -BeFalse
    }

    It 'fails conservative free-space validation below the required reserve' {
        Mock -ModuleName Recovery.BuildValidation `
            Get-RecoveryBuildAvailableBytes { [UInt64]1000 }

        $result = Test-RecoveryBuildFreeSpace `
            -WorkRoot (Join-Path $TestDrive 'future-work') `
            -SourceWimBytes 400 `
            -PayloadBytes 100 `
            -ReserveBytes 200

        $result.RequiredBytes | Should -Be 1100
        $result.AvailableBytes | Should -Be 1000
        $result.Passed | Should -BeFalse
        $result.IsReadOnly | Should -BeTrue
    }

    It 'reports an abandoned planned mount without cleaning it' {
        $mountPath = Join-Path $TestDrive 'mount'
        Mock -ModuleName Recovery.BuildValidation Get-Command {
            [pscustomobject]@{ Name = 'Get-WindowsImage' }
        } -ParameterFilter { $Name -eq 'Get-WindowsImage' }
        Mock -ModuleName Recovery.BuildValidation Get-RecoveryMountedWindowsImage {
            [pscustomobject]@{ Path = $mountPath; MountStatus = 'NeedsRemount' }
        }

        $result = Test-RecoveryBuildMountState -MountPath $mountPath

        $result.HasAbandonedMount | Should -BeTrue
        $result.Passed | Should -BeFalse
        $result.Guidance | Should -Match 'Dismount-WindowsImage'
        $result.IsReadOnly | Should -BeTrue
    }

    It 'requires the optional-component servicing command only when needed' {
        $userWim = Join-Path $TestDrive 'custom.wim'
        $component = Join-Path $TestDrive 'WinPE-WMI.cab'
        [System.IO.File]::WriteAllText($userWim, 'image')
        [System.IO.File]::WriteAllText($component, 'component')

        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationWindows { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationAdministrator { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Get-RecoveryBuildValidationSourceMetadata {
                [pscustomobject]@{
                    Path = $userWim
                    Sha256 = 'source-hash'
                    MetadataAvailable = $true
                    Images = @([pscustomobject]@{ ImageIndex = 1 })
                }
            }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationCommand {
                return $Name -ne 'Add-WindowsPackage'
            }

        $result = Test-RecoveryBuildPrerequisite `
            -SourceWim $userWim `
            -ImageIndex 1 `
            -OptionalComponentPath $component

        $result.Ready | Should -BeFalse
        $result.OptionalComponents[0].Valid | Should -BeTrue
        ($result.Checks |
                Where-Object { $_.Name -eq 'Command:Add-WindowsPackage' }).Passed |
            Should -BeFalse
    }

    It 'requires package metadata inspection for a profile build' {
        $userWim = Join-Path $TestDrive 'profile-source.wim'
        $component = Join-Path $TestDrive 'WinPE-WMI.cab'
        [System.IO.File]::WriteAllText($userWim, 'image')
        [System.IO.File]::WriteAllText($component, 'component')
        $buildProfile = [pscustomobject]@{
            Id = 'test-amd64-profile'
            Architecture = 'amd64'
            ImageVersionPrefix = '10.0.26100.'
            Language = 'en-US'
            OptionalComponents = @(
                [pscustomobject]@{ Path = $component }
            )
        }

        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationWindows { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationAdministrator { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Get-RecoveryBuildValidationSourceMetadata {
                [pscustomobject]@{
                    Path = $userWim
                    Sha256 = 'source-hash'
                    MetadataAvailable = $true
                    Images = @([pscustomobject]@{
                            ImageIndex = 1
                            Architecture = 9
                            Version = [Version]'10.0.26100.1'
                            Languages = @('en-US')
                        })
                }
            }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationCommand {
                return $Name -ne 'Get-WindowsPackage'
            }

        $result = Test-RecoveryBuildPrerequisite `
            -SourceWim $userWim `
            -ImageIndex 1 `
            -BuildProfile $buildProfile

        $result.Ready | Should -BeFalse
        ($result.Checks | Where-Object {
                $_.Name -eq 'BuildProfileImageCompatibility'
            }).Passed | Should -BeTrue
        ($result.Checks | Where-Object {
                $_.Name -eq 'Command:Get-WindowsPackage'
            }).Passed | Should -BeFalse
    }

    It 'rejects preflight package metadata with the wrong architecture' {
        $component = [pscustomobject]@{
            Name = 'WinPE-PowerShell'
            Path = 'PowerShell.cab'
            PackageNamePattern = '*WinPE-PowerShell-Package*'
            Language = ''
        }
        $profile = [pscustomobject]@{
            Id = 'test-profile'
            Architecture = 'amd64'
            ImageVersionPrefix = '10.0.26100.'
            OptionalComponents = @($component)
        }

        InModuleScope Recovery.BuildValidation -Parameters @{
            Profile = $profile
        } {
            param($Profile)

            Mock Get-RecoveryBuildValidationPackageMetadata {
                [pscustomobject]@{
                    PackageName = 'Microsoft-Windows-WinPE-PowerShell-Package~31bf3856ad364e35~arm64~~10.0.26100.1'
                }
            }
            {
                Test-RecoveryBuildProfilePackages -BuildProfile $Profile
            } | Should -Throw '*architecture*does not match*'
        }
    }

    It 'rejects preflight package metadata with the wrong language' {
        $component = [pscustomobject]@{
            Name = 'WinPE-PowerShell-en-US'
            Path = 'PowerShell_en-us.cab'
            PackageNamePattern = '*WinPE-PowerShell-Package*'
            Language = 'en-US'
        }
        $profile = [pscustomobject]@{
            Id = 'test-profile'
            Architecture = 'amd64'
            ImageVersionPrefix = '10.0.26100.'
            OptionalComponents = @($component)
        }

        InModuleScope Recovery.BuildValidation -Parameters @{
            Profile = $profile
        } {
            param($Profile)

            Mock Get-RecoveryBuildValidationPackageMetadata {
                [pscustomobject]@{
                    PackageName = 'Microsoft-Windows-WinPE-PowerShell-Package~31bf3856ad364e35~amd64~fr-FR~10.0.26100.1'
                }
            }
            {
                Test-RecoveryBuildProfilePackages -BuildProfile $Profile
            } | Should -Throw '*language*does not match*'
        }
    }

    It 'rejects preflight package metadata incompatible with the profile version' {
        $component = [pscustomobject]@{
            Name = 'WinPE-PowerShell'
            Path = 'PowerShell.cab'
            PackageNamePattern = '*WinPE-PowerShell-Package*'
            Language = ''
        }
        $profile = [pscustomobject]@{
            Id = 'test-profile'
            Architecture = 'amd64'
            ImageVersionPrefix = '10.0.26100.'
            OptionalComponents = @($component)
        }

        InModuleScope Recovery.BuildValidation -Parameters @{
            Profile = $profile
        } {
            param($Profile)

            Mock Get-RecoveryBuildValidationPackageMetadata {
                [pscustomobject]@{
                    PackageName = 'Microsoft-Windows-WinPE-PowerShell-Package~31bf3856ad364e35~amd64~~10.0.25398.1'
                }
            }
            {
                Test-RecoveryBuildProfilePackages -BuildProfile $Profile
            } | Should -Throw '*incompatible with profile*'
        }
    }

    It 'verifies output and explicit source hashes against provenance' {
        $outputWim = Join-Path $TestDrive 'generated.wim'
        $sourceWim = Join-Path $TestDrive 'operator.wim'
        [System.IO.File]::WriteAllText($outputWim, 'generated image')
        [System.IO.File]::WriteAllText($sourceWim, 'source image')
        $outputHash = (Get-FileHash -LiteralPath $outputWim -Algorithm SHA256).Hash.ToLowerInvariant()
        $sourceHash = (Get-FileHash -LiteralPath $sourceWim -Algorithm SHA256).Hash.ToLowerInvariant()
        $provenancePath = "$outputWim.provenance.json"
        [pscustomobject]@{
            SchemaVersion = '1.0'
            PlanId = [Guid]::NewGuid()
            BuiltAtUtc = [DateTime]::UtcNow.ToString('o')
            ImageIndex = 1
            SourceWim = [pscustomobject]@{
                Path = $sourceWim
                Sha256 = $sourceHash
            }
            OutputWim = [pscustomobject]@{
                Path = $outputWim
                Sha256 = $outputHash
            }
        } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $provenancePath
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationCommand { $false }

        $result = Test-RecoveryBuildArtifact `
            -OutputWim $outputWim `
            -SourceWim $sourceWim

        $result.IsValid | Should -BeTrue
        $result.IsReadOnly | Should -BeTrue
        ($result.Checks |
                Where-Object { $_.Name -eq 'OutputSha256' }).Passed |
            Should -BeTrue
        ($result.Checks |
                Where-Object { $_.Name -eq 'SourceSha256' }).Passed |
            Should -BeTrue
    }

    It 'verifies schema 1.1 build-profile provenance' {
        $outputWim = Join-Path $TestDrive 'profile-output.wim'
        $profilePath = Join-Path $TestDrive 'profile.psd1'
        [System.IO.File]::WriteAllText($outputWim, 'generated image')
        [System.IO.File]::WriteAllText($profilePath, '@{ Id = ''test'' }')
        $outputHash = (Get-FileHash `
            -LiteralPath $outputWim `
            -Algorithm SHA256).Hash.ToLowerInvariant()
        $profileHash = (Get-FileHash `
            -LiteralPath $profilePath `
            -Algorithm SHA256).Hash.ToLowerInvariant()
        [pscustomobject]@{
            SchemaVersion = '1.1'
            PlanId = [Guid]::NewGuid()
            BuiltAtUtc = [DateTime]::UtcNow.ToString('o')
            ImageIndex = 1
            SourceWim = [pscustomobject]@{
                Path = 'source.wim'
                Sha256 = ('a' * 64)
            }
            BuildProfile = [pscustomobject]@{
                Id = 'test-amd64-profile'
                ProfileSha256 = $profileHash
                Architecture = 'amd64'
                AdkVersion = '10.1.26100.2454'
                ImageVersionPrefix = '10.0.26100.'
                Language = 'en-US'
            }
            OutputWim = [pscustomobject]@{
                Path = $outputWim
                Sha256 = $outputHash
            }
        } | ConvertTo-Json -Depth 5 |
            Set-Content -LiteralPath "$outputWim.provenance.json"
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationCommand { $false }

        $result = Test-RecoveryBuildArtifact `
            -OutputWim $outputWim `
            -BuildProfilePath $profilePath

        $result.IsValid | Should -BeTrue
        ($result.Checks | Where-Object {
                $_.Name -eq 'BuildProfileRecord'
            }).Passed | Should -BeTrue
        ($result.Checks | Where-Object {
                $_.Name -eq 'BuildProfileSha256'
            }).Passed | Should -BeTrue

        [System.IO.File]::WriteAllText($profilePath, 'changed')
        $changedResult = Test-RecoveryBuildArtifact `
            -OutputWim $outputWim `
            -BuildProfilePath $profilePath
        $changedResult.IsValid | Should -BeFalse
    }

    It 'verifies schema 1.2 build identity and runtime payload hashes' {
        $outputWim = Join-Path $TestDrive 'identity-output.wim'
        [System.IO.File]::WriteAllText($outputWim, 'generated image')
        $outputHash = (Get-FileHash `
            -LiteralPath $outputWim `
            -Algorithm SHA256).Hash.ToLowerInvariant()
        [pscustomobject]@{
            SchemaVersion = '1.2'
            PlanId = [Guid]::NewGuid()
            BuiltAtUtc = [DateTime]::UtcNow.ToString('o')
            PlatformVersion = '0.1.0'
            GitCommit = ('a' * 40)
            ImageIndex = 1
            SourceWim = [pscustomobject]@{ Sha256 = ('b' * 64) }
            BuildProfile = [pscustomobject]@{
                Id = 'test-amd64-profile'
                ProfileSha256 = ('c' * 64)
                Architecture = 'amd64'
                AdkVersion = '10.1.26100.2454'
                ImageVersionPrefix = '10.0.26100.'
                Language = 'en-US'
            }
            RuntimePayload = @([pscustomobject]@{
                    RelativePath = 'launcher/Start-Recovery.ps1'
                    SizeBytes = 10
                    Sha256 = ('d' * 64)
                })
            OutputWim = [pscustomobject]@{ Sha256 = $outputHash }
        } | ConvertTo-Json -Depth 6 |
            Set-Content -LiteralPath "$outputWim.provenance.json"
        Set-Content `
            -LiteralPath "$outputWim.sha256" `
            -Value ('{0}  {1}' -f `
                $outputHash, `
                [System.IO.Path]::GetFileName($outputWim))
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationCommand { $false }

        $result = Test-RecoveryBuildArtifact -OutputWim $outputWim

        $result.IsValid | Should -BeTrue
        ($result.Checks | Where-Object Name -eq 'BuildIdentity').Passed |
            Should -BeTrue
        ($result.Checks | Where-Object Name -eq 'RuntimePayloadHashes').Passed |
            Should -BeTrue
        ($result.Checks | Where-Object Name -eq 'ChecksumSidecar').Passed |
            Should -BeTrue

        [System.IO.File]::WriteAllText("$outputWim.sha256", 'invalid')
        $invalidChecksum = Test-RecoveryBuildArtifact -OutputWim $outputWim
        $invalidChecksum.IsValid | Should -BeFalse
        ($invalidChecksum.Checks |
                Where-Object Name -eq 'ChecksumSidecar').Passed |
            Should -BeFalse
    }

    It 'requires complete resolved package provenance in schema 1.3' {
        $outputWim = Join-Path $TestDrive 'baseline-output.wim'
        [System.IO.File]::WriteAllText($outputWim, 'generated image')
        $outputHash = (Get-FileHash `
            -LiteralPath $outputWim `
            -Algorithm SHA256).Hash.ToLowerInvariant()
        $names = @(
            'WinPE-WMI'
            'WinPE-WMI-en-US'
            'WinPE-NetFX'
            'WinPE-NetFX-en-US'
            'WinPE-Scripting'
            'WinPE-Scripting-en-US'
            'WinPE-PowerShell'
            'WinPE-PowerShell-en-US'
            'WinPE-DismCmdlets'
            'WinPE-DismCmdlets-en-US'
            'WinPE-StorageWMI'
            'WinPE-StorageWMI-en-US'
        )
        $required = @($names | ForEach-Object {
                $baseName = $_ -replace '-en-US$', ''
                $language = if ($_ -like '*-en-US') { 'en-US' } else { '' }
                [pscustomobject]@{
                    Name = $_
                    PackageIdentity = 'Microsoft-Windows-{0}-Package~31bf3856ad364e35~amd64~{1}~10.0.26100.1' -f `
                        $baseName, $language
                    Version = '10.0.26100.1'
                    Sha256 = ('d' * 64)
                }
            })
        $manifest = [pscustomobject]@{
            SchemaId = 'winpe-recovery.build-provenance'
            SchemaVersion = '1.3'
            PlanId = [Guid]::NewGuid()
            BuiltAtUtc = [DateTime]::UtcNow.ToString('o')
            PlatformVersion = '0.1.0'
            GitCommit = ('a' * 40)
            ImageIndex = 1
            SourceWim = [pscustomobject]@{ Sha256 = ('b' * 64) }
            BuildProfile = [pscustomobject]@{
                Id = 'test-amd64-profile'
                Version = '1.0.0'
                SchemaVersion = '1.1'
                ProfileSha256 = ('c' * 64)
                Architecture = 'amd64'
                AdkVersion = '10.1.26100.2454'
                ImageVersionPrefix = '10.0.26100.'
                Language = 'en-US'
            }
            RuntimePayload = @([pscustomobject]@{
                    RelativePath = 'launcher/Start-Recovery.ps1'
                    SizeBytes = 10
                    Sha256 = ('e' * 64)
                })
            RequiredComponents = $required
            Plugins = @()
            OutputWim = [pscustomobject]@{ Sha256 = $outputHash }
        }
        $manifest | ConvertTo-Json -Depth 8 |
            Set-Content -LiteralPath "$outputWim.provenance.json"
        Set-Content `
            -LiteralPath "$outputWim.sha256" `
            -Value ('{0}  {1}' -f `
                $outputHash, `
                [System.IO.Path]::GetFileName($outputWim))
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationCommand { $false }

        $valid = Test-RecoveryBuildArtifact -OutputWim $outputWim
        $valid.IsValid | Should -BeTrue
        ($valid.Checks | Where-Object Name -eq 'RequiredPowerShellBaseline').Passed |
            Should -BeTrue

        $manifest.RequiredComponents = @($required | Where-Object {
                $_.Name -ne 'WinPE-PowerShell'
            })
        $manifest | ConvertTo-Json -Depth 8 |
            Set-Content -LiteralPath "$outputWim.provenance.json"
        $invalid = Test-RecoveryBuildArtifact -OutputWim $outputWim
        $invalid.IsValid | Should -BeFalse
        ($invalid.Checks | Where-Object Name -eq 'RequiredPowerShellBaseline').Passed |
            Should -BeFalse
    }

    It 'detects a generated WIM changed after provenance was written' {
        $outputWim = Join-Path $TestDrive 'generated.wim'
        [System.IO.File]::WriteAllText($outputWim, 'original')
        $outputHash = (Get-FileHash -LiteralPath $outputWim -Algorithm SHA256).Hash.ToLowerInvariant()
        $provenancePath = "$outputWim.provenance.json"
        [pscustomobject]@{
            SchemaVersion = '1.0'
            PlanId = [Guid]::NewGuid()
            BuiltAtUtc = [DateTime]::UtcNow.ToString('o')
            ImageIndex = 1
            SourceWim = [pscustomobject]@{ Sha256 = ('a' * 64) }
            OutputWim = [pscustomobject]@{ Sha256 = $outputHash }
        } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $provenancePath
        [System.IO.File]::WriteAllText($outputWim, 'tampered')
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationCommand { $false }

        $result = Test-RecoveryBuildArtifact -OutputWim $outputWim

        $result.IsValid | Should -BeFalse
        ($result.Checks |
                Where-Object { $_.Name -eq 'OutputSha256' }).Passed |
            Should -BeFalse
    }

    It 'rejects incomplete provenance even when the output hash matches' {
        $outputWim = Join-Path $TestDrive 'generated.wim'
        [System.IO.File]::WriteAllText($outputWim, 'generated')
        $outputHash = (Get-FileHash -LiteralPath $outputWim -Algorithm SHA256).Hash.ToLowerInvariant()
        [pscustomobject]@{
            SchemaVersion = '1.0'
            ImageIndex = 1
            OutputWim = [pscustomobject]@{ Sha256 = $outputHash }
        } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath "$outputWim.provenance.json"
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationCommand { $false }

        $result = Test-RecoveryBuildArtifact -OutputWim $outputWim

        $result.IsValid | Should -BeFalse
        ($result.Checks |
                Where-Object { $_.Name -eq 'PlanId' }).Passed |
            Should -BeFalse
        ($result.Checks |
                Where-Object { $_.Name -eq 'RecordedSourceSha256' }).Passed |
            Should -BeFalse
    }

    It 'exposes preflight and artifact checks through thin scripts' {
        $missingWim = Join-Path $TestDrive 'not-there.wim'
        $preflightJson = & $preflightScriptPath `
            -SourceWim $missingWim `
            -ImageIndex 1 `
            -AsJson
        $preflight = $preflightJson | ConvertFrom-Json

        $artifactJson = & $artifactScriptPath `
            -OutputWim $missingWim `
            -AsJson
        $artifact = $artifactJson | ConvertFrom-Json

        $preflight.Ready | Should -BeFalse
        $preflight.IsReadOnly | Should -BeTrue
        $artifact.IsValid | Should -BeFalse
        $artifact.IsReadOnly | Should -BeTrue
    }

    It 'keeps the Windows integration harness explicitly marked and confirmed' {
        $content = Get-Content -LiteralPath $integrationScriptPath -Raw

        $content | Should -Match 'WINPE_RECOVERY_DISPOSABLE_BUILD_ROOT'
        $content | Should -Match 'ConfirmIntegrationRun'
        $content | Should -Match 'SourceWim'
        $content | Should -Match 'SourceUnchanged'
        $content | Should -Not -Match '(?im)SourceWim\s*=\s*[''"]?boot\.wim'
        $content | Should -Not -Match '(?i)[XCD]:\\'
    }

    It 'refuses an unmarked integration root before invoking image tools' {
        $integrationRoot = Join-Path $TestDrive 'disposable'
        [void] (New-Item -Path $integrationRoot -ItemType Directory)
        $sourceWim = Join-Path $TestDrive 'user-source.wim'
        [System.IO.File]::WriteAllText($sourceWim, 'source')

        {
            & $integrationScriptPath `
                -SourceWim $sourceWim `
                -ImageIndex 1 `
                -IntegrationRoot $integrationRoot `
                -ConfirmIntegrationRun
        } | Should -Throw '*Integration root is not marked*'
    }

    It 'contains no mutation commands in validation code' {
        $forbidden = @(
            'Add-WindowsPackage'
            'Copy-Item'
            'Dismount-WindowsImage'
            'Export-WindowsImage'
            'Mount-WindowsImage'
            'New-Item'
            'Remove-Item'
            'Set-Content'
        )

        foreach ($path in @(
                $validationModulePath,
                $preflightScriptPath,
                $artifactScriptPath
            )) {
            $tokens = $null
            $parseErrors = $null
            $ast = [Management.Automation.Language.Parser]::ParseFile(
                $path,
                [ref]$tokens,
                [ref]$parseErrors
            )
            $commands = $ast.FindAll(
                {
                    param($node)
                    $node -is [Management.Automation.Language.CommandAst]
                },
                $true
            ) | ForEach-Object { $_.GetCommandName() }

            $parseErrors.Count | Should -Be 0
            foreach ($command in $forbidden) {
                $commands | Should -Not -Contain $command
            }
        }
    }
}
