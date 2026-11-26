#Requires -Version 5.1

Describe 'Prime.DriverLoading' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $modulePath = Join-Path `
            $root `
            'src/Drivers/Prime.DriverLoading.psm1'
        $confirmationModulePath = Join-Path $root `
            'src/Core/Confirmation/Prime.Confirmation.psd1'
    }

    BeforeEach {
        Remove-Module Prime.DriverLoading -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
        Import-Module $confirmationModulePath -Force
    }

    AfterEach {
        Remove-Module Prime.DriverLoading -ErrorAction SilentlyContinue
    }

    It 'normalizes installed DISM driver-package information' {
        Mock -ModuleName Prime.DriverLoading `
            -CommandName Invoke-PrimeDriverQuery `
            -MockWith {
                [pscustomobject]@{
                    Driver = 'oem1.inf'
                    OriginalFileName = 'example.inf'
                    ClassName = 'Net'
                    ProviderName = 'Example'
                    Version = '1.2.3.4'
                    Date = [DateTime]'2026-01-01'
                    Inbox = $false
                }
            }

        $driver = Get-PrimeDriver

        $driver.PublishedName | Should -Be 'oem1.inf'
        $driver.OriginalFileName | Should -Be 'example.inf'
        $driver.ClassName | Should -Be 'Net'
        $driver.Version | Should -Be '1.2.3.4'
        $driver.Source | Should -Be 'InstalledDriverPackage'
    }

    It 'prefers PowerShell DISM and falls back to dism.exe for packages' {
        InModuleScope Prime.DriverLoading {
            Mock Get-Command {
                if ($Name -eq 'Get-WindowsDriver') { return 'Get-WindowsDriver' }
                if ($Name -eq 'dism.exe') {
                    return [pscustomobject]@{ Source='dism.exe' }
                }
                return $null
            }
            Get-PrimeDriverProvider | Should -Be 'PowerShellDism'

            Mock Get-Command {
                if ($Name -eq 'dism.exe') {
                    return [pscustomobject]@{ Source='dism.exe' }
                }
                return $null
            }
            Get-PrimeDriverProvider | Should -Be 'DismExe'
        }
    }

    It 'normalizes detected devices separately from installed packages' {
        Mock -ModuleName Prime.DriverLoading Invoke-PrimeDeviceQuery {
            [pscustomobject]@{
                Name='Example Network Adapter'; PNPDeviceID='PCI\VEN_0000'
                PNPClass='Net'; Status='Error'; ConfigManagerErrorCode=28
            }
        }

        $device = Get-PrimeDetectedDevice

        $device.InstanceId | Should -Be 'PCI\VEN_0000'
        $device.Class | Should -Be 'Net'
        $device.ProblemCode | Should -Be 28
        $device.Source | Should -Be 'DetectedOrLoadedDevice'
    }

    It 'returns an empty inventory when no provider is available' {
        Mock -ModuleName Prime.DriverLoading `
            -CommandName Get-PrimeDriverProvider `
            -MockWith { $null }
        Mock -ModuleName Prime.DriverLoading `
            -CommandName Invoke-PrimeDriverQuery `
            -MockWith { @() }
        Mock -ModuleName Prime.DriverLoading `
            -CommandName Get-PrimeDriverLoader `
            -MockWith { $null }
        Mock -ModuleName Prime.DriverLoading Get-PrimeDeviceProvider {
            $null
        }

        $inventory = Initialize-PrimeDriverLoading

        $inventory.Provider | Should -BeNullOrEmpty
        $inventory.Drivers.Count | Should -Be 0
        $inventory.CommandStatus | Should -Be 'Succeeded'
        $inventory.CapabilityState | Should -Be 'Unavailable'
        $inventory.CapabilityReason | Should -Be 'InventoryProviderUnavailable'
        $inventory.DriverLoadCapabilityState | Should -Be 'Unavailable'
        $inventory.InstalledDriverPackages.Count | Should -Be 0
        $inventory.DetectedDevices.Count | Should -Be 0
    }

    It 'keeps driver loading available when package inventory is unavailable' {
        Mock -ModuleName Prime.DriverLoading Get-PrimeDriverProvider {
            $null
        }
        Mock -ModuleName Prime.DriverLoading Get-PrimeDeviceProvider {
            'CIM'
        }
        Mock -ModuleName Prime.DriverLoading Get-PrimeDetectedDevice {
            @()
        }
        Mock -ModuleName Prime.DriverLoading Get-PrimeDriver {
            throw 'must not query packages'
        }
        Mock -ModuleName Prime.DriverLoading Get-PrimeDriverLoader {
            [pscustomobject]@{ Source = 'X:\Windows\System32\drvload.exe' }
        }

        $inventory = Initialize-PrimeDriverLoading

        $inventory.CommandStatus | Should -Be 'Succeeded'
        $inventory.CapabilityState | Should -Be 'Unavailable'
        $inventory.CapabilityReason | Should -Be 'InventoryProviderUnavailable'
        $inventory.DriverLoadCapabilityState | Should -Be 'Available'
        $inventory.Drivers.Count | Should -Be 0
        $inventory.InventoryError | Should -BeNullOrEmpty
        $inventory.DetectedDeviceCapabilityState | Should -Be 'Available'
    }

    It 'does not use Win32_PnPSignedDriver as an inventory authority' {
        (Get-Content -LiteralPath $modulePath -Raw) |
            Should -Not -Match 'Win32_PnPSignedDriver'
    }

    It 'loads only the exact confirmed top-level INF set' {
        $directory = Join-Path $TestDrive 'drivers'
        [void](New-Item -Path (Join-Path $directory 'nested') `
            -ItemType Directory -Force)
        Set-Content -LiteralPath (Join-Path $directory 'nic.inf') -Value 'nic'
        Set-Content -LiteralPath (Join-Path $directory 'storage.inf') -Value 'storage'
        Set-Content -LiteralPath (Join-Path $directory 'nested\ignored.inf') -Value 'ignored'
        Mock -ModuleName Prime.DriverLoading Get-PrimeDriverLoader {
            [pscustomobject]@{ Source = 'drvload.exe' }
        }
        Mock -ModuleName Prime.DriverLoading Invoke-PrimeNativeDriverLoad {
            [pscustomobject]@{ ExitCode = 0; Output = @('loaded') }
        }

        $plan = New-PrimeDriverLoadPlan -Path $directory
        $challenge = New-PrimeOperationConfirmationChallenge `
            -OperationPlan $plan
        $result = Invoke-PrimeDriverLoad `
            -Plan $plan `
            -Challenge $challenge `
            -ConfirmedPlanId $plan.OperationId `
            -ConfirmationText $challenge.RequiredPhrase

        $plan.Parameters.Recursive | Should -BeFalse
        @($plan.Parameters.InfFiles).Count | Should -Be 2
        $result.Status | Should -Be 'Succeeded'
        $result.SucceededCount | Should -Be 2
        Should -Invoke -ModuleName Prime.DriverLoading `
            Invoke-PrimeNativeDriverLoad -Times 2
    }

    It 'allows low-risk runtime driver loading without a technician confirmation challenge' {
        $directory = Join-Path $TestDrive 'direct-driver'
        [void](New-Item -Path $directory -ItemType Directory -Force)
        Set-Content -LiteralPath (Join-Path $directory 'nic.inf') -Value 'nic'
        Mock -ModuleName Prime.DriverLoading Get-PrimeDriverLoader {
            [pscustomobject]@{ Source = 'drvload.exe' }
        }
        Mock -ModuleName Prime.DriverLoading Invoke-PrimeNativeDriverLoad {
            [pscustomobject]@{ ExitCode = 0; Output = @('loaded') }
        }

        $plan = New-PrimeDriverLoadPlan -Path $directory
        $result = Invoke-PrimeDriverLoad -Plan $plan

        $result.Status | Should -Be 'Succeeded'
        $result.SucceededCount | Should -Be 1
        Should -Invoke -ModuleName Prime.DriverLoading `
            Invoke-PrimeNativeDriverLoad -Times 1
    }

    It 'plans one explicit INF and reports hardware-ID matches without inferring authority' {
        $directory = Join-Path $TestDrive 'matched-driver'
        [void](New-Item -Path $directory -ItemType Directory -Force)
        $matchingInf = Join-Path $directory 'nic.inf'
        $otherInf = Join-Path $directory 'other.inf'
        Set-Content -LiteralPath $matchingInf -Value `
            'PCI\VEN_8086&DEV_1234 = InstallSection'
        Set-Content -LiteralPath $otherInf -Value 'PCI\VEN_9999&DEV_9999'
        Mock -ModuleName Prime.DriverLoading Get-PrimeDriverLoader {
            [pscustomobject]@{ Source = 'drvload.exe' }
        }

        $plan = New-PrimeDriverLoadPlan -Path $matchingInf `
            -HardwareId 'PCI\VEN_8086&DEV_1234'

        $plan.Parameters.SelectionType | Should -Be 'InfFile'
        @($plan.Parameters.InfFiles).Count | Should -Be 1
        $plan.Parameters.HardwareMatchState | Should -Be 'Matched'
        $plan.Parameters.InfFiles[0].MatchedHardwareIds | Should -Contain `
            'PCI\VEN_8086&DEV_1234'
        $plan.PlannedMutations[0].Target | Should -Be $matchingInf
    }

    It 'warns but does not silently reject an explicitly selected unmatched INF' {
        $directory = Join-Path $TestDrive 'unmatched-driver'
        [void](New-Item -Path $directory -ItemType Directory -Force)
        Set-Content -LiteralPath (Join-Path $directory 'nic.inf') `
            -Value 'PCI\VEN_9999&DEV_9999'
        Mock -ModuleName Prime.DriverLoading Get-PrimeDriverLoader {
            [pscustomobject]@{ Source = 'drvload.exe' }
        }

        $plan = New-PrimeDriverLoadPlan -Path $directory `
            -HardwareId 'PCI\VEN_8086&DEV_1234'

        $plan.Parameters.HardwareMatchState | Should -Be 'NoMatch'
        $plan.Warnings -join ' ' | Should -Match 'No selected INF text matched'
    }

    It 'ranks exact hardware-ID matches ahead of compatible and prefix matches' {
        $windows = Join-Path $TestDrive 'offline-exact\Windows'
        $store = Join-Path $windows 'System32\DriverStore\FileRepository'
        [void](New-Item -Path (Join-Path $store 'exact') -ItemType Directory -Force)
        [void](New-Item -Path (Join-Path $store 'compatible') -ItemType Directory -Force)
        Set-Content -LiteralPath (Join-Path $store 'exact\exact.inf') -Value @'
[Version]
Class=Net
[Models]
%NIC%=Install, PCI\VEN_8086&DEV_2725&SUBSYS_00248086
'@
        Set-Content -LiteralPath (Join-Path $store 'compatible\compatible.inf') -Value @'
[Version]
Class=Net
[Models]
%NIC%=Install, PCI\VEN_8086&DEV_2725
'@
        $result = Find-PrimeOfflineNetworkDriver `
            -WindowsInstallation ([pscustomobject]@{
                WindowsPath=$windows; IsAccessible=$true }) `
            -HardwareCandidate ([pscustomobject]@{
                HardwareIds=@('PCI\VEN_8086&DEV_2725&SUBSYS_00248086')
                CompatibleIds=@('PCI\VEN_8086&DEV_2725') })

        $result.MatchCount | Should -Be 2
        $result.Matches[0].MatchKind | Should -Be 'ExactHardwareId'
        $result.Matches[0].Path | Should -Match 'exact\.inf$'
        $result.Matches[1].MatchKind | Should -Be 'ExactCompatibleId'
        $result.Recommended.Path | Should -Be $result.Matches[0].Path
    }

    It 'keeps deterministic multiple matches from multiple offline installations' {
        $installations = @()
        foreach ($name in @('windows-b','windows-a')) {
            $windows = Join-Path $TestDrive "$name\Windows"
            $folder = Join-Path $windows 'System32\DriverStore\FileRepository\nic'
            [void](New-Item -Path $folder -ItemType Directory -Force)
            Set-Content -LiteralPath (Join-Path $folder "$name.inf") -Value @'
[Version]
Class=Net
DriverVer=09/01/2026,1.0.0.0
[Models]
%NIC%=Install, PCI\VEN_1234&DEV_5678
'@
            $installations += [pscustomobject]@{
                WindowsPath=$windows; IsAccessible=$true }
        }
        $result = Find-PrimeOfflineNetworkDriver `
            -WindowsInstallation $installations `
            -HardwareCandidate ([pscustomobject]@{
                HardwareIds=@('PCI\VEN_1234&DEV_5678'); CompatibleIds=@() })

        $result.WindowsInstallations.Count | Should -Be 2
        $result.MatchCount | Should -Be 2
        $result.Matches[0].WindowsPath | Should -Match 'windows-a'
        @($result.Matches | Select-Object -ExpandProperty Sha256 -Unique).Count |
            Should -Be 1
    }

    It 'skips inaccessible installations and malformed INFs and recommends fallback on no match' {
        $windows = Join-Path $TestDrive 'offline-malformed\Windows'
        $folder = Join-Path $windows 'System32\DriverStore\FileRepository\bad'
        [void](New-Item -Path $folder -ItemType Directory -Force)
        Set-Content -LiteralPath (Join-Path $folder 'bad.inf') `
            -Value 'Class=Net; no version section'
        $result = Find-PrimeOfflineNetworkDriver `
            -WindowsInstallation @(
                [pscustomobject]@{WindowsPath=$windows;IsAccessible=$true},
                [pscustomobject]@{WindowsPath='Z:\Windows';IsAccessible=$false}) `
            -HardwareCandidate ([pscustomobject]@{
                HardwareIds=@('PCI\VEN_8086&DEV_2725');CompatibleIds=@()})

        $result.MatchCount | Should -Be 0
        $result.FallbackRecommended | Should -BeTrue
        $result.Warnings -join ' ' | Should -Match 'inaccessible'
        $result.Warnings -join ' ' | Should -Match 'could not be inspected'
    }

    It 'fails closed when INF content changes after confirmation' {
        $directory = Join-Path $TestDrive 'changed-drivers'
        [void](New-Item -Path $directory -ItemType Directory -Force)
        $infPath = Join-Path $directory 'nic.inf'
        Set-Content -LiteralPath $infPath -Value 'before'
        Mock -ModuleName Prime.DriverLoading Get-PrimeDriverLoader {
            [pscustomobject]@{ Source = 'drvload.exe' }
        }
        Mock -ModuleName Prime.DriverLoading Invoke-PrimeNativeDriverLoad {
            throw 'must not execute'
        }
        $plan = New-PrimeDriverLoadPlan -Path $directory
        $challenge = New-PrimeOperationConfirmationChallenge `
            -OperationPlan $plan
        Set-Content -LiteralPath $infPath -Value 'after'

        {
            Invoke-PrimeDriverLoad -Plan $plan -Challenge $challenge `
                -ConfirmedPlanId $plan.OperationId `
                -ConfirmationText $challenge.RequiredPhrase
        } | Should -Throw '*changed after confirmation*'
        Should -Invoke -ModuleName Prime.DriverLoading `
            Invoke-PrimeNativeDriverLoad -Times 0
    }

    It 'prioritizes missing network storage and USB devices and skips working adapters' {
        $targets=@(Get-PrimeDriverRecoveryTarget -Device @(
            [pscustomobject]@{FriendlyName='Realtek USB GbE';InstanceId='USB\GOOD';Class='Net';Status='OK';ProblemCode=0;HardwareIds=@('USB\VID_0BDA&PID_8153');CompatibleIds=@()},
            [pscustomobject]@{FriendlyName='Network Controller';InstanceId='PCI\NET';Class=$null;Status='Error';ProblemCode=28;HardwareIds=@('PCI\VEN_8086&DEV_2725','PCI\CC_0280');CompatibleIds=@()},
            [pscustomobject]@{FriendlyName='NVMe RAID Controller';InstanceId='PCI\STORAGE';Class=$null;Status='Error';ProblemCode=28;HardwareIds=@('PCI\CC_0108');CompatibleIds=@()},
            [pscustomobject]@{FriendlyName='USB4 Host Controller';InstanceId='PCI\USB';Class='USB';Status='Error';ProblemCode=28;HardwareIds=@('PCI\VEN_8086&DEV_1234');CompatibleIds=@()},
            [pscustomobject]@{FriendlyName='Fingerprint Sensor';InstanceId='USB\BIO';Class='Biometric';Status='Error';ProblemCode=28;HardwareIds=@('USB\VID_1234');CompatibleIds=@()}
        ))
        $targets.Category | Should -Be @('Network','Storage','UsbController')
        $targets.InstanceId | Should -Not -Contain 'USB\GOOD'
        $targets.InstanceId | Should -Not -Contain 'USB\BIO'
    }

    It 'rejects wrong-architecture packages and ranks newer exact class matches first' {
        $windows=Join-Path $TestDrive 'offline-ranked\Windows'
        $store=Join-Path $windows 'System32\DriverStore\FileRepository'
        foreach ($name in @('old','new','arm')) {[void](New-Item (Join-Path $store $name) -ItemType Directory -Force)}
        Set-Content (Join-Path $store 'old\old.inf') "[Version]`nClass=Net`nDriverVer=01/01/2024,1.0.0.0`n[M.NTamd64]`nX=I, PCI\VEN_8086&DEV_2725"
        Set-Content (Join-Path $store 'new\new.inf') "[Version]`nClass=Net`nDriverVer=01/01/2026,2.0.0.0`n[M.NTamd64]`nX=I, PCI\VEN_8086&DEV_2725"
        Set-Content (Join-Path $store 'arm\arm.inf') "[Version]`nClass=Net`nDriverVer=01/01/2027,3.0.0.0`n[M.NTarm64]`nX=I, PCI\VEN_8086&DEV_2725"
        $result=Find-PrimeOfflineDriver -WindowsInstallation ([pscustomobject]@{WindowsPath=$windows;IsAccessible=$true}) -DeviceTarget ([pscustomobject]@{
            InstanceId='PCI\NET';FriendlyName='Network Controller';Category='Network';Priority=1
            ExpectedInfClass='Net';HardwareIds=@('PCI\VEN_8086&DEV_2725');CompatibleIds=@()
        }) -Architecture amd64
        $result.MatchCount | Should -Be 2
        $result.Matches[0].Path | Should -Match 'new\.inf$'
        $result.Matches.Path -join ' ' | Should -Not -Match 'arm\.inf'
        $result.Matches[0].RankingReason | Should -Match 'ExactHardwareId'
    }

    It 'cycles compatible candidates until PnP state proves the target started' {
        $first=Join-Path $TestDrive 'candidate1.inf'; $second=Join-Path $TestDrive 'candidate2.inf'
        Set-Content $first '[Version]'; Set-Content $second '[Version]'
        $candidate1=[pscustomobject]@{TargetInstanceId='PCI\TARGET';Path=$first;Score=1100;Sha256=(Get-FileHash $first -Algorithm SHA256).Hash.ToLowerInvariant()}
        $candidate2=[pscustomobject]@{TargetInstanceId='PCI\TARGET';Path=$second;Score=1090;Sha256=(Get-FileHash $second -Algorithm SHA256).Hash.ToLowerInvariant()}
        Mock -ModuleName Prime.DriverLoading Get-PrimeDriverLoader {[pscustomobject]@{Source='drvload.exe'}}
        Mock -ModuleName Prime.DriverLoading Find-PrimeOfflineDriver {[pscustomobject]@{Matches=@($candidate1,$candidate2)}}
        Mock -ModuleName Prime.DriverLoading Invoke-PrimeNativeDriverLoad {[pscustomobject]@{ExitCode=0;Output=@('accepted')}}
        Mock -ModuleName Prime.DriverLoading Invoke-PrimeDriverPnpRediscovery {[pscustomobject]@{Attempted=$true;Succeeded=$true;Detail='rescanned'}}
        Mock -ModuleName Prime.DriverLoading Invoke-PrimeDriverDeviceRestart {[pscustomobject]@{Attempted=$true;Succeeded=$true}}
        InModuleScope Prime.DriverLoading { $script:autoStateCalls=0 }
        Mock -ModuleName Prime.DriverLoading Get-PrimeDriverTargetState {
            $script:autoStateCalls++
            [pscustomobject]@{State=$(if ($script:autoStateCalls -ge 5) {'DeviceStarted'} else {'MissingDriver'});Functional=$script:autoStateCalls -ge 5;ProblemCode=$(if ($script:autoStateCalls -ge 5) {0} else {28});Status=$(if ($script:autoStateCalls -ge 5) {'OK'} else {'Error'})}
        }
        $target=[pscustomobject]@{InstanceId='PCI\TARGET';FriendlyName='Network Controller';Category='Network';Priority=1;ExpectedInfClass='Net';HardwareIds=@('PCI\VEN_1');CompatibleIds=@()}
        $result=Invoke-PrimeAutomaticDriverRecovery -WindowsInstallation ([pscustomobject]@{WindowsPath='C:\Windows';IsAccessible=$true}) -DeviceTarget $target
        $result.Status | Should -Be 'Succeeded'
        $result.Devices[0].Attempts.Count | Should -Be 2
        $result.Devices[0].Attempts[0].VerificationSucceeded | Should -BeFalse
        $result.Devices[0].Attempts[1].VerificationSucceeded | Should -BeTrue
        $result.Devices[0].SuccessfulDriver.Path | Should -Be $second
        Should -Invoke -ModuleName Prime.DriverLoading Invoke-PrimeNativeDriverLoad -Times 2
    }

    Context 'external media search' {
        BeforeEach {
            $script:usb = Join-Path $TestDrive ('usb-' + [guid]::NewGuid().ToString('N'))
            $script:storageTarget = [pscustomobject]@{
                InstanceId='PCI\STORAGE'; FriendlyName='Intel RST Controller'; Category='Storage'; Priority=2
                ExpectedInfClass='SCSIAdapter'; HardwareIds=@('PCI\VEN_8086&DEV_9A0B'); CompatibleIds=@()
            }
        }
        It 'recursively finds and ranks a storage driver nested in subfolders' {
            $deep = Join-Path $script:usb 'Drivers\Intel\RST\f6flpy-x64'
            $other = Join-Path $script:usb 'Docs'
            foreach ($d in $deep, $other) { [void](New-Item $d -ItemType Directory -Force) }
            Set-Content (Join-Path $deep 'iaStorVD.inf') "[Version]`nClass=SCSIAdapter`nDriverVer=02/02/2025,19.0.0.0`n[M.NTamd64]`nX=I, PCI\VEN_8086&DEV_9A0B"
            Set-Content (Join-Path $deep 'unrelated.inf') "[Version]`nClass=Net`n[M.NTamd64]`nX=I, PCI\VEN_10EC&DEV_8168"
            Set-Content (Join-Path $other 'readme.txt') 'not an inf'
            $result = Find-PrimeExternalDriver -SearchRoot $script:usb -DeviceTarget $script:storageTarget
            $result.InfFilesScanned | Should -Be 2
            $result.MatchCount | Should -Be 1
            $result.Recommended.Path | Should -Match 'iaStorVD\.inf$'
            $result.Recommended.MatchKind | Should -Be 'ExactHardwareId'
            $result.Recommended.TargetCategory | Should -Be 'Storage'
            $result.Truncated | Should -BeFalse
        }
        It 'honors the depth and file limits and reports a missing root without throwing' {
            $deep = Join-Path $script:usb 'a\b\c'
            [void](New-Item $deep -ItemType Directory -Force)
            Set-Content (Join-Path $deep 'deep.inf') "[Version]`nClass=SCSIAdapter`n[M.NTamd64]`nX=I, PCI\VEN_8086&DEV_9A0B"
            (Find-PrimeExternalDriver -SearchRoot $script:usb -DeviceTarget $script:storageTarget -MaximumDepth 1).MatchCount | Should -Be 0
            Set-Content (Join-Path $script:usb 'one.inf') '[Version]'
            Set-Content (Join-Path $script:usb 'two.inf') '[Version]'
            $limited = Find-PrimeExternalDriver -SearchRoot $script:usb -DeviceTarget $script:storageTarget -MaximumInfFiles 1
            $limited.Truncated | Should -BeTrue
            ($limited.Warnings -join ' ') | Should -Match 'stopped after 1 INF'
            $missing = Find-PrimeExternalDriver -SearchRoot (Join-Path $TestDrive 'nope') -DeviceTarget $script:storageTarget
            $missing.SearchRoots[0].IsAccessible | Should -BeFalse
            $missing.MatchCount | Should -Be 0
        }
        It 'ignores wrong-architecture drivers' {
            [void](New-Item $script:usb -ItemType Directory -Force)
            Set-Content (Join-Path $script:usb 'arm.inf') "[Version]`nClass=SCSIAdapter`n[M.NTarm64]`nX=I, PCI\VEN_8086&DEV_9A0B"
            (Find-PrimeExternalDriver -SearchRoot $script:usb -DeviceTarget $script:storageTarget).MatchCount | Should -Be 0
        }
        It 'recovers a device from an external root using the same verification path' {
            [void](New-Item $script:usb -ItemType Directory -Force)
            $inf = Join-Path $script:usb 'stor.inf'
            Set-Content $inf '[Version]'
            $candidate = [pscustomobject]@{TargetInstanceId='PCI\STORAGE';Path=$inf;Score=1100;Sha256=(Get-FileHash $inf -Algorithm SHA256).Hash.ToLowerInvariant()}
            Mock -ModuleName Prime.DriverLoading Get-PrimeDriverLoader {[pscustomobject]@{Source='drvload.exe'}}
            Mock -ModuleName Prime.DriverLoading Find-PrimeExternalDriver {[pscustomobject]@{Matches=@($candidate)}}
            Mock -ModuleName Prime.DriverLoading Find-PrimeOfflineDriver {throw 'must not search offline Windows'}
            Mock -ModuleName Prime.DriverLoading Invoke-PrimeNativeDriverLoad {[pscustomobject]@{ExitCode=0;Output=@('ok')}}
            Mock -ModuleName Prime.DriverLoading Invoke-PrimeDriverPnpRediscovery {[pscustomobject]@{Attempted=$true;Succeeded=$true;Detail='scan'}}
            Mock -ModuleName Prime.DriverLoading Invoke-PrimeDriverDeviceRestart {[pscustomobject]@{Attempted=$true;Succeeded=$true}}
            InModuleScope Prime.DriverLoading { $script:extCalls = 0 }
            Mock -ModuleName Prime.DriverLoading Get-PrimeDriverTargetState {
                $script:extCalls++
                $ok = $script:extCalls -ge 2
                [pscustomobject]@{State=$(if ($ok) {'DeviceStarted'} else {'MissingDriver'});Functional=$ok;ProblemCode=$(if ($ok) {0} else {28});Status=$(if ($ok) {'OK'} else {'Error'})}
            }
            $result = Invoke-PrimeAutomaticDriverRecovery -SearchRoot $script:usb -DeviceTarget $script:storageTarget
            $result.Status | Should -Be 'Succeeded'
            $result.Devices[0].State | Should -Be 'Recovered'
            Should -Invoke -ModuleName Prime.DriverLoading Find-PrimeExternalDriver -Times 1
            Should -Invoke -ModuleName Prime.DriverLoading Find-PrimeOfflineDriver -Times 0
        }
    }
}
