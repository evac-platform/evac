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
    }
}
