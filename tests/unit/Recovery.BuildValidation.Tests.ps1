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

        function New-TestAdkQualificationFixture {
            param (
                [Parameter(Mandatory)]
                [string]$FixtureRoot,

                [string]$DetectedAdkVersion = '10.1.26100.2454'
            )

            $winPeRoot = Join-Path `
                $FixtureRoot `
                'Windows Preinstallation Environment'
            $architectureRoot = Join-Path $winPeRoot 'amd64'
            $componentRoot = Join-Path $architectureRoot 'WinPE_OCs'
            $languageRoot = Join-Path $architectureRoot 'en-us'
            foreach ($directory in @(
                    $FixtureRoot,
                    $winPeRoot,
                    $architectureRoot,
                    $componentRoot,
                    $languageRoot
                )) {
                [void][System.IO.Directory]::CreateDirectory($directory)
            }
            $baseWim = Join-Path $languageRoot 'winpe.wim'
            $copype = Join-Path $winPeRoot 'copype.cmd'
            $makeMedia = Join-Path $winPeRoot 'MakeWinPEMedia.cmd'
            foreach ($file in @($baseWim, $copype, $makeMedia)) {
                [System.IO.File]::WriteAllText($file, 'fixture')
            }

            return [pscustomobject]@{
                Discovery = 'Explicit'
                AdkRoot = $FixtureRoot
                DetectedAdkVersion = $DetectedAdkVersion
                WinPERoot = $winPeRoot
                Architecture = 'amd64'
                ArchitectureRoot = $architectureRoot
                Language = 'en-US'
                BaseWim = $baseWim
                OptionalComponentRoot = $componentRoot
                CopypePath = $copype
                MakeWinPEMediaPath = $makeMedia
            }
        }

        function New-TestQualificationProfile {
            param (
                [Parameter(Mandatory)]
                [string]$ComponentRoot,

                [object[]]$OptionalComponents = @()
            )

            return [pscustomobject]@{
                Id = 'winpe-recovery-amd64-26100'
                Architecture = 'amd64'
                AdkVersion = '10.1.26100.2454'
                ImageVersionPrefix = '10.0.26100.'
                Language = 'en-US'
                OptionalComponentRoot = $ComponentRoot
                OptionalComponents = $OptionalComponents
            }
        }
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
            Test-RecoveryBuildValidationPowerShell51 { $true }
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
        ($result.Checks |
                Where-Object Name -eq 'ElevatedAdministrator').Passed |
            Should -BeTrue
        $result.ExecutionContext.AdministratorRole | Should -BeTrue
        ($result.Checks |
                Where-Object Name -eq 'ImageMetadataAvailable').Passed |
            Should -BeTrue
        ($result.Checks |
                Where-Object Name -eq 'ImageIndexExists').Passed |
            Should -BeTrue
        (Get-Content -LiteralPath $userWim -Raw) |
            Should -Be 'user supplied image'
    }

    It 'treats missing optional image properties as distinct from unreadable metadata' {
        $sourceWim = Join-Path $TestDrive 'minimal-metadata.wim'
        [System.IO.File]::WriteAllText($sourceWim, 'source')
        $profile = New-TestQualificationProfile -ComponentRoot $TestDrive

        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationWindows { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationAdministrator { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationPowerShell51 { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationCommand { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Get-RecoveryBuildValidationSourceMetadata {
                [pscustomobject]@{
                    Sha256 = 'source-hash'
                    MetadataAvailable = $true
                    Images = @([pscustomobject]@{
                            ImageIndex = 1
                            ImageName = 'Microsoft Windows PE (amd64)'
                            ImageDescription = 'Microsoft Windows PE (amd64)'
                        })
                }
            }

        $result = Test-RecoveryBuildPrerequisite `
            -SourceWim $sourceWim `
            -ImageIndex 1 `
            -BuildProfile $profile

        ($result.Checks |
                Where-Object Name -eq 'ImageMetadataAvailable').Passed |
            Should -BeTrue
        ($result.Checks |
                Where-Object Name -eq 'ImageIndexExists').Passed |
            Should -BeTrue
        ($result.Checks |
                Where-Object Name -eq 'BuildProfileImageCompatibility').Passed |
            Should -BeFalse
    }

    It 'preserves the provider exception from failed WIM metadata inspection' {
        $sourceWim = Join-Path $TestDrive 'inspection-failure.wim'
        [System.IO.File]::WriteAllText($sourceWim, 'source')
        $technicalDetail = 'System.InvalidOperationException: synthetic DISM failure'

        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationWindows { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationAdministrator { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationPowerShell51 { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationCommand { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Get-RecoveryBuildValidationSourceMetadata {
                [pscustomobject]@{
                    Sha256 = 'source-hash'
                    MetadataAvailable = $false
                    Images = @()
                    InspectionErrors = @([pscustomobject]@{
                            Code = 'Imaging.ProviderFailure'
                            TechnicalDetails = $technicalDetail
                        })
                }
            }

        $result = Test-RecoveryBuildPrerequisite `
            -SourceWim $sourceWim `
            -ImageIndex 1
        $check = $result.Checks |
            Where-Object Name -eq 'ImageMetadataAvailable'

        $check.Passed | Should -BeFalse
        $check.Detail | Should -Match 'synthetic DISM failure'
        $result.SourceMetadata.InspectionErrors[0].TechnicalDetails |
            Should -Be $technicalDetail
    }

    It 'normalizes operation failures to bounded serializable evidence' {
        InModuleScope Recovery.BuildValidation {
            $record = $null
            try { throw [InvalidOperationException]::new('synthetic failure') }
            catch { $record = $_ }

            $evidence = ConvertTo-RecoveryBuildValidationErrorEvidence $record
            $json = $evidence | ConvertTo-Json -Depth 4

            $evidence.ExceptionType | Should -Be 'System.InvalidOperationException'
            $evidence.Message | Should -Be 'synthetic failure'
            $evidence.PSObject.Properties.Name | Should -Not -Contain 'TargetObject'
            $json.Length | Should -BeLessThan 4096
        }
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

    It 'resolves ADK tools from canonical paths when they are absent from PATH' {
        $adkRoot = Join-Path $TestDrive 'ADK'
        [void](New-TestAdkQualificationFixture -FixtureRoot $adkRoot)
        Mock -ModuleName Recovery.BuildValidation `
            Get-RecoveryInstalledAdkVersion { '10.1.26100.2454' }
        $environment = Resolve-RecoveryAdkEnvironment -AdkRoot $adkRoot
        $sourceWim = Join-Path $TestDrive 'source.wim'
        [System.IO.File]::WriteAllText($sourceWim, 'source')
        $profile = New-TestQualificationProfile `
            -ComponentRoot $environment.OptionalComponentRoot

        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationWindows { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationAdministrator { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationPowerShell51 { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationCommand {
                return $Name -notin @('copype.cmd', 'MakeWinPEMedia.cmd')
            }
        Mock -ModuleName Recovery.BuildValidation `
            Get-RecoveryBuildValidationSourceMetadata {
                [pscustomobject]@{
                    Path = $ImagePath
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

        $result = Test-RecoveryBuildPrerequisite `
            -SourceWim $sourceWim `
            -ImageIndex 1 `
            -BuildProfile $profile `
            -AdkEnvironment $environment

        $result.Ready | Should -BeTrue
        ($result.Checks | Where-Object Name -eq 'Tool:copype.cmd').Passed |
            Should -BeTrue
        ($result.Checks |
                Where-Object Name -eq 'BaseWinPEWimReadable').Passed |
            Should -BeTrue
        ($result.Checks |
                Where-Object Name -eq 'Tool:MakeWinPEMedia.cmd').Passed |
            Should -BeTrue
        Should -Invoke -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationCommand `
            -ParameterFilter { $Name -eq 'copype.cmd' } `
            -Times 0
    }

    It 'detects an installed ADK when its uninstall entry omits InstallLocation' {
        InModuleScope Recovery.BuildValidation {
            Mock Test-RecoveryBuildValidationWindows { $true }
            Mock Get-ItemProperty {
                @(
                    [pscustomobject]@{ PSPath = 'unrelated-entry-without-display-name' }
                    [pscustomobject]@{
                        DisplayName = 'Windows Assessment and Deployment Kit'
                        DisplayVersion = '10.1.26100.2454'
                        InstallLocation = ''
                    }
                    [pscustomobject]@{
                        DisplayName = 'Windows Assessment and Deployment Kit Windows Preinstallation Environment Add-ons'
                        DisplayVersion = '10.1.26100.2454'
                        InstallLocation = ''
                    }
                )
            }

            Get-RecoveryInstalledAdkVersion -AdkRoot 'C:\Program Files (x86)\Windows Kits\10\Assessment and Deployment Kit' |
                Should -Be '10.1.26100.2454'
        }
    }

    It 'reports a missing required neutral optional component' {
        $environment = New-TestAdkQualificationFixture `
            -FixtureRoot (Join-Path $TestDrive 'ADK-neutral')
        $missingCab = Join-Path `
            $environment.OptionalComponentRoot `
            'WinPE-PowerShell.cab'
        $profile = New-TestQualificationProfile `
            -ComponentRoot $environment.OptionalComponentRoot `
            -OptionalComponents @([pscustomobject]@{
                    Name = 'WinPE-PowerShell'
                    Path = $missingCab
                })
        $sourceWim = Join-Path $TestDrive 'neutral-source.wim'
        [System.IO.File]::WriteAllText($sourceWim, 'source')

        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationWindows { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationAdministrator { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationPowerShell51 { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationCommand { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Get-RecoveryBuildValidationSourceMetadata {
                [pscustomobject]@{
                    MetadataAvailable = $true
                    Sha256 = 'hash'
                    Images = @([pscustomobject]@{
                            ImageIndex = 1
                            Architecture = 9
                            Version = [Version]'10.0.26100.1'
                            Languages = @('en-US')
                        })
                }
            }
        Mock -ModuleName Recovery.BuildValidation `
            Get-RecoveryBuildValidationPackageMetadata {
                throw 'CAB is missing.'
            }

        $result = Test-RecoveryBuildPrerequisite `
            -SourceWim $sourceWim `
            -ImageIndex 1 `
            -BuildProfile $profile `
            -AdkEnvironment $environment

        $result.Ready | Should -BeFalse
        ($result.Checks |
                Where-Object Name -eq 'OptionalComponent:WinPE-PowerShell').Passed |
            Should -BeFalse
    }

    It 'reports a missing matching en-US component CAB' {
        $environment = New-TestAdkQualificationFixture `
            -FixtureRoot (Join-Path $TestDrive 'ADK-language')
        $missingCab = Join-Path `
            (Join-Path $environment.OptionalComponentRoot 'en-us') `
            'WinPE-PowerShell_en-us.cab'
        $profile = New-TestQualificationProfile `
            -ComponentRoot $environment.OptionalComponentRoot `
            -OptionalComponents @([pscustomobject]@{
                    Name = 'WinPE-PowerShell-en-US'
                    Path = $missingCab
                })
        $sourceWim = Join-Path $TestDrive 'language-source.wim'
        [System.IO.File]::WriteAllText($sourceWim, 'source')

        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationWindows { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationAdministrator { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationPowerShell51 { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationCommand { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Get-RecoveryBuildValidationSourceMetadata {
                [pscustomobject]@{
                    MetadataAvailable = $true
                    Sha256 = 'hash'
                    Images = @([pscustomobject]@{
                            ImageIndex = 1
                            Architecture = 9
                            Version = [Version]'10.0.26100.1'
                            Languages = @('en-US')
                        })
                }
            }
        Mock -ModuleName Recovery.BuildValidation `
            Get-RecoveryBuildValidationPackageMetadata {
                throw 'Language CAB is missing.'
            }

        $result = Test-RecoveryBuildPrerequisite `
            -SourceWim $sourceWim `
            -ImageIndex 1 `
            -BuildProfile $profile `
            -AdkEnvironment $environment

        ($result.Checks | Where-Object {
                $_.Name -eq 'OptionalComponent:WinPE-PowerShell-en-US'
            }).Passed |
            Should -BeFalse
    }

    It 'reports an unreadable base WinPE WIM' {
        $environment = New-TestAdkQualificationFixture `
            -FixtureRoot (Join-Path $TestDrive 'ADK-unreadable')
        $sourceWim = Join-Path $TestDrive 'readable-source.wim'
        [System.IO.File]::WriteAllText($sourceWim, 'source')
        $profile = New-TestQualificationProfile `
            -ComponentRoot $environment.OptionalComponentRoot

        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationWindows { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationAdministrator { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationPowerShell51 { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationCommand { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Get-RecoveryBuildValidationSourceMetadata {
                if ($ImagePath -eq $environment.BaseWim) {
                    throw 'The base WIM could not be read.'
                }
                [pscustomobject]@{
                    MetadataAvailable = $true
                    Sha256 = 'hash'
                    Images = @([pscustomobject]@{
                            ImageIndex = 1
                            Architecture = 9
                            Version = [Version]'10.0.26100.1'
                            Languages = @('en-US')
                        })
                }
            }

        $result = Test-RecoveryBuildPrerequisite `
            -SourceWim $sourceWim `
            -ImageIndex 1 `
            -BuildProfile $profile `
            -AdkEnvironment $environment

        $result.Ready | Should -BeFalse
        ($result.Checks | Where-Object Name -eq 'BaseWinPEWimReadable').Passed |
            Should -BeFalse
    }

    It 'reports a detected ADK version that differs from the pinned profile' {
        $environment = New-TestAdkQualificationFixture `
            -FixtureRoot (Join-Path $TestDrive 'ADK-version') `
            -DetectedAdkVersion '10.1.25398.1'
        $sourceWim = Join-Path $TestDrive 'version-source.wim'
        [System.IO.File]::WriteAllText($sourceWim, 'source')
        $profile = New-TestQualificationProfile `
            -ComponentRoot $environment.OptionalComponentRoot

        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationWindows { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationAdministrator { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationPowerShell51 { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationCommand { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Get-RecoveryBuildValidationSourceMetadata {
                [pscustomobject]@{
                    MetadataAvailable = $true
                    Sha256 = 'hash'
                    Images = @([pscustomobject]@{
                            ImageIndex = 1
                            Architecture = 9
                            Version = [Version]'10.0.26100.1'
                            Languages = @('en-US')
                        })
                }
            }

        $result = Test-RecoveryBuildPrerequisite `
            -SourceWim $sourceWim `
            -ImageIndex 1 `
            -BuildProfile $profile `
            -AdkEnvironment $environment

        $versionCheck = $result.Checks |
            Where-Object Name -eq 'AdkVersionMatchesProfile'
        $versionCheck.Passed | Should -BeFalse
        $versionCheck.Detail | Should -Match '10\.1\.25398\.1'
        $versionCheck.Detail | Should -Match '10\.1\.26100\.2454'
    }

    It 'formats a successful human-readable environment report' {
        $environment = New-TestAdkQualificationFixture `
            -FixtureRoot (Join-Path $TestDrive 'ADK-report')
        $sourceWim = Join-Path $TestDrive 'report-source.wim'
        [System.IO.File]::WriteAllText($sourceWim, 'source')
        $profile = New-TestQualificationProfile `
            -ComponentRoot $environment.OptionalComponentRoot

        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationWindows { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationAdministrator { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationPowerShell51 { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationCommand { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Get-RecoveryBuildValidationSourceMetadata {
                [pscustomobject]@{
                    MetadataAvailable = $true
                    Sha256 = 'hash'
                    Images = @([pscustomobject]@{
                            ImageIndex = 1
                            Architecture = 9
                            Version = [Version]'10.0.26100.1'
                            Languages = @('en-US')
                        })
                }
            }

        $result = Test-RecoveryBuildPrerequisite `
            -SourceWim $sourceWim `
            -ImageIndex 1 `
            -BuildProfile $profile `
            -AdkEnvironment $environment
        $report = Format-RecoveryBuildQualificationReport `
            -InputObject $result

        $result.Ready | Should -BeTrue
        $report | Should -Contain 'Overall: PASS'
        ($report -join [Environment]::NewLine) |
            Should -Match '\[PASS\] Tool:copype\.cmd'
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

    It 'reports mount inspection unavailable when DISM cannot query mounts' {
        Mock -ModuleName Recovery.BuildValidation Get-Command {
            [pscustomobject]@{ Name = 'Get-WindowsImage' }
        } -ParameterFilter { $Name -eq 'Get-WindowsImage' }
        Mock -ModuleName Recovery.BuildValidation Get-RecoveryMountedWindowsImage {
            throw 'The requested operation requires elevation.'
        }

        $result = Test-RecoveryBuildMountState `
            -MountPath (Join-Path $TestDrive 'unavailable-mount')

        $result.InspectionAvailable | Should -BeFalse
        $result.HasAbandonedMount | Should -BeFalse
        $result.Passed | Should -BeTrue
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

    It 'does not report a missing image index when metadata inspection is unavailable' {
        $outputWim = Join-Path $TestDrive 'unavailable-metadata.wim'
        [System.IO.File]::WriteAllText($outputWim, 'generated image')
        $outputHash = (Get-FileHash `
            -LiteralPath $outputWim `
            -Algorithm SHA256).Hash.ToLowerInvariant()
        [pscustomobject]@{
            SchemaVersion = '1.0'
            PlanId = [Guid]::NewGuid()
            BuiltAtUtc = [DateTime]::UtcNow.ToString('o')
            ImageIndex = 1
            SourceWim = [pscustomobject]@{ Sha256 = ('a' * 64) }
            OutputWim = [pscustomobject]@{ Sha256 = $outputHash }
        } | ConvertTo-Json -Depth 5 |
            Set-Content -LiteralPath "$outputWim.provenance.json"
        Mock -ModuleName Recovery.BuildValidation `
            Test-RecoveryBuildValidationCommand { $true }
        Mock -ModuleName Recovery.BuildValidation `
            Get-RecoveryBuildValidationSourceMetadata {
                [pscustomobject]@{
                    MetadataAvailable = $false
                    Images = @()
                    InspectionErrors = @([pscustomobject]@{
                            TechnicalDetails = 'Elevation is required.'
                        })
                }
            }

        $result = Test-RecoveryBuildArtifact -OutputWim $outputWim
        $imageIndexCheck = $result.Checks |
            Where-Object Name -eq 'OutputImageIndex'

        $result.IsValid | Should -BeTrue
        $imageIndexCheck.Passed | Should -BeTrue
        $imageIndexCheck.Required | Should -BeFalse
        $imageIndexCheck.Detail | Should -Match 'inspection was unavailable'
        $imageIndexCheck.Detail | Should -Match 'Elevation is required'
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
        $preflight.SchemaId | Should -Be `
            'winpe-recovery.build-environment-qualification'
        $preflight.SchemaVersion | Should -Be '1.0'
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
