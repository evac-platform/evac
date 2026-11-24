#Requires -Version 5.1

Describe 'Recovery.Imaging engine' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Core/Operations/Recovery.Core.psd1') -Force
        Import-Module (Join-Path $root 'src/Imaging/Engine/Recovery.Imaging.psd1') -Force
    }

    BeforeEach {
        $script:capability = New-RecoveryCapability -Name InspectWim
    }

    It 'selects an available provider by capability' {
        $provider = New-RecoveryProviderDescriptor `
            -ProviderId test.available -Name Test -Version 1 `
            -Capabilities @($capability) `
            -Constraints @{ Available = $true } `
            -Handlers @{ InspectWim = { 'ok' } }

        (Select-RecoveryImagingProvider `
                -Capability InspectWim `
                -Providers @($provider)).ProviderId | Should -Be 'test.available'
    }

    It 'falls back after a read-only provider failure' {
        $first = New-RecoveryProviderDescriptor `
            -ProviderId test.first -Name First -Version 1 `
            -Capabilities @($capability) `
            -Constraints @{ Available = $true } `
            -Handlers @{ InspectWim = { throw 'first failed' } }
        $second = New-RecoveryProviderDescriptor `
            -ProviderId test.second -Name Second -Version 1 `
            -Capabilities @($capability) `
            -Constraints @{ Available = $true } `
            -Handlers @{ InspectWim = { [pscustomobject]@{ Images = @() } } }

        $result = Invoke-RecoveryImagingOperation `
            -OperationType InspectWim `
            -Parameters @{ ImagePath = 'test.wim' } `
            -Providers @($first, $second)

        $result.Status | Should -Be 'Succeeded'
        $result.ProviderId | Should -Be 'test.second'
    }

    It 'normalizes failures from a fixed provider' {
        $provider = New-RecoveryProviderDescriptor `
            -ProviderId test.fixed -Name Fixed -Version 1 `
            -Capabilities @($capability) `
            -Constraints @{ Available = $true } `
            -Handlers @{ InspectWim = { throw 'native detail' } }

        $result = Invoke-RecoveryImagingOperation `
            -OperationType InspectWim `
            -Parameters @{ ImagePath = 'test.wim' } `
            -Providers @($provider) `
            -ProviderId test.fixed

        $result.Status | Should -Be 'Failed'
        $result.Errors[0].Code | Should -Be 'Imaging.ProviderFailure'
        $result.Errors[0].ProviderId | Should -Be 'test.fixed'
    }

    It 'never accepts an unbound mutating operation' {
        {
            Invoke-RecoveryImagingOperation `
                -OperationType Apply `
                -Parameters @{} `
                -Providers @() `
                -IsMutating $true
        } | Should -Throw '*require a provider fixed by the plan*'
    }

    It 'queries each DISM image index for complete metadata' {
        InModuleScope Recovery.Imaging.Dism {
            Mock Get-WindowsImage {
                if ([int]$Index -eq 1) {
                    return [pscustomobject]@{
                        ImageIndex = $Index
                        ImageName = 'Microsoft Windows PE (amd64)'
                        ImageDescription = 'Detailed image'
                        ImageSize = [UInt64]4096
                        Architecture = [UInt32]9
                        Version = '10.0.26100.1'
                        EditionId = 'WindowsPE'
                        InstallationType = 'WindowsPE'
                        Languages = @('en-US')
                        CreatedTime = [DateTime]'2026-01-01'
                        ModifiedTime = [DateTime]'2026-01-02'
                        WIMBoot = $false
                    }
                }
                return [pscustomobject]@{
                    ImageIndex = [UInt32]1
                    ImageName = 'Microsoft Windows PE (amd64)'
                    ImageDescription = 'Summary image'
                    ImageSize = [UInt64]4096
                }
            }

            $result = Invoke-RecoveryDismWimInspection -ImagePath 'test.wim'

            $result.Images.Count | Should -Be 1
            $result.Images[0].Architecture | Should -Be 9
            $result.Images[0].Version | Should -Be '10.0.26100.1'
            $result.Images[0].Languages | Should -Contain 'en-US'
            Should -Invoke Get-WindowsImage `
                -ParameterFilter { $ImagePath -eq 'test.wim' -and $Index -eq 1 } `
                -Times 1
        }
    }

    It 'advertises bounded mutating WIM capture separately from inspection' {
        InModuleScope Recovery.Imaging.Dism {
            $provider = New-RecoveryDismImagingProvider
            $capture = @($provider.Capabilities | Where-Object {
                    $_.Name -eq 'CaptureOfflineWindows'
                })

            $capture.Count | Should -Be 1
            $capture[0].IsMutating | Should -BeTrue
            $capture[0].Formats | Should -Be @('WIM')
            $capture[0].Cancellation | Should -Be 'StageDependent'
            $provider.Handlers.ContainsKey('CaptureOfflineWindows') |
                Should -BeTrue
        }
    }

    It 'maps capture priority to native DISM compression for a new WIM' -ForEach @(
        @{Mode='Speed';Native='None'},@{Mode='Balanced';Native='Fast'},@{Mode='Maximum';Native='Max'}
    ) {
        $source = Join-Path $TestDrive 'source'
        $output = Join-Path $TestDrive ("staging-$Mode\images")
        [void][System.IO.Directory]::CreateDirectory($source)
        [void][System.IO.Directory]::CreateDirectory($output)
        $destination = Join-Path $output 'windows.wim'

        InModuleScope Recovery.Imaging.Dism -Parameters @{
            TestSource = $source
            TestDestination = $destination
            Mode=$Mode;Native=$Native
        } {
            Mock New-WindowsImage {
                [System.IO.File]::WriteAllText($ImagePath, 'captured')
                [pscustomobject]@{ NativeDismResult = $true }
            }

            $result = Invoke-RecoveryDismWimCapture `
                -SourceRoot $TestSource `
                -ImagePath $TestDestination `
                -ImageName 'Test image' -Compression $Mode

            $result.ImagePath | Should -Be $TestDestination
            @($result).Count | Should -Be 1
            $result.Format | Should -Be 'WIM'
            $result.SizeBytes | Should -BeGreaterThan 0
            Should -Invoke New-WindowsImage -Times 1 -ParameterFilter {
                $CapturePath -eq $TestSource -and
                $ImagePath -eq $TestDestination -and
                $CompressionType -eq $Native -and
                $ScratchDirectory -eq (Join-Path (Split-Path $TestDestination) '.scratch') -and
                $LogPath -eq (Join-Path (Split-Path $TestDestination) 'capture-dism.log') -and
                $CheckIntegrity -and $Verify
            }
        }
    }

    It 'refuses split, missing-parent, and existing capture destinations' {
        $source = Join-Path $TestDrive 'bounded-source'
        $output = Join-Path $TestDrive 'bounded-output'
        [void][System.IO.Directory]::CreateDirectory($source)
        [void][System.IO.Directory]::CreateDirectory($output)
        $existing = Join-Path $output 'existing.wim'
        [System.IO.File]::WriteAllText($existing, 'keep')

        InModuleScope Recovery.Imaging.Dism -Parameters @{
            TestSource = $source
            TestOutput = $output
            TestRoot = $TestDrive
            TestExisting = $existing
        } {
            {
                Invoke-RecoveryDismWimCapture `
                    -SourceRoot $TestSource `
                    -ImagePath (Join-Path $TestOutput 'windows.swm') `
                    -ImageName test
            } | Should -Throw '*single .wim*'
            {
                Invoke-RecoveryDismWimCapture `
                    -SourceRoot $TestSource `
                    -ImagePath (Join-Path $TestRoot 'missing\windows.wim') `
                    -ImageName test
            } | Should -Throw '*directory was not found*'
            {
                Invoke-RecoveryDismWimCapture `
                    -SourceRoot $TestSource `
                    -ImagePath $TestExisting `
                    -ImageName test
            } | Should -Throw '*already exists*'
        }
        (Get-Content -LiteralPath $existing -Raw) | Should -Be 'keep'
    }

    It 'preserves the DISM failure, scratch and log paths while suppressing native progress' {
        $image=Join-Path $TestDrive 'failed-apply.wim'
        $target=Join-Path $TestDrive 'failed-apply-target'
        $scratch=Join-Path $TestDrive 'failed-apply-scratch'
        [IO.File]::WriteAllText($image,'image')
        [void][IO.Directory]::CreateDirectory($target)
        [void][IO.Directory]::CreateDirectory($scratch)
        InModuleScope Recovery.Imaging.Dism -Parameters @{Image=$image;Target=$target;Scratch=$scratch} {
            param($Image,$Target,$Scratch)
            function Expand-WindowsImage {
                param($ImagePath,$Index,$ApplyPath,$ScratchDirectory,$LogPath,[switch]$CheckIntegrity,[switch]$Verify,$ErrorAction)
            }
            Mock Expand-WindowsImage { throw 'original native apply failure' }
            $previous=$ProgressPreference
            { Invoke-RecoveryDismWimApply -ImagePath $Image -ImageIndex 1 -ApplyPath $Target -ScratchDirectory $Scratch -LogPath (Join-Path $Scratch 'restore-dism.log') } | Should -Throw 'original native apply failure'
            $ProgressPreference | Should -Be $previous
            Should -Invoke Expand-WindowsImage -Times 1 -ParameterFilter {
                $ScratchDirectory -eq $Scratch -and $LogPath -eq (Join-Path $Scratch 'restore-dism.log') -and $CheckIntegrity -and $Verify
            }
        }
    }

    It 'advertises and invokes bounded WIM application only for an empty explicit target' {
        $image = Join-Path $TestDrive 'deployment.wim'
        $target = Join-Path $TestDrive 'apply-target'
        [System.IO.File]::WriteAllText($image, 'image')
        [void][System.IO.Directory]::CreateDirectory($target)

        InModuleScope Recovery.Imaging.Dism -Parameters @{
            TestImage = $image
            TestTarget = $target
        } {
            function Expand-WindowsImage {
                param($ImagePath, $Index, $ApplyPath,
                    [switch]$CheckIntegrity, [switch]$Verify, $ErrorAction)
            }
            Mock Expand-WindowsImage {
                $script:observedApplyProgressPreference=$ProgressPreference
                [pscustomobject]@{ NativeDismResult = $true }
            }

            $provider = New-RecoveryDismImagingProvider
            $previousPreference=$ProgressPreference
            $capability = @($provider.Capabilities | Where-Object {
                    $_.Name -eq 'ApplyOfflineWindows'
                })
            $result = Invoke-RecoveryDismWimApply `
                -ImagePath $TestImage `
                -ImageIndex 2 `
                -ApplyPath $TestTarget

            $capability.Count | Should -Be 1
            $capability[0].IsMutating | Should -BeTrue
            $capability[0].Cancellation | Should -Be 'StageDependent'
            @($result).Count | Should -Be 1
            $result.ImageIndex | Should -Be 2
            $script:observedApplyProgressPreference | Should -Be 'SilentlyContinue'
            $ProgressPreference | Should -Be $previousPreference
            Should -Invoke Expand-WindowsImage -Times 1 -ParameterFilter {
                $ImagePath -eq $TestImage -and $Index -eq 2 -and
                $ApplyPath -eq $TestTarget -and $CheckIntegrity -and $Verify
            }
        }

        [System.IO.File]::WriteAllText((Join-Path $target 'keep.txt'), 'keep')
        InModuleScope Recovery.Imaging.Dism -Parameters @{
            TestImage = $image
            TestTarget = $target
        } {
            { Invoke-RecoveryDismWimApply `
                    -ImagePath $TestImage `
                    -ImageIndex 1 `
                    -ApplyPath $TestTarget } |
                Should -Throw '*must be empty*'
        }
    }
}
