#Requires -Version 5.1
BeforeDiscovery { Import-Module (Join-Path $PSScriptRoot '../../build/Scout.AdkSetup.psm1') -Force }

Describe 'Microsoft ADK prerequisite setup' {
    InModuleScope Scout.AdkSetup {
        BeforeAll {
            function New-Status([bool]$Tools = $false, [bool]$WinPE = $false) {
                [pscustomobject]@{ AdkRoot = (Join-Path $TestDrive 'Assessment and Deployment Kit'); DeploymentToolsFound = $Tools; WinPeAddonFound = $WinPE; Ready = $Tools -and $WinPE }
            }
        }

        It 'replaces progress snapshots without leaving partial files or inventing percentages' {
            $folder=Join-Path $TestDrive 'progress'
            Write-ScoutSetupProgress $folder 'Downloading ADK' 'Getting Microsoft setup.'
            Write-ScoutSetupProgress $folder 'Installing WinPE' 'Please wait.'
            $progress=Get-Content (Join-Path $folder 'progress.json') -Raw|ConvertFrom-Json
            $progress.Stage|Should -Be 'Installing WinPE'
            $progress.State|Should -Be 'Running'
            @($progress.PSObject.Properties.Name)|Should -Not -Contain 'Percent'
            @(Get-ChildItem $folder -Filter '*.tmp').Count|Should -Be 0
        }

        It 'passes the Windows Kits root to Microsoft instead of nesting another ADK directory' {
            Get-ScoutAdkKitRoot -AdkRoot (Join-Path $TestDrive 'Assessment and Deployment Kit') | Should -Be $TestDrive
            { Get-ScoutAdkKitRoot -AdkRoot (Join-Path $TestDrive 'unexpected') } | Should -Throw '*manual setup*'
        }

        It 'selects only the required components, with Deployment Tools before WinPE' {
            $plan = @(Get-ScoutAdkSetupPlan -Status (New-Status))
            $plan.Count | Should -Be 2
            $plan[0].Kind | Should -Be 'Adk'
            $plan[1].Kind | Should -Be 'WinPEAddon'
            @(Get-ScoutAdkSetupPlan -Status (New-Status $true $true)).Count | Should -Be 0
            Mock Test-Path { $true }
            Mock Get-Item { [pscustomobject]@{ VersionInfo = [pscustomobject]@{ FileVersion = '10.0.26100.8972' } } }
            $plan = @(Get-ScoutAdkSetupPlan -Status (New-Status $true $false))
            $plan.Count | Should -Be 1
            $plan[0].Kind | Should -Be 'WinPEAddon'
        }

        It 'does not mix an unsupported existing ADK with the automatic WinPE package' {
            Mock Test-Path { $true }
            Mock Get-Item { [pscustomobject]@{ VersionInfo = [pscustomobject]@{ FileVersion = '10.0.22621.1' } } }
            { Get-ScoutAdkSetupPlan -Status (New-Status $true $false) } | Should -Throw '*different ADK version*'
            { Get-ScoutAdkSetupPlan -Status (New-Status $false $true) } | Should -Throw '*without Deployment Tools*'
            Mock Test-Path { $false }
            { Get-ScoutAdkSetupPlan -Status (New-Status $true $false) } | Should -Throw '*incomplete*'
        }

        It 'requires the pinned hash and Microsoft signature before trusting a download' {
            $package = @(Get-ScoutAdkSetupCatalog)[0]
            Mock Get-FileHash { [pscustomobject]@{ Hash = 'bad' } }
            { Test-ScoutAdkSetupPackage -Path 'adksetup.exe' -Package $package } | Should -Throw '*SHA-256*'
            Mock Get-FileHash { [pscustomobject]@{ Hash = 'ac6a930fdb5c2980ba5fefe606d47edaafcf5f647b4337411500d158ea77300f' } }
            Mock Get-ScoutInstallerFact { [pscustomobject]@{ FileName = 'adksetup.exe'; SignatureStatus = 'NotSigned'; SignerSubject = ''; FileVersion = '10.1.26100.9457' } }
            { Test-ScoutAdkSetupPackage -Path 'adksetup.exe' -Package $package } | Should -Throw '*signature*'
            Mock Get-ScoutInstallerFact { [pscustomobject]@{ FileName = 'adksetup.exe'; SignatureStatus = 'Valid'; SignerSubject = 'CN=Microsoft Corporation, O=Microsoft Corporation'; FileVersion = '10.1.26100.9457' } }
            { Test-ScoutAdkSetupPackage -Path 'adksetup.exe' -Package $package } | Should -Not -Throw
        }

        It 'downloads from Microsoft, reads the license and never starts installation while preparing' {
            Mock Invoke-WebRequest { Set-Content -LiteralPath $OutFile -Value 'signed setup fixture' }
            Mock Export-ScoutAdkSetupLicense { Join-Path $Folder 'u5' }
            Mock Start-Process { throw 'Preparation must not install.' }
            $prepared = Save-ScoutAdkSetupPackages -Status (New-Status) -SessionRoot (Join-Path $TestDrive 'prepare')
            $prepared.Packages.Count | Should -Be 2
            Should -Invoke Invoke-WebRequest -Times 2 -Exactly -ParameterFilter { $Uri -like 'https://download.microsoft.com/download/*' }
            Should -Invoke Start-Process -Times 0 -Exactly
        }

        Context 'installation after explicit license acceptance' {
            BeforeEach {
                $script:toolsInstalled = $false
                $script:peInstalled = $false
                $script:exitCode = 0
                $script:launched = New-Object 'System.Collections.Generic.List[string]'
                $session = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
                $adkRoot = Join-Path $TestDrive 'Assessment and Deployment Kit'
                foreach ($package in @(Get-ScoutAdkSetupCatalog)) {
                    $folder = Join-Path $session $package.Kind
                    [void](New-Item -ItemType Directory -Path $folder -Force)
                    Set-Content -LiteralPath (Join-Path $folder $package.FileName) -Value 'setup fixture'
                }
                Mock Test-ScoutAdkSetupPackage { }
                Mock Get-ScoutInstalledAdkBundle { @() }
                Mock Get-ScoutAdkPrerequisiteStatus { New-Status $script:toolsInstalled $script:peInstalled }
                Mock Start-Process {
                    $script:launched.Add([IO.Path]::GetFileName($FilePath))
                    if ($script:exitCode -eq 0) {
                        if ($FilePath -like '*adkwinpesetup.exe') { $script:peInstalled = $true }
                        else { $script:toolsInstalled = $true }
                    }
                    $p = [pscustomobject]@{ ExitCode = $script:exitCode }
                    $p | Add-Member ScriptMethod Dispose { }
                    $p
                }
            }

            It 'does nothing until licenses are explicitly accepted' {
                { Invoke-ScoutAdkSetupInstall -SessionRoot $session -AdkRoot $adkRoot } | Should -Throw '*Accept*license*'
                Should -Invoke Start-Process -Times 0 -Exactly
            }

            It 'installs the two exact features in order with telemetry off and no automatic restart' {
                $result = Invoke-ScoutAdkSetupInstall -SessionRoot $session -AdkRoot $adkRoot -LicensesAccepted
                $result.Ready | Should -BeTrue
                $script:launched[0] | Should -Be 'adksetup.exe'
                $script:launched[1] | Should -Be 'adkwinpesetup.exe'
                Should -Invoke Start-Process -Times 2 -Exactly -ParameterFilter { $ArgumentList -like '*/quiet /norestart /ceip off*' -and $ArgumentList -like '*/installpath*' -and $Wait -and $PassThru }
                Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { $ArgumentList -like '*/features OptionId.DeploymentTools*' }
                Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { $ArgumentList -like '*/features OptionId.WindowsPreinstallationEnvironment*' }
            }

            It 'stops on cancellation or failure without starting WinPE' {
                $script:exitCode = 1602
                { Invoke-ScoutAdkSetupInstall -SessionRoot $session -AdkRoot $adkRoot -LicensesAccepted } | Should -Throw '*1602*'
                $script:launched.Count | Should -Be 1
                $script:peInstalled | Should -BeFalse
            }

            It 'reports a required restart and does not start another installer' {
                $script:exitCode = 3010
                $result = Invoke-ScoutAdkSetupInstall -SessionRoot $session -AdkRoot $adkRoot -LicensesAccepted
                $result.RestartRequired | Should -BeTrue
                $result.Ready | Should -BeFalse
                $script:launched.Count | Should -Be 1
            }

            It 'does not report success if the prerequisites are still missing' {
                Mock Start-Process { $p = [pscustomobject]@{ ExitCode = 0 }; $p | Add-Member ScriptMethod Dispose { }; $p }
                { Invoke-ScoutAdkSetupInstall -SessionRoot $session -AdkRoot $adkRoot -LicensesAccepted } | Should -Throw '*Deployment Tools did not finish*'
                Should -Invoke Start-Process -Times 1 -Exactly
            }
        }

        Context 'ADK version detection' {
            It 'classifies missing, matching and different installed versions' {
                Mock Get-ScoutInstalledAdkBundle { @() }
                (Get-ScoutAdkVersionState).State | Should -Be 'NotInstalled'
                Mock Get-ScoutInstalledAdkBundle {
                    @([pscustomobject]@{ Kind = 'Adk'; Version = '10.1.26100.9457'; SetupPath = 'a' },
                      [pscustomobject]@{ Kind = 'WinPEAddon'; Version = '10.1.26100.9457'; SetupPath = 'b' })
                }
                (Get-ScoutAdkVersionState).State | Should -Be 'Current'
                Mock Get-ScoutInstalledAdkBundle {
                    @([pscustomobject]@{ Kind = 'Adk'; Version = '10.1.26100.2454'; SetupPath = 'a' },
                      [pscustomobject]@{ Kind = 'WinPEAddon'; Version = '10.1.26100.9457'; SetupPath = 'b' })
                }
                $state = Get-ScoutAdkVersionState
                $state.State | Should -Be 'Mismatch'
                $state.InstalledVersion | Should -Be '10.1.26100.2454'
                $state.SupportedVersion | Should -Be '10.1.26100.9457'
            }

            It 'plans both packages when replacing, even if everything is installed' {
                @(Get-ScoutAdkSetupPlan -Status (New-Status $true $true) -ReplaceExisting).Count | Should -Be 2
            }

            It 'refuses to mix a missing half with a different installed ADK version' {
                Mock Get-ScoutInstalledAdkBundle { @([pscustomobject]@{ Kind = 'Adk'; Version = '10.1.26100.2454'; SetupPath = 'a' }) }
                Mock Get-ScoutAdkPrerequisiteStatus { New-Status $true $false }
                Mock Test-Path { $true }
                Mock Get-Item { [pscustomobject]@{ VersionInfo = [pscustomobject]@{ FileVersion = '10.0.26100.2454' } } }
                Mock Start-Process { throw 'Must not install.' }
                { Invoke-ScoutAdkSetupInstall -SessionRoot $TestDrive -AdkRoot (Join-Path $TestDrive 'Assessment and Deployment Kit') -LicensesAccepted } | Should -Throw '*replace the existing ADK*'
                Should -Invoke Start-Process -Times 0 -Exactly
            }
        }

        Context 'replacing an existing ADK' {
            BeforeAll {
                # Get-AuthenticodeSignature exists only on Windows; CI also runs on Linux.
                $script:stubbedSignature = $false
                if (-not (Get-Command Get-AuthenticodeSignature -ErrorAction SilentlyContinue)) {
                    function global:Get-AuthenticodeSignature { param($LiteralPath) }
                    $script:stubbedSignature = $true
                }
            }
            AfterAll {
                if ($script:stubbedSignature) { Remove-Item Function:\Get-AuthenticodeSignature -ErrorAction SilentlyContinue }
            }
            BeforeEach {
                $script:installed = $true
                $script:launched = New-Object 'System.Collections.Generic.List[string]'
                $script:exitCodes = @{}
                $script:newTools = $false; $script:newPe = $false
                $session = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
                $adkRoot = Join-Path $TestDrive 'Assessment and Deployment Kit'
                foreach ($package in @(Get-ScoutAdkSetupCatalog)) {
                    $folder = Join-Path $session $package.Kind
                    [void](New-Item -ItemType Directory -Path $folder -Force)
                    Set-Content -LiteralPath (Join-Path $folder $package.FileName) -Value 'setup fixture'
                }
                $script:oldAdk = Join-Path $TestDrive 'cache-adksetup.exe'
                $script:oldPe = Join-Path $TestDrive 'cache-adkwinpesetup.exe'
                Set-Content -LiteralPath $script:oldAdk -Value 'old'
                Set-Content -LiteralPath $script:oldPe -Value 'old'
                Mock Test-ScoutAdkSetupPackage { }
                Mock Get-ScoutInstalledAdkBundle {
                    if ($script:installed) {
                        @([pscustomobject]@{ Kind = 'Adk'; Version = '10.1.26100.2454'; SetupPath = $script:oldAdk },
                          [pscustomobject]@{ Kind = 'WinPEAddon'; Version = '10.1.26100.2454'; SetupPath = $script:oldPe })
                    }
                }
                Mock Get-AuthenticodeSignature {
                    [pscustomobject]@{ Status = 'Valid'; SignerCertificate = [pscustomobject]@{ Subject = 'CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond' } }
                }
                Mock Get-ScoutAdkPrerequisiteStatus { New-Status $script:newTools $script:newPe }
                Mock Start-Process {
                    $name = [IO.Path]::GetFileName($FilePath)
                    $script:launched.Add($name + ' ' + ($ArgumentList -replace '"', ''))
                    $code = if ($script:exitCodes.ContainsKey($name)) { $script:exitCodes[$name] } else { 0 }
                    if ($code -eq 0 -or $code -eq 1605) {
                        if ($ArgumentList -like '*/uninstall*') { if ($name -eq 'cache-adksetup.exe') { $script:installed = $false } }
                        elseif ($name -eq 'adkwinpesetup.exe') { $script:newPe = $true }
                        else { $script:newTools = $true }
                    }
                    $p = [pscustomobject]@{ ExitCode = $code }
                    $p | Add-Member ScriptMethod Dispose { }
                    $p
                }
            }

            It 'uninstalls the add-on, then the ADK, before installing the new versions' {
                $result = Invoke-ScoutAdkSetupInstall -SessionRoot $session -AdkRoot $adkRoot -LicensesAccepted -ReplaceExisting
                $result.Ready | Should -BeTrue
                $script:launched.Count | Should -Be 4
                $script:launched[0] | Should -BeLike 'cache-adkwinpesetup.exe /uninstall /quiet /norestart*'
                $script:launched[1] | Should -BeLike 'cache-adksetup.exe /uninstall /quiet /norestart*'
                $script:launched[2] | Should -BeLike 'adksetup.exe /quiet*OptionId.DeploymentTools*'
                $script:launched[3] | Should -BeLike 'adkwinpesetup.exe /quiet*OptionId.WindowsPreinstallationEnvironment*'
            }

            It 'does not remove anything if the replacement files were not prepared' {
                Remove-Item -LiteralPath (Join-Path (Join-Path $session 'Adk') 'adksetup.exe')
                { Invoke-ScoutAdkSetupInstall -SessionRoot $session -AdkRoot $adkRoot -LicensesAccepted -ReplaceExisting } | Should -Throw '*was not removed*'
                Should -Invoke Start-Process -Times 0 -Exactly
            }

            It 'does not run an existing setup file that is not signed by Microsoft' {
                Mock Get-AuthenticodeSignature { [pscustomobject]@{ Status = 'NotSigned'; SignerCertificate = $null } }
                { Uninstall-ScoutAdk -SessionRoot $session } | Should -Throw '*not signed by Microsoft*'
                Should -Invoke Start-Process -Times 0 -Exactly
            }

            It 'explains how to remove an ADK whose cached setup file is missing' {
                Remove-Item -LiteralPath $script:oldPe
                { Uninstall-ScoutAdk -SessionRoot $session } | Should -Throw '*Settings > Apps*'
                Should -Invoke Start-Process -Times 0 -Exactly
            }

            It 'stops with the log path if removal fails, and installs nothing' {
                $script:exitCodes['cache-adkwinpesetup.exe'] = 1603
                { Invoke-ScoutAdkSetupInstall -SessionRoot $session -AdkRoot $adkRoot -LicensesAccepted -ReplaceExisting } | Should -Throw '*1603*uninstall.log*'
                $script:launched.Count | Should -Be 1
            }

            It 'accepts an already-removed product and reports a required restart' {
                $script:exitCodes['cache-adkwinpesetup.exe'] = 1605
                { Uninstall-ScoutAdk -SessionRoot $session } | Should -Not -Throw
                $script:installed = $true
                $script:exitCodes['cache-adkwinpesetup.exe'] = 3010
                $script:exitCodes['cache-adksetup.exe'] = 3010
                $result = Invoke-ScoutAdkSetupInstall -SessionRoot $session -AdkRoot $adkRoot -LicensesAccepted -ReplaceExisting
                $result.RestartRequired | Should -BeTrue
                $result.Ready | Should -BeFalse
            }
        }
    }
}
