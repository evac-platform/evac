#Requires -Version 5.1

Describe 'Recovery.ImageBuild' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $buildPlanningPath = Join-Path $root 'build/Recovery.BuildPlanning.psd1'
        $imageBuildPath = Join-Path $root 'build/Recovery.ImageBuild.psm1'
    }

    BeforeEach {
        Remove-Module Recovery.ImageBuild -ErrorAction SilentlyContinue
        Remove-Module Recovery.BuildPlanning -ErrorAction SilentlyContinue
        Import-Module $buildPlanningPath -Force
        Import-Module $imageBuildPath -Force

        $platformRoot = Join-Path `
            $TestDrive `
            ('platform-{0}' -f [Guid]::NewGuid())
        [void] (New-Item `
                -Path (Join-Path $platformRoot 'launcher') `
                -ItemType Directory `
                -Force)
        [void] (New-Item `
                -Path (Join-Path $platformRoot 'src/Example') `
                -ItemType Directory `
                -Force)
        $sourceWim = Join-Path $platformRoot 'reference.wim'
        [System.IO.File]::WriteAllText($sourceWim, 'source')
        $plan = New-RecoveryImageBuildPlan `
            -SourceWim $sourceWim `
            -ImageIndex 1 `
            -PlatformRoot $platformRoot
        $plan.ImageIndexValidated = $true
    }

    AfterEach {
        Remove-Module Recovery.ImageBuild -ErrorAction SilentlyContinue
        Remove-Module Recovery.BuildPlanning -ErrorAction SilentlyContinue
    }

    It 'handles native ISO stderr progress and still rejects failure exit codes' -Skip:($env:OS -ne 'Windows_NT') {
        $fixture=Join-Path $TestDrive 'make-media.cmd'
        $candidate=Join-Path $TestDrive 'fixture.iso'
        [IO.File]::WriteAllText($fixture, "@echo off`r`necho 0%% complete 1>&2`r`necho fixture> %3`r`nexit /b 0`r`n")
        InModuleScope Recovery.ImageBuild -Parameters @{Fixture=$fixture;Candidate=$candidate;Root=$TestDrive} {
            param($Fixture,$Candidate,$Root)
            $staging=[pscustomobject]@{MakeWinPEMediaPath=$Fixture;Root=$Root;CandidateIso=$Candidate;OscdImgRoot=$Root}
            $oldPath=$env:Path
            {Invoke-RecoveryMakeWinPEMedia -IsoStaging $staging} | Should -Not -Throw
            $env:Path | Should -Be $oldPath
            [IO.File]::WriteAllText($Fixture, "@echo off`r`necho native failure 1>&2`r`nexit /b 9`r`n")
            {Invoke-RecoveryMakeWinPEMedia -IsoStaging $staging} | Should -Throw '*exit code 9*'
            $env:Path | Should -Be $oldPath
        }
    }
    It 'generates startup content without a fixed drive letter' {
        InModuleScope Recovery.ImageBuild {
            $content = New-RecoveryStartnetContent `
                -PayloadRelativePath 'RecoveryPlatform'

            $content | Should -Match '(?m)^wpeinit\r?$'
            $content | Should -Match '%SystemDrive%\\RecoveryPlatform'
            $content | Should -Not -Match '[Xx]:\\'
            $content | Should -Match 'Start-Recovery\.ps1'
            $content | Should -Match '-NoExit'
            $content | Should -Match '%SystemRoot%\\System32\\WindowsPowerShell\\v1\.0\\powershell\.exe'
            $content | Should -Match '(?m)^set "PATH='
            $content | Should -Match '(?m)^set "PATHEXT='
        }
    }

    It 'validates payload and exact startup content before commit' {
        InModuleScope Recovery.ImageBuild -Parameters @{
            ValidationPlan = $plan
        } {
            param($ValidationPlan)

            [void] (New-Item `
                    -Path (Join-Path $ValidationPlan.MountedPayloadPath 'launcher') `
                    -ItemType Directory `
                    -Force)
            [System.IO.File]::WriteAllText(
                (Join-Path $ValidationPlan.MountedPayloadPath 'launcher/Start-Recovery.ps1'),
                'launcher'
            )
            foreach ($modulePath in @($ValidationPlan.ModulePayloads)) {
                [void] (New-Item `
                        -Path (Join-Path `
                            (Join-Path $ValidationPlan.MountedPayloadPath 'src') `
                            ([System.IO.Path]::GetFileName($modulePath))) `
                        -ItemType Directory `
                        -Force)
            }
            $expected = New-RecoveryStartnetContent `
                -PayloadRelativePath $ValidationPlan.PayloadRelativePath
            Write-RecoveryBuildTextFile `
                -LiteralPath $ValidationPlan.StartnetPath `
                -Content $expected `
                -Encoding ([Text.Encoding]::ASCII)
            Write-RecoveryRuntimeBuildIdentity `
                -Plan $ValidationPlan `
                -BuildTimestampUtc ([DateTime]::UtcNow.ToString('o'))

            {
                Assert-RecoveryMountedImageContent `
                    -Plan $ValidationPlan `
                    -ExpectedStartnetContent $expected
            } | Should -Not -Throw

            [System.IO.File]::WriteAllText(
                $ValidationPlan.StartnetPath,
                'unexpected',
                [Text.Encoding]::ASCII
            )
            {
                Assert-RecoveryMountedImageContent `
                    -Plan $ValidationPlan `
                    -ExpectedStartnetContent $expected
            } | Should -Throw '*does not match the planned content*'
        }
    }

    It 'validates profile package identities before servicing' {
        $profilePlan = [pscustomobject]@{
            BuildProfile = [pscustomobject]@{ Id = 'test-profile' }
            MountPath = Join-Path $TestDrive 'profile-mount'
            OptionalComponents = @(
                [pscustomobject]@{
                    IsProfileComponent = $true
                    ProfileName = 'WinPE-WMI'
                    StagedPath = 'neutral.cab'
                    PackageNamePattern = '*WinPE-WMI-Package*'
                    ExpectedArchitecture = 'amd64'
                    ExpectedLanguage = ''
                    ExpectedVersionPrefix = '10.0.26100.'
                }
                [pscustomobject]@{
                    IsProfileComponent = $true
                    ProfileName = 'WinPE-WMI-en-US'
                    StagedPath = 'language.cab'
                    PackageNamePattern = '*WinPE-WMI-Package*'
                    ExpectedArchitecture = 'amd64'
                    ExpectedLanguage = 'en-US'
                    ExpectedVersionPrefix = '10.0.26100.'
                }
            )
        }

        InModuleScope Recovery.ImageBuild -Parameters @{
            ProfilePlan = $profilePlan
        } {
            param($ProfilePlan)

            Mock Get-RecoveryOptionalComponentMetadata {
                $language = if ($PackagePath -eq 'language.cab') {
                    'en-US'
                }
                else {
                    ''
                }
                [pscustomobject]@{
                    PackageName = 'Microsoft-Windows-WinPE-WMI-Package~31bf3856ad364e35~amd64~{0}~10.0.26100.1' -f $language
                }
            }

            {
                Assert-RecoveryProfileOptionalComponents -Plan $ProfilePlan
            } | Should -Not -Throw
            Should -Invoke Get-RecoveryOptionalComponentMetadata -Times 2
        }
    }

    It 'embeds the full selected WinPE version and source-tree diagnostics' {
        $plan.SourceWim | Add-Member -NotePropertyName Images -Force `
            -NotePropertyValue @([pscustomobject]@{
                    ImageIndex = 1
                    Version = [Version]'10.0.26100.1'
                })
        [void][IO.Directory]::CreateDirectory(
            [IO.Path]::GetDirectoryName($plan.RuntimeBuildIdentityPath)
        )

        InModuleScope Recovery.ImageBuild -Parameters @{ TestPlan = $plan } {
            param($TestPlan)

            Write-RecoveryRuntimeBuildIdentity `
                -Plan $TestPlan `
                -BuildTimestampUtc '2026-09-07T00:00:00.0000000Z'
        }
        $identity = Get-Content -LiteralPath $plan.RuntimeBuildIdentityPath `
            -Raw | ConvertFrom-Json

        $identity.WinPEVersion | Should -Be '10.0.26100.1'
        $identity.WinPEVersion | Should -Not -Match '\.$'
        $identity.SourceTreeStatus.StatusAvailable | Should -BeOfType ([bool])
        $identity.SourceTreeStatus.ChangedPaths.Count | Should -BeLessOrEqual 50
    }

    It 'inspects staged package metadata without opening the mounted WinPE image' {
        InModuleScope Recovery.ImageBuild {
            Mock Invoke-RecoveryElevationBrokerOperation {
                [pscustomobject]@{
                    Output = @(
                        'Package Identity : Microsoft-Windows-WinPE-WMI-Package~31bf3856ad364e35~amd64~~10.0.26100.1'
                    )
                }
            }

            $metadata = Get-RecoveryOptionalComponentMetadata `
                -PackagePath 'staged-component.cab'

            $metadata.PackageName | Should -Match 'WinPE-WMI-Package'
            Should -Invoke Invoke-RecoveryElevationBrokerOperation -Times 1 -ParameterFilter {
                $Operation -eq 'Get-PackageInfo' -and
                    $PackagePath.Count -eq 1 -and
                    $PackagePath[0] -eq 'staged-component.cab'
            }
        }
    }

    It 'waits until a newly mounted image accepts DISM servicing queries' {
        InModuleScope Recovery.ImageBuild {
            $script:servicingReadinessAttempt = 0
            Mock Invoke-RecoveryElevationBrokerOperation {
                $script:servicingReadinessAttempt++
                if ($script:servicingReadinessAttempt -lt 3) {
                    throw 'The parameter is incorrect.'
                }
                [pscustomobject]@{ Output = @() }
            } -ParameterFilter { $Operation -eq 'Get-Packages' }
            Mock Start-Sleep {}
            $mountPath = Join-Path $TestDrive 'mounted-image'
            New-Item -ItemType Directory -Force -Path (Join-Path $mountPath 'Windows\System32') | Out-Null

            {
                Wait-RecoveryMountedImageServicingReady `
                    -MountPath $mountPath `
                    -MaximumAttempts 5 `
                    -RetryDelaySeconds 2
            } | Should -Not -Throw

            Should -Invoke Invoke-RecoveryElevationBrokerOperation -Times 3 -ParameterFilter {
                $Operation -eq 'Get-Packages' -and $MountPath -eq $mountPath
            }
            Should -Invoke Start-Sleep -Times 2 -ParameterFilter {
                $Seconds -eq 2
            }
        }
    }

    It 'preserves the original package-add error when fallback inspection fails' {
        InModuleScope Recovery.ImageBuild {
            Mock Invoke-RecoveryElevationBrokerOperation {
                if ($Operation -eq 'Add-Package') {
                    throw 'original package add failure'
                }
                throw 'secondary inspection failure'
            }

            {
                Invoke-RecoveryAddOptionalComponent `
                    -MountPath 'C:\mounted-image' `
                    -PackagePath 'component.cab' `
                    -ExpectedPackageIdentity 'expected-package'
            } | Should -Throw '*original package add failure*'
        }
    }

    It 'fails clearly when the mounted servicing path is not an image root' {
        InModuleScope Recovery.ImageBuild {
            {
                Wait-RecoveryMountedImageServicingReady -MountPath (Join-Path $TestDrive 'missing-mount')
            } | Should -Throw '*Mounted image path is invalid for DISM servicing*'
        }
    }

    It 'rejects a profile package with the wrong architecture' {
        $profilePlan = [pscustomobject]@{
            BuildProfile = [pscustomobject]@{ Id = 'test-profile' }
            MountPath = Join-Path $TestDrive 'profile-mount'
            OptionalComponents = @([pscustomobject]@{
                    IsProfileComponent = $true
                    ProfileName = 'WinPE-WMI'
                    StagedPath = 'neutral.cab'
                    PackageNamePattern = '*WinPE-WMI-Package*'
                    ExpectedArchitecture = 'amd64'
                    ExpectedLanguage = ''
                    ExpectedVersionPrefix = '10.0.26100.'
                })
        }

        InModuleScope Recovery.ImageBuild -Parameters @{
            ProfilePlan = $profilePlan
        } {
            param($ProfilePlan)

            Mock Get-RecoveryOptionalComponentMetadata {
                [pscustomobject]@{
                    PackageName = 'Microsoft-Windows-WinPE-WMI-Package~31bf3856ad364e35~arm64~~10.0.26100.1'
                }
            }

            {
                Assert-RecoveryProfileOptionalComponents -Plan $ProfilePlan
            } | Should -Throw '*architecture*does not match*'
        }
    }

    It 'detects a required package absent from the mounted image' {
        $profilePlan = [pscustomobject]@{
            BuildProfile = [pscustomobject]@{ Id = 'test-profile' }
            MountPath = Join-Path $TestDrive 'profile-mount'
            OptionalComponents = @([pscustomobject]@{
                    IsProfileComponent = $true
                    ProfileName = 'WinPE-PowerShell'
                    ResolvedPackageIdentity = 'Microsoft-Windows-WinPE-PowerShell-Package~31bf3856ad364e35~amd64~~10.0.26100.1'
                })
        }

        InModuleScope Recovery.ImageBuild -Parameters @{
            ProfilePlan = $profilePlan
        } {
            param($ProfilePlan)

            Mock Get-RecoveryInstalledOptionalComponents {
                [pscustomobject]@{
                    PackageName = 'Microsoft-Windows-WinPE-WMI-Package~31bf3856ad364e35~amd64~~10.0.26100.1'
                    PackageState = 'Installed'
                }
            }

            {
                Assert-RecoveryMountedOptionalComponents -Plan $ProfilePlan
            } | Should -Throw '*WinPE-PowerShell*is not installed*'
        }
    }

    It 'detects a missing offline powershell executable' {
        $runtimePlan = $plan
        $runtimePlan.BuildProfile = [pscustomobject]@{ Id = 'test-profile' }

        InModuleScope Recovery.ImageBuild -Parameters @{
            RuntimePlan = $runtimePlan
        } {
            param($RuntimePlan)

            [void][System.IO.Directory]::CreateDirectory(
                (Join-Path $RuntimePlan.MountedPayloadPath 'launcher')
            )
            [System.IO.File]::WriteAllText(
                (Join-Path $RuntimePlan.MountedPayloadPath 'launcher/Start-Recovery.ps1'),
                'launcher'
            )
            foreach ($modulePath in @($RuntimePlan.ModulePayloads)) {
                [void][System.IO.Directory]::CreateDirectory(
                    (Join-Path `
                        (Join-Path $RuntimePlan.MountedPayloadPath 'src') `
                        ([System.IO.Path]::GetFileName($modulePath)))
                )
            }
            $expected = New-RecoveryStartnetContent `
                -PayloadRelativePath $RuntimePlan.PayloadRelativePath
            Write-RecoveryBuildTextFile `
                -LiteralPath $RuntimePlan.StartnetPath `
                -Content $expected `
                -Encoding ([Text.Encoding]::ASCII)
            [void][System.IO.Directory]::CreateDirectory(
                [System.IO.Path]::GetDirectoryName(
                    $RuntimePlan.RuntimeBuildIdentityPath
                )
            )
            [System.IO.File]::WriteAllText(
                $RuntimePlan.RuntimeBuildIdentityPath,
                '{}'
            )

            {
                Assert-RecoveryMountedImageContent `
                    -Plan $RuntimePlan `
                    -ExpectedStartnetContent $expected
            } | Should -Throw '*powershell.exe*'
        }
    }

    It 'requires a matching plan confirmation token' {
        {
            Invoke-RecoveryImageBuild -Plan $plan -Confirm:$false
        } | Should -Throw '*ConfirmedPlanId must exactly match*'
    }

    It 'supports WhatIf without requiring Windows or creating a workspace' {
        Mock -ModuleName Recovery.ImageBuild `
            -CommandName New-RecoveryBuildWorkspace `
            -MockWith { throw 'Workspace must not be created.' }

        $result = Invoke-RecoveryImageBuild -Plan $plan -WhatIf

        $result.Status | Should -Be 'WhatIf'
        $result.SourceUnchanged | Should -BeTrue
        Should -Invoke -ModuleName Recovery.ImageBuild `
            -CommandName New-RecoveryBuildWorkspace `
            -Times 0
    }

    It 'stages ADK media and boot files for optional ISO generation' {
        $isoPlan = New-RecoveryImageBuildPlan `
            -SourceWim $sourceWim `
            -ImageIndex 1 `
            -PlatformRoot $platformRoot `
            -IncludeIso
        $adkRoot = Join-Path $TestDrive 'adk'
        $architectureRoot = Join-Path $adkRoot 'Windows Preinstallation Environment/amd64'
        $mediaTemplate = Join-Path $architectureRoot 'Media'
        $oscdImgRoot = Join-Path $adkRoot 'Deployment Tools/amd64/Oscdimg'
        [void][IO.Directory]::CreateDirectory($mediaTemplate)
        [void][IO.Directory]::CreateDirectory($oscdImgRoot)
        [void][IO.Directory]::CreateDirectory(
            (Join-Path $isoPlan.MountPath 'Windows/Boot/EFI')
        )
        [void][IO.Directory]::CreateDirectory(
            (Join-Path $isoPlan.MountPath 'Windows/Boot/EFI_EX')
        )
        [IO.File]::WriteAllText((Join-Path $mediaTemplate 'bootmgr'), 'media')
        [IO.File]::WriteAllText(
            (Join-Path $isoPlan.MountPath 'Windows/Boot/EFI/bootmgfw.efi'),
            'boot manager'
        )
        [IO.File]::WriteAllText(
            (Join-Path $isoPlan.MountPath 'Windows/Boot/EFI_EX/bootmgfw_EX.efi'),
            'boot manager ex'
        )
        foreach ($name in @(
                'efisys.bin',
                'efisys_noprompt.bin',
                'efisys_EX.bin',
                'efisys_noprompt_EX.bin',
                'etfsboot.com'
            )) {
            [IO.File]::WriteAllText((Join-Path $oscdImgRoot $name), $name)
        }
        $makeMedia = Join-Path $adkRoot 'Windows Preinstallation Environment/MakeWinPEMedia.cmd'
        [IO.File]::WriteAllText($makeMedia, 'test')
        $adkEnvironment = [pscustomobject]@{
            AdkRoot = $adkRoot
            Architecture = 'amd64'
            ArchitectureRoot = $architectureRoot
            MakeWinPEMediaPath = $makeMedia
        }

        $staging = InModuleScope Recovery.ImageBuild -Parameters @{
            TestPlan = $isoPlan
            TestAdk = $adkEnvironment
        } {
            param($TestPlan, $TestAdk)
            New-RecoveryIsoStaging -Plan $TestPlan -AdkEnvironment $TestAdk
        }

        Test-Path -LiteralPath (Join-Path $staging.MediaRoot 'bootmgr') |
            Should -BeTrue
        Test-Path -LiteralPath (Join-Path $staging.BootBinsRoot 'bootmgfw.efi') |
            Should -BeTrue
        Test-Path -LiteralPath (Join-Path $staging.BootBinsRoot 'efisys.bin') |
            Should -BeTrue
        $staging.CandidateIso | Should -Match 'candidate\.iso$'
    }

    It 'cannot report success without the mandatory PowerShell baseline' {
        {
            Invoke-RecoveryImageBuild `
                -Plan $plan `
                -ConfirmedPlanId $plan.PlanId `
                -Confirm:$false
        } | Should -Throw '*mandatory PowerShell baseline is required*'
    }

    It 'executes only against a staged copy and writes provenance' {
        Mock -ModuleName Recovery.ImageBuild `
            -CommandName Assert-RecoveryPowerShellBaselinePlan {}
        Mock -ModuleName Recovery.ImageBuild `
            -CommandName Test-RecoveryImageBuildWindows `
            -MockWith { $true }
        Mock -ModuleName Recovery.ImageBuild `
            -CommandName Test-RecoveryElevationBrokerAvailable `
            -MockWith { $true }
        Mock -ModuleName Recovery.ImageBuild `
            -CommandName Get-RecoveryBuildSourceMetadata `
            -MockWith {
                [pscustomobject]@{
                    Sha256 = $plan.SourceWim.Sha256
                    MetadataAvailable = $true
                    Images = @([pscustomobject]@{ ImageIndex = 1 })
                }
            }
        Mock -ModuleName Recovery.ImageBuild `
            -CommandName Get-RecoveryBuildFileHash `
            -MockWith {
                return $plan.SourceWim.Sha256
            }
        Mock -ModuleName Recovery.ImageBuild New-RecoveryBuildWorkspace {}
        Mock -ModuleName Recovery.ImageBuild Copy-RecoveryBuildFile {}
        Mock -ModuleName Recovery.ImageBuild Publish-RecoveryBuildFile {}
        Mock -ModuleName Recovery.ImageBuild Publish-RecoveryBuildTextFile {}
        Mock -ModuleName Recovery.ImageBuild Invoke-RecoveryMountStagedImage {}
        Mock -ModuleName Recovery.ImageBuild Copy-RecoveryBuildDirectory {}
        Mock -ModuleName Recovery.ImageBuild Write-RecoveryBuildTextFile {}
        Mock -ModuleName Recovery.ImageBuild Set-RecoveryMountedStartnet {}
        Mock -ModuleName Recovery.ImageBuild Assert-RecoveryMountedImageContent {}
        Mock -ModuleName Recovery.ImageBuild Invoke-RecoveryDismountStagedImage {}
        Mock -ModuleName Recovery.ImageBuild Write-RecoveryBuildProvenance {}
        Mock -ModuleName Recovery.ImageBuild Remove-RecoveryBuildWorkspace {}

        $result = Invoke-RecoveryImageBuild `
            -Plan $plan `
            -ConfirmedPlanId $plan.PlanId `
            -Confirm:$false

        $result.Status | Should -Be 'Completed'
        $result.OutputSha256 | Should -Be $plan.SourceWim.Sha256
        (Get-Content -LiteralPath $sourceWim -Raw) | Should -Be 'source'
        Should -Invoke -ModuleName Recovery.ImageBuild `
            -CommandName Copy-RecoveryBuildFile `
            -ParameterFilter {
                $Source -eq $plan.SourceWim.Path -and
                $Destination -eq $plan.StagedWim -and
                -not $Overwrite
            } `
            -Times 1
        Should -Invoke -ModuleName Recovery.ImageBuild `
            -CommandName Invoke-RecoveryMountStagedImage `
            -ParameterFilter { $Plan.StagedWim -eq $plan.StagedWim } `
            -Times 1
        Should -Invoke -ModuleName Recovery.ImageBuild `
            -CommandName Assert-RecoveryMountedImageContent `
            -Times 1
        Should -Invoke -ModuleName Recovery.ImageBuild `
            -CommandName Invoke-RecoveryDismountStagedImage `
            -ParameterFilter { $Save } `
            -Times 1
        Should -Invoke -ModuleName Recovery.ImageBuild `
            -CommandName Write-RecoveryBuildProvenance `
            -Times 1
        Should -Invoke -ModuleName Recovery.ImageBuild `
            -CommandName Remove-RecoveryBuildWorkspace `
            -Times 1
    }

    It 'publishes optional ISO output from the committed staged WIM' {
        $isoPlan = New-RecoveryImageBuildPlan `
            -SourceWim $sourceWim `
            -ImageIndex 1 `
            -PlatformRoot $platformRoot `
            -IncludeIso
        $isoPlan.ImageIndexValidated = $true
        $isoStaging = [pscustomobject]@{
            Root = Join-Path $isoPlan.WorkRoot 'iso'
            MediaRoot = Join-Path $isoPlan.WorkRoot 'iso/media'
            CandidateIso = Join-Path $isoPlan.WorkRoot 'iso/candidate.iso'
        }

        Mock -ModuleName Recovery.ImageBuild Assert-RecoveryPowerShellBaselinePlan {}
        Mock -ModuleName Recovery.ImageBuild Test-RecoveryImageBuildWindows { $true }
        Mock -ModuleName Recovery.ImageBuild Test-RecoveryElevationBrokerAvailable { $true }
        Mock -ModuleName Recovery.ImageBuild Get-RecoveryBuildSourceMetadata {
            [pscustomobject]@{
                Sha256 = $isoPlan.SourceWim.Sha256
                MetadataAvailable = $true
                Images = @([pscustomobject]@{ ImageIndex = 1 })
            }
        }
        Mock -ModuleName Recovery.ImageBuild Get-RecoveryBuildFileHash {
            $isoPlan.SourceWim.Sha256
        }
        Mock -ModuleName Recovery.ImageBuild New-RecoveryBuildWorkspace {}
        Mock -ModuleName Recovery.ImageBuild Copy-RecoveryBuildFile {}
        Mock -ModuleName Recovery.ImageBuild Publish-RecoveryBuildFile {}
        Mock -ModuleName Recovery.ImageBuild Publish-RecoveryBuildTextFile {}
        Mock -ModuleName Recovery.ImageBuild Invoke-RecoveryMountStagedImage {}
        Mock -ModuleName Recovery.ImageBuild Copy-RecoveryBuildDirectory {}
        Mock -ModuleName Recovery.ImageBuild Write-RecoveryBuildTextFile {}
        Mock -ModuleName Recovery.ImageBuild Set-RecoveryMountedStartnet {}
        Mock -ModuleName Recovery.ImageBuild Assert-RecoveryMountedImageContent {}
        Mock -ModuleName Recovery.ImageBuild New-RecoveryIsoStaging { $isoStaging }
        Mock -ModuleName Recovery.ImageBuild Invoke-RecoveryDismountStagedImage {}
        Mock -ModuleName Recovery.ImageBuild Invoke-RecoveryMakeWinPEMedia {}
        Mock -ModuleName Recovery.ImageBuild Write-RecoveryBuildProvenance {}
        Mock -ModuleName Recovery.ImageBuild Remove-RecoveryBuildWorkspace {}

        $result = Invoke-RecoveryImageBuild `
            -Plan $isoPlan `
            -AdkEnvironment ([pscustomobject]@{ Ready = $true }) `
            -ConfirmedPlanId $isoPlan.PlanId `
            -Confirm:$false

        $result.Status | Should -Be 'Completed'
        $result.OutputIso | Should -Be $isoPlan.OutputIso
        $result.OutputIsoSha256 | Should -Be $isoPlan.SourceWim.Sha256
        Should -Invoke -ModuleName Recovery.ImageBuild `
            -CommandName Copy-RecoveryBuildFile `
            -ParameterFilter {
                $Source -eq $isoPlan.StagedWim -and
                $Destination -eq (Join-Path $isoStaging.MediaRoot 'sources/boot.wim') -and
                $Overwrite
            } `
            -Times 1
        Should -Invoke -ModuleName Recovery.ImageBuild `
            -CommandName Invoke-RecoveryMakeWinPEMedia `
            -Times 1
        Should -Invoke -ModuleName Recovery.ImageBuild `
            -CommandName Publish-RecoveryBuildFile `
            -ParameterFilter {
                $Source -eq $isoStaging.CandidateIso -and
                $Destination -eq $isoPlan.OutputIso
            } `
            -Times 1
    }

    It 'stages and verifies optional components before servicing the image' {
        $componentPath = Join-Path $platformRoot 'WinPE-WMI.cab'
        [System.IO.File]::WriteAllText($componentPath, 'component')
        $componentPlan = New-RecoveryImageBuildPlan `
            -SourceWim $sourceWim `
            -ImageIndex 1 `
            -PlatformRoot $platformRoot `
            -OptionalComponentPath $componentPath
        $componentPlan.ImageIndexValidated = $true
        $component = $componentPlan.OptionalComponents[0]

        Mock -ModuleName Recovery.ImageBuild Assert-RecoveryPowerShellBaselinePlan {}
        Mock -ModuleName Recovery.ImageBuild Test-RecoveryImageBuildWindows { $true }
        Mock -ModuleName Recovery.ImageBuild Test-RecoveryElevationBrokerAvailable { $true }
        Mock -ModuleName Recovery.ImageBuild Get-RecoveryBuildSourceMetadata {
            [pscustomobject]@{
                Sha256 = $componentPlan.SourceWim.Sha256
                MetadataAvailable = $true
                Images = @([pscustomobject]@{ ImageIndex = 1 })
            }
        }
        Mock -ModuleName Recovery.ImageBuild Get-RecoveryBuildFileHash {
            if ($LiteralPath -eq $component.Path -or
                    $LiteralPath -eq $component.StagedPath) {
                return $component.Sha256
            }
            return $componentPlan.SourceWim.Sha256
        }
        Mock -ModuleName Recovery.ImageBuild New-RecoveryBuildWorkspace {}
        Mock -ModuleName Recovery.ImageBuild Copy-RecoveryBuildFile {}
        Mock -ModuleName Recovery.ImageBuild Publish-RecoveryBuildFile {}
        Mock -ModuleName Recovery.ImageBuild Publish-RecoveryBuildTextFile {}
        Mock -ModuleName Recovery.ImageBuild Invoke-RecoveryMountStagedImage {}
        Mock -ModuleName Recovery.ImageBuild Wait-RecoveryMountedImageServicingReady {}
        Mock -ModuleName Recovery.ImageBuild Invoke-RecoveryAddOptionalComponent {}
        Mock -ModuleName Recovery.ImageBuild Copy-RecoveryBuildDirectory {}
        Mock -ModuleName Recovery.ImageBuild Write-RecoveryBuildTextFile {}
        Mock -ModuleName Recovery.ImageBuild Set-RecoveryMountedStartnet {}
        Mock -ModuleName Recovery.ImageBuild Assert-RecoveryMountedImageContent {}
        Mock -ModuleName Recovery.ImageBuild Invoke-RecoveryDismountStagedImage {}
        Mock -ModuleName Recovery.ImageBuild Write-RecoveryBuildProvenance {}
        Mock -ModuleName Recovery.ImageBuild Remove-RecoveryBuildWorkspace {}

        $result = Invoke-RecoveryImageBuild `
            -Plan $componentPlan `
            -ConfirmedPlanId $componentPlan.PlanId `
            -Confirm:$false

        $result.Status | Should -Be 'Completed'
        Should -Invoke -ModuleName Recovery.ImageBuild `
            -CommandName Copy-RecoveryBuildFile `
            -ParameterFilter {
                $Source -eq $component.Path -and
                $Destination -eq $component.StagedPath
            } `
            -Times 1
        Should -Invoke -ModuleName Recovery.ImageBuild `
            -CommandName Invoke-RecoveryAddOptionalComponent `
            -ParameterFilter {
                $PackagePath -eq $component.StagedPath
            } `
            -Times 1
        Should -Invoke -ModuleName Recovery.ImageBuild `
            -CommandName Wait-RecoveryMountedImageServicingReady `
            -ParameterFilter { $MountPath -eq $componentPlan.MountPath } `
            -Times 1
    }

    It 'discards a mounted image and cleans its marked workspace on failure' {
        Mock -ModuleName Recovery.ImageBuild Assert-RecoveryPowerShellBaselinePlan {}
        Mock -ModuleName Recovery.ImageBuild Test-RecoveryImageBuildWindows { $true }
        Mock -ModuleName Recovery.ImageBuild Test-RecoveryElevationBrokerAvailable { $true }
        Mock -ModuleName Recovery.ImageBuild Get-RecoveryBuildSourceMetadata {
            [pscustomobject]@{
                Sha256 = $plan.SourceWim.Sha256
                MetadataAvailable = $true
                Images = @([pscustomobject]@{ ImageIndex = 1 })
            }
        }
        Mock -ModuleName Recovery.ImageBuild Get-RecoveryBuildFileHash {
            $plan.SourceWim.Sha256
        }
        Mock -ModuleName Recovery.ImageBuild New-RecoveryBuildWorkspace {}
        Mock -ModuleName Recovery.ImageBuild Copy-RecoveryBuildFile {}
        Mock -ModuleName Recovery.ImageBuild Invoke-RecoveryMountStagedImage {}
        Mock -ModuleName Recovery.ImageBuild Copy-RecoveryBuildDirectory {
            throw 'Payload copy failed.'
        }
        Mock -ModuleName Recovery.ImageBuild Invoke-RecoveryDismountStagedImage {}
        Mock -ModuleName Recovery.ImageBuild Remove-RecoveryBuildWorkspace {}

        {
            Invoke-RecoveryImageBuild `
                -Plan $plan `
                -ConfirmedPlanId $plan.PlanId `
                -Confirm:$false
        } | Should -Throw '*Payload copy failed*'

        Should -Invoke -ModuleName Recovery.ImageBuild `
            -CommandName Invoke-RecoveryDismountStagedImage `
            -ParameterFilter { -not $Save } `
            -Times 1
        Should -Invoke -ModuleName Recovery.ImageBuild `
            -CommandName Remove-RecoveryBuildWorkspace `
            -Times 1
    }

    It 'preserves the workspace if discard cleanup fails' {
        Mock -ModuleName Recovery.ImageBuild Assert-RecoveryPowerShellBaselinePlan {}
        Mock -ModuleName Recovery.ImageBuild Test-RecoveryImageBuildWindows { $true }
        Mock -ModuleName Recovery.ImageBuild Test-RecoveryElevationBrokerAvailable { $true }
        Mock -ModuleName Recovery.ImageBuild Get-RecoveryBuildSourceMetadata {
            [pscustomobject]@{
                Sha256 = $plan.SourceWim.Sha256
                MetadataAvailable = $true
                Images = @([pscustomobject]@{ ImageIndex = 1 })
            }
        }
        Mock -ModuleName Recovery.ImageBuild Get-RecoveryBuildFileHash {
            $plan.SourceWim.Sha256
        }
        Mock -ModuleName Recovery.ImageBuild New-RecoveryBuildWorkspace {}
        Mock -ModuleName Recovery.ImageBuild Copy-RecoveryBuildFile {}
        Mock -ModuleName Recovery.ImageBuild Invoke-RecoveryMountStagedImage {}
        Mock -ModuleName Recovery.ImageBuild Copy-RecoveryBuildDirectory {
            throw 'Payload copy failed.'
        }
        Mock -ModuleName Recovery.ImageBuild Invoke-RecoveryDismountStagedImage {
            throw 'Discard failed.'
        }
        Mock -ModuleName Recovery.ImageBuild Remove-RecoveryBuildWorkspace {}

        {
            Invoke-RecoveryImageBuild `
                -Plan $plan `
                -ConfirmedPlanId $plan.PlanId `
                -Confirm:$false
        } | Should -Throw '*workspace was preserved*'

        Should -Invoke -ModuleName Recovery.ImageBuild `
            -CommandName Remove-RecoveryBuildWorkspace `
            -Times 0
    }

    It 'rejects source changes before creating a workspace' {
        Mock -ModuleName Recovery.ImageBuild Assert-RecoveryPowerShellBaselinePlan {}
        Mock -ModuleName Recovery.ImageBuild Test-RecoveryImageBuildWindows { $true }
        Mock -ModuleName Recovery.ImageBuild Test-RecoveryElevationBrokerAvailable { $true }
        Mock -ModuleName Recovery.ImageBuild Get-RecoveryBuildSourceMetadata {
            [pscustomobject]@{
                Sha256 = 'changed'
                MetadataAvailable = $true
                Images = @([pscustomobject]@{ ImageIndex = 1 })
            }
        }
        Mock -ModuleName Recovery.ImageBuild New-RecoveryBuildWorkspace {}

        {
            Invoke-RecoveryImageBuild `
                -Plan $plan `
                -ConfirmedPlanId $plan.PlanId `
                -Confirm:$false
        } | Should -Throw '*SHA-256 changed*'

        Should -Invoke -ModuleName Recovery.ImageBuild `
            -CommandName New-RecoveryBuildWorkspace `
            -Times 0
    }

    It 'refuses to replace an existing output without explicit permission' {
        [void] (New-Item `
                -Path (Split-Path -Parent $plan.OutputWim) `
                -ItemType Directory `
                -Force)
        [System.IO.File]::WriteAllText($plan.OutputWim, 'existing')
        Mock -ModuleName Recovery.ImageBuild Assert-RecoveryPowerShellBaselinePlan {}
        Mock -ModuleName Recovery.ImageBuild Test-RecoveryImageBuildWindows { $true }
        Mock -ModuleName Recovery.ImageBuild Test-RecoveryElevationBrokerAvailable { $true }
        Mock -ModuleName Recovery.ImageBuild Get-RecoveryBuildSourceMetadata {
            [pscustomobject]@{
                Sha256 = $plan.SourceWim.Sha256
                MetadataAvailable = $true
                Images = @([pscustomobject]@{ ImageIndex = 1 })
            }
        }
        Mock -ModuleName Recovery.ImageBuild New-RecoveryBuildWorkspace {}

        {
            Invoke-RecoveryImageBuild `
                -Plan $plan `
                -ConfirmedPlanId $plan.PlanId `
                -Confirm:$false
        } | Should -Throw '*AllowOutputReplacement is required*'

        (Get-Content -LiteralPath $plan.OutputWim -Raw) |
            Should -Be 'existing'
        Should -Invoke -ModuleName Recovery.ImageBuild `
            -CommandName New-RecoveryBuildWorkspace `
            -Times 0
    }

    It 'publishes a verified file by adjacent atomic rename' {
        $source = Join-Path $TestDrive 'publish-source.wim'
        $destination = Join-Path $TestDrive 'output/published.wim'
        [System.IO.File]::WriteAllText($source, 'published content')
        $expected = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash.ToLowerInvariant()

        InModuleScope Recovery.ImageBuild -Parameters @{
            SourcePath = $source
            DestinationPath = $destination
            ExpectedHash = $expected
        } {
            param($SourcePath, $DestinationPath, $ExpectedHash)

            Publish-RecoveryBuildFile `
                -Source $SourcePath `
                -Destination $DestinationPath `
                -ExpectedSha256 $ExpectedHash
        }

        (Get-Content -LiteralPath $destination -Raw) | Should -Be 'published content'
        @(Get-ChildItem -LiteralPath (Split-Path -Parent $destination) `
                -Filter '*.publishing').Count | Should -Be 0
    }

    It 'atomically replaces an existing verified file on Windows PowerShell 5.1' {
        $source = Join-Path $TestDrive 'replacement-source.wim'
        $destination = Join-Path $TestDrive 'replacement-output/published.wim'
        [void] (New-Item `
                -Path (Split-Path -Parent $destination) `
                -ItemType Directory `
                -Force)
        [System.IO.File]::WriteAllText($source, 'replacement content')
        [System.IO.File]::WriteAllText($destination, 'previous content')
        $expected = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash.ToLowerInvariant()

        InModuleScope Recovery.ImageBuild -Parameters @{
            SourcePath = $source
            DestinationPath = $destination
            ExpectedHash = $expected
        } {
            param($SourcePath, $DestinationPath, $ExpectedHash)

            Publish-RecoveryBuildFile `
                -Source $SourcePath `
                -Destination $DestinationPath `
                -ExpectedSha256 $ExpectedHash `
                -AllowReplacement
        }

        (Get-Content -LiteralPath $destination -Raw) | Should -Be 'replacement content'
        @(Get-ChildItem -LiteralPath (Split-Path -Parent $destination) `
                -Filter '*.publishing').Count | Should -Be 0
        @(Get-ChildItem -LiteralPath (Split-Path -Parent $destination) `
                -Filter '*.replaced').Count | Should -Be 0
    }

    It 'does not publish a copy with an unexpected hash' {
        $source = Join-Path $TestDrive 'bad-publish-source.wim'
        $destination = Join-Path $TestDrive 'bad-output/published.wim'
        [System.IO.File]::WriteAllText($source, 'content')

        InModuleScope Recovery.ImageBuild -Parameters @{
            SourcePath = $source
            DestinationPath = $destination
        } {
            param($SourcePath, $DestinationPath)

            {
                Publish-RecoveryBuildFile `
                    -Source $SourcePath `
                    -Destination $DestinationPath `
                    -ExpectedSha256 ('0' * 64)
            } | Should -Throw '*does not match*'
        }

        Test-Path -LiteralPath $destination | Should -BeFalse
    }

    It 'removes only a workspace carrying its matching plan marker' {
        InModuleScope Recovery.ImageBuild -Parameters @{
            WorkspaceRoot = (Join-Path $TestDrive 'marked-workspace')
        } {
            param($WorkspaceRoot)

            $workspacePlan = [pscustomobject]@{
                PlanId = [Guid]::NewGuid()
                WorkRoot = $WorkspaceRoot
                StagedWim = Join-Path $WorkspaceRoot 'staging/working.wim'
                MountPath = Join-Path $WorkspaceRoot 'mount'
            }

            New-RecoveryBuildWorkspace -Plan $workspacePlan
            Test-Path -LiteralPath $WorkspaceRoot | Should -BeTrue
            Remove-RecoveryBuildWorkspace -Plan $workspacePlan
            Test-Path -LiteralPath $WorkspaceRoot | Should -BeFalse
        }
    }

    It 'refuses to remove an unmarked directory' {
        InModuleScope Recovery.ImageBuild -Parameters @{
            WorkspaceRoot = (Join-Path $TestDrive 'unmarked-workspace')
        } {
            param($WorkspaceRoot)

            [void] (New-Item -Path $WorkspaceRoot -ItemType Directory -Force)
            $workspacePlan = [pscustomobject]@{
                PlanId = [Guid]::NewGuid()
                WorkRoot = $WorkspaceRoot
            }

            {
                Remove-RecoveryBuildWorkspace -Plan $workspacePlan
            } | Should -Throw '*Refusing to remove unmarked build workspace*'
            Test-Path -LiteralPath $WorkspaceRoot | Should -BeTrue
        }
    }
}
