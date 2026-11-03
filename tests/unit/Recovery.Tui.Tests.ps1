#Requires -Version 5.1

Describe 'Recovery.Tui' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Tui/Recovery.Tui.psd1') -Force

        function New-TestTuiContext {
            [pscustomobject]@{
                ContextVersion = '1.0'
                SessionId = [Guid]::NewGuid()
                PlatformRoot = [string]$root
                Configuration = @{}
                Environment = [pscustomobject]@{ IsWinPE = $false }
                Storage = @()
                Networking = @()
                Diagnostics = @()
                Providers = @()
                Modules = [pscustomobject]@{}
            }
        }
    }

    It 'defines the complete minimal navigation shell and no workflow custody' {
        $state = New-RecoveryTuiState -PlatformContext (New-TestTuiContext)

        $state.Pages.Id | Should -Be @(
            'home', 'storage', 'network', 'drivers', 'diagnostics', 'providers',
            'images', 'capture', 'deploy', 'boot-repair', 'layout', 'tools',
            'command-prompt', 'time', 'analytics', 'restore', 'browser'
        )
        @($state.Pages | Where-Object Wired).Id | Should -Be @(
            'home', 'storage', 'network', 'drivers', 'diagnostics', 'providers',
            'images', 'capture', 'deploy', 'boot-repair', 'layout', 'tools',
            'command-prompt', 'time', 'analytics', 'restore', 'browser'
        )
        $state.PSObject.Properties.Name | Should -Not -Contain 'Plan'
        $state.PSObject.Properties.Name | Should -Not -Contain 'Challenge'
        $state.PSObject.Properties.Name | Should -Not -Contain 'ConfirmationText'
    }

    It 'opens the browser only on selection and does not relaunch on refresh' {
        InModuleScope Recovery.Tui {
            Mock Write-Host {}
            Mock Read-Host {'1'}
            Mock Invoke-RecoveryCommand {
                [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{Tool='Chromium';ReturnedToTui=$true};Errors=@()}
            }
            $state=New-RecoveryTuiState -PlatformContext ([pscustomobject]@{ContextVersion='1.0';SessionId=[guid]::NewGuid()})
            $state.SelectedIndex=16
            [void](Invoke-RecoveryTuiAction -State $state -Action Open)
            $state.CurrentPageId | Should -Be browser
            $state.CurrentViewModel.Status | Should -Be Succeeded
            [void](Invoke-RecoveryTuiAction -State $state -Action Refresh)
            Should -Invoke Invoke-RecoveryCommand -Times 1 -Exactly -ParameterFilter {$Name -eq 'tools.browser'}
        }
    }
    It 'launches an explicitly selected saved browser profile and never one on its own' {
        InModuleScope Recovery.Tui {
            Mock Write-Host {}
            $script:answers=New-Object 'System.Collections.Generic.Queue[string]'
            foreach($answer in @('2','1')) {$script:answers.Enqueue($answer)}
            Mock Read-Host {$script:answers.Dequeue()}
            Mock Invoke-RecoveryCommand {
                [pscustomobject]@{Status='Succeeded';Errors=@();Data=[pscustomobject]@{SearchWarnings=@();Drives=@()
                    Profiles=@([pscustomobject]@{ProfileRoot='E:\RecoveryBrowser';FriendlyName='Tech';CanSelect=$true;DiskNumber=1;PartitionNumber=1})}}
            } -ParameterFilter {$Name -eq 'tools.browser.profiles'}
            Mock Invoke-RecoveryCommand {
                [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{Tool='Chromium';ReturnedToTui=$true};Errors=@()}
            } -ParameterFilter {$Name -eq 'tools.browser'}
            $state=New-RecoveryTuiState -PlatformContext ([pscustomobject]@{ContextVersion='1.0';SessionId=[guid]::NewGuid()})
            $state.SelectedIndex=16
            [void](Invoke-RecoveryTuiAction -State $state -Action Open)
            Should -Invoke Invoke-RecoveryCommand -Times 1 -Exactly -ParameterFilter {
                $Name -eq 'tools.browser' -and $Parameters.ProfileRoot -eq 'E:\RecoveryBrowser'
            }

            $script:answers.Clear();foreach($answer in @('2','')) {$script:answers.Enqueue($answer)}
            [void](Invoke-RecoveryTuiAction -State $state -Action Open)
            Should -Invoke Invoke-RecoveryCommand -Times 1 -Exactly -ParameterFilter {$Name -eq 'tools.browser'}
        }
    }
    It 'creates a saved browser profile only after drive, name and Y confirmation' {
        InModuleScope Recovery.Tui {
            Mock Write-Host {}
            $script:answers=New-Object 'System.Collections.Generic.Queue[string]'
            foreach($answer in @('2','N','1','Tech USB','N')) {$script:answers.Enqueue($answer)}
            Mock Read-Host {$script:answers.Dequeue()}
            Mock Invoke-RecoveryCommand {
                [pscustomobject]@{Status='Succeeded';Errors=@();Data=[pscustomobject]@{SearchWarnings=@();Profiles=@()
                    Drives=@([pscustomobject]@{Root='E:\';Label='VENTOY';FileSystem='exFAT';FreeBytes=8GB;DiskNumber=1;PartitionNumber=1;CanCreate=$true})}}
            } -ParameterFilter {$Name -eq 'tools.browser.profiles'}
            Mock Invoke-RecoveryCommand {
                [pscustomobject]@{Status='Succeeded';Errors=@();Data=[pscustomobject]@{ProfileRoot='E:\RecoveryBrowser'}}
            } -ParameterFilter {$Name -eq 'tools.browser.profile.create'}
            Mock Invoke-RecoveryCommand {
                [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{Tool='Chromium';ReturnedToTui=$true};Errors=@()}
            } -ParameterFilter {$Name -eq 'tools.browser'}
            $state=New-RecoveryTuiState -PlatformContext ([pscustomobject]@{ContextVersion='1.0';SessionId=[guid]::NewGuid()})
            $state.SelectedIndex=16
            [void](Invoke-RecoveryTuiAction -State $state -Action Open)
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter {$Name -eq 'tools.browser.profile.create'}
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter {$Name -eq 'tools.browser'}

            $script:answers.Clear();foreach($answer in @('2','N','1','Tech USB','Y')) {$script:answers.Enqueue($answer)}
            [void](Invoke-RecoveryTuiAction -State $state -Action Open)
            Should -Invoke Invoke-RecoveryCommand -Times 1 -Exactly -ParameterFilter {
                $Name -eq 'tools.browser.profile.create' -and $Parameters.Root -eq 'E:\' -and $Parameters.FriendlyName -eq 'Tech USB'
            }
            Should -Invoke Invoke-RecoveryCommand -Times 1 -Exactly -ParameterFilter {
                $Name -eq 'tools.browser' -and $Parameters.ProfileRoot -eq 'E:\RecoveryBrowser'
            }
        }
    }
    It 'shows the actionable browser failure reason' {
        InModuleScope Recovery.Tui {
            Mock Write-Host {}
            Mock Read-Host {'1'}
            Mock Invoke-RecoveryCommand {
                [pscustomobject]@{Status='Failed';Data=$null;Errors=@([pscustomobject]@{
                    Code='Browser.LaunchFailed';Message='The browser could not be opened.'
                    TechnicalDetails='Chromium is not included in this recovery image.';SuggestedAction=''
                })}
            }
            $state=New-RecoveryTuiState -PlatformContext ([pscustomobject]@{ContextVersion='1.0';SessionId=[guid]::NewGuid()})
            $state.SelectedIndex=16
            [void](Invoke-RecoveryTuiAction -State $state -Action Open)
            $state.CurrentViewModel.Lines -join ' ' | Should -Match 'Reason: Chromium is not included'
        }
    }
    It 'returns home and quits without adding workflow custody' {
        $state = New-RecoveryTuiState -PlatformContext (New-TestTuiContext)
        [void](Invoke-RecoveryTuiAction -State $state -Action Home)
        $state.CurrentPageId | Should -Be 'home'
        [void](Invoke-RecoveryTuiAction -State $state -Action Quit)
        $state.IsRunning | Should -BeFalse
        $state.ExitAction | Should -BeExactly 'Shutdown'
    }

    It 'opens one explicitly selected image repository through the command layer' {
        InModuleScope Recovery.Tui {
            Mock Read-Host { 'E:\RecoveryImages' }
            Mock Invoke-RecoveryCommand {
                [pscustomobject]@{
                    Status = 'Succeeded'
                    Data = [pscustomobject]@{
                        RepositoryId = 'repository-1'
                        RepositoryPath = 'E:\RecoveryImages'
                        Entries = @([pscustomobject]@{
                                ImageSetId = 'image-set-1'
                                State = 'Available'
                                FriendlyName = 'Workstation baseline'
                                CaptureType = 'WindowsVolumeCapture'
                                ImageFormat = 'WIM'
                                VerificationStatus = 'Verified'
                                Reason = $null
                            })
                    }
                }
            }
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{
                    ContextVersion='1.0'; SessionId=[Guid]::NewGuid()
                })
            $state.SelectedIndex = 6

            [void](Invoke-RecoveryTuiAction -State $state -Action Open)

            $state.CurrentPageId | Should -Be 'images'
            $state.CurrentViewModel.Status | Should -Be 'Succeeded'
            $state.CurrentViewModel.Lines -join ' ' |
                Should -Match 'Workstation baseline.*Verified'
            $state.LastImageRepositoryPath | Should -Be 'E:\RecoveryImages'
            Should -Invoke Read-Host -Times 1
            Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter {
                $Name -eq 'images.catalog' -and
                $Parameters.RepositoryPath -eq 'E:\RecoveryImages'
            }
        }
    }

    It 'cancels image catalog selection without calling the command layer' {
        InModuleScope Recovery.Tui {
            Mock Read-Host { '' }
            Mock Invoke-RecoveryCommand { [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{Repositories=@();SearchWarnings=@()}} }
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{
                    ContextVersion='1.0'; SessionId=[Guid]::NewGuid()
                })
            $state.SelectedIndex = 6

            [void](Invoke-RecoveryTuiAction -State $state -Action Open)

            $state.CurrentViewModel.Status | Should -Be 'Cancelled'
            $state.CurrentViewModel.Lines -join ' ' | Should -Match 'No files were read or changed'
            Should -Invoke Invoke-RecoveryCommand -Times 1 -Exactly -ParameterFilter { $Name -eq 'images.repositories' }
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter { $Name -ne 'images.repositories' }
        }
    }

    It 'shows the specific validation reason for a rejected capture simulation' {
        $page=[pscustomobject]@{Id='capture';Title='Capture';Wired=$true}
        $result=[pscustomobject]@{Status='Failed';Data=$null;Errors=@(
            [pscustomobject]@{
                Code='Simulation.InputRejected';Message='The simulation request was rejected.'
                TechnicalDetails='Destination disk identity is ambiguous.'
                SuggestedAction='Refresh storage and select again.'
            }
        )}
        $view=Get-RecoveryTuiViewModel -Page $page -CommandResult $result
        $view.Lines -join ' ' | Should -Match 'Reason: Destination disk identity is ambiguous'
    }

    It 'shows safe command-layer guidance when image cataloging fails' {
        InModuleScope Recovery.Tui {
            Mock Read-Host { 'E:\RecoveryImages' }
            Mock Invoke-RecoveryCommand {
                [pscustomobject]@{
                    Status = 'Failed'
                    Data = $null
                    Errors = @([pscustomobject]@{
                            Code = 'Images.CatalogFailed'
                            Message = 'The selected image repository could not be cataloged.'
                            SuggestedAction = 'Enter a path containing a valid repository marker.'
                            TechnicalDetails = 'sensitive implementation detail'
                        })
                }
            }
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{
                    ContextVersion='1.0'; SessionId=[Guid]::NewGuid()
                })
            $state.SelectedIndex = 6

            [void](Invoke-RecoveryTuiAction -State $state -Action Open)

            $text = $state.CurrentViewModel.Lines -join ' '
            $text | Should -Match 'Images\.CatalogFailed'
            $text | Should -Match 'valid repository marker'
            $text | Should -Not -Match 'sensitive implementation detail'
        }
    }

    It 'opens the single capture review after successful planning' -ForEach @(
        @{ CaptureAction = ''; ReviewCalls = 1 },
        @{ CaptureAction = 'E'; ReviewCalls = 1 },
        @{ CaptureAction = 'e'; ReviewCalls = 1 }
    ) {
        InModuleScope Recovery.Tui -Parameters @{
            CaptureAction = $CaptureAction; ReviewCalls = $ReviewCalls
        } {
            param($CaptureAction, $ReviewCalls)
            Mock Select-RecoveryTuiWindowsInstallation {
                [pscustomobject]@{ Installation=[pscustomobject]@{
                    RootPath='D:\OfflineWindows'; PartitionStableId='source-partition-id'
                    DiskStableId='source-disk-id'; SizeBytes=[UInt64]1000000
                }; Inventory=$null }
            }
            Mock Invoke-RecoveryTuiConfirmedCapture { $State }
            $script:readValues = @(
                'E:\RecoveryImages',
                'repository-disk-id',
                'repository-partition-id',
                'Workstation baseline',
                $CaptureAction
            )
            Mock Read-Host {
                if ($Prompt -like 'Priority*') { return '' }
                $value = $script:readValues[0]
                $script:readValues = @($script:readValues | Select-Object -Skip 1)
                return $value
            }
            Mock Invoke-RecoveryCommand {
                if ($Name -eq 'images.catalog') {
                    return [pscustomobject]@{
                        Status = 'Succeeded'; Errors = @()
                        Data = [pscustomobject]@{
                            RepositoryId = '11111111-1111-1111-1111-111111111111'
                            RepositoryPath = 'E:\RecoveryImages'
                            Entries = @()
                        }
                    }
                }
                if ($Name -eq 'capture.simulate') {
                    return [pscustomobject]@{
                        Status = 'Succeeded'; Errors = @()
                        Data = [pscustomobject]@{
                            OperationId = '22222222-2222-2222-2222-222222222222'
                            ProviderId = 'microsoft.dism'
                            Parameters = [pscustomobject]@{
                                Source = [pscustomobject]@{
                                    RootPath='D:\OfflineWindows'
                                    PartitionStableId='source-partition-id'
                                }
                                Repository = [pscustomobject]@{
                                    RepositoryId='11111111-1111-1111-1111-111111111111'
                                    RepositoryPath='E:\RecoveryImages'
                                }
                                Output = [pscustomobject]@{
                                    ImagePath='E:\RecoveryImages\.staging\op\images\windows.wim'
                                    FormatStrategy='SingleWim'
                                }
                            }
                            PlannedMutations = @([pscustomobject]@{
                                    Sequence=1;Action='CreateImageSetStagingDirectory'
                                    Source=$null;Target='E:\RecoveryImages\.staging\op'
                                })
                            Warnings = @('Execution requires a separate confirmation.')
                        }
                    }
                }
                throw "Unexpected command: $Name"
            }
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{
                    ContextVersion='1.0'; SessionId=[Guid]::NewGuid()
                })
            $state.SelectedIndex = 7

            [void](Invoke-RecoveryTuiAction -State $state -Action Open)

            $text = $state.CurrentViewModel.Lines -join ' '
            $state.CurrentPageId | Should -Be 'capture'
            $state.CurrentViewModel.Status | Should -Be 'Succeeded'
            $text | Should -Match 'SIMULATION ONLY'
            $text | Should -Match 'CreateImageSetStagingDirectory'
            $state.PSObject.Properties.Name | Should -Not -Contain 'Plan'
            $state.PSObject.Properties.Name | Should -Not -Contain 'Challenge'
            Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter {
                $Name -eq 'capture.simulate' -and
                $Parameters.Compression -eq 'Speed' -and
                $Parameters.CaptureType -eq 'WindowsVolumeCapture' -and
                $Parameters.SourceRoot -eq 'D:\OfflineWindows' -and
                $Parameters.SourceSizeBytes -eq [UInt64]1000000 -and
                $Parameters.RepositoryId -eq '11111111-1111-1111-1111-111111111111' -and
                $Parameters.ProviderId -eq 'microsoft.dism'
            }
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter {
                $Name -eq 'capture.execute' -or $Name -eq 'operation.confirmation'
            }
            Should -Invoke Invoke-RecoveryTuiConfirmedCapture -Times $ReviewCalls -Exactly
        }
    }

    It 'cancels capture planning before creating command-layer state' {
        InModuleScope Recovery.Tui {
            Mock Select-RecoveryTuiWindowsInstallation { $null }
            Mock Read-Host { '' }
            Mock Invoke-RecoveryCommand { throw 'must not run' }
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{
                    ContextVersion='1.0'; SessionId=[Guid]::NewGuid()
                })
            $state.SelectedIndex = 7

            [void](Invoke-RecoveryTuiAction -State $state -Action Open)

            $state.CurrentViewModel.Status | Should -Be 'Cancelled'
            $state.CurrentViewModel.Lines -join ' ' | Should -Match 'No plan was created or executed'
            Should -Invoke Invoke-RecoveryCommand -Times 0
        }
    }

    It 'creates a deployment plan and gates execution review on an explicit choice' -ForEach @(
        @{ Action=''; Reviews=0 }, @{ Action='E'; Reviews=1 }, @{ Action='e'; Reviews=0 }
    ) {
        InModuleScope Recovery.Tui -Parameters @{Action=$Action;Reviews=$Reviews} {
            param($Action, $Reviews)
            $imageSetId = '44444444-4444-4444-4444-444444444444'
            $script:readValues = @(
                'E:\RecoveryImages', $imageSetId, '1',
                'repository-disk-id', 'repository-partition-id',
                'target-disk-id', 'windows-partition-id', 'W:\',
                'system-partition-id', 'S:\', '', $Action
            )
            Mock Read-Host {
                $value = $script:readValues[0]
                $script:readValues = @($script:readValues | Select-Object -Skip 1)
                return $value
            }
            Mock Invoke-RecoveryTuiConfirmedDeployment { $State }
            Mock Invoke-RecoveryCommand {
                if ($Name -eq 'images.catalog') {
                    return [pscustomobject]@{
                        Status='Succeeded'; Errors=@()
                        Data=[pscustomobject]@{
                            RepositoryId='11111111-1111-1111-1111-111111111111'
                            RepositoryPath='E:\RecoveryImages'
                            Entries=@([pscustomobject]@{
                                    ImageSetId='44444444-4444-4444-4444-444444444444'
                                    State='Available'
                                    CaptureType='GeneralizedDeployment'
                                })
                        }
                    }
                }
                if ($Name -eq 'storage.inventory') {
                    return [pscustomobject]@{
                        Status='Succeeded'; Errors=@()
                        Data=[pscustomobject]@{
                            Disks=@(
                                [pscustomobject]@{
                                    StableId='repository-disk-id'; DiskNumber=3
                                    PartitionStyle='GPT'; SizeBytes=[UInt64]2000000
                                }
                                [pscustomobject]@{
                                    StableId='target-disk-id'; DiskNumber=4
                                    PartitionStyle='GPT'; SizeBytes=[UInt64]1000000
                                    AddressableForMutation=$true
                                    IsBoot=$false; IsSystem=$false
                                    IsOffline=$false; IsReadOnly=$false
                                }
                            )
                            Partitions=@(
                                [pscustomobject]@{
                                    StableId='repository-partition-id'; DiskNumber=3
                                    PartitionRole='BasicData'; SizeBytes=[UInt64]1500000
                                }
                                [pscustomobject]@{
                                    StableId='windows-partition-id'; DiskNumber=4
                                    PartitionRole='BasicData'; SizeBytes=[UInt64]800000
                                    AddressableForMutation=$true
                                    IsBoot=$false; IsSystem=$false
                                }
                                [pscustomobject]@{
                                    StableId='system-partition-id'; DiskNumber=4
                                    PartitionRole='EfiSystem'; SizeBytes=[UInt64]100000
                                    AddressableForMutation=$true
                                    IsBoot=$false; IsSystem=$false
                                }
                            )
                        }
                    }
                }
                if ($Name -eq 'deployment.simulate') {
                    return [pscustomobject]@{
                        Status='Succeeded'; Errors=@()
                        Data=[pscustomobject]@{
                            OperationId='55555555-5555-5555-5555-555555555555'
                            ProviderId='microsoft.dism'
                            Parameters=[pscustomobject]@{
                                Source=[pscustomobject]@{
                                    ImageSetId='44444444-4444-4444-4444-444444444444'
                                    ImageIndex=1; ImagePath='E:\RecoveryImages\set\windows.wim'
                                }
                                Target=[pscustomobject]@{
                                    DiskStableId='target-disk-id'
                                    WindowsPartitionStableId='windows-partition-id'
                                    WindowsRoot='W:\'
                                    SystemPartitionStableId='system-partition-id'
                                    SystemRoot='S:\'
                                }
                            }
                            PlannedMutations=@([pscustomobject]@{
                                    Sequence=1
                                    Action='ApplyImageToExistingWindowsPartition'
                                    Source='E:\RecoveryImages\set\windows.wim'
                                    Target='W:\'
                                })
                            Warnings=@('Execution requires a separate confirmation.')
                        }
                    }
                }
                throw "Unexpected command: $Name"
            }
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{
                    ContextVersion='1.0'; SessionId=[Guid]::NewGuid()
                })
            $state.SelectedIndex = 8

            [void](Invoke-RecoveryTuiAction -State $state -Action Open)

            $text = $state.CurrentViewModel.Lines -join ' '
            $state.CurrentPageId | Should -Be 'deploy'
            $state.CurrentViewModel.Status | Should -Be 'Succeeded'
            $text | Should -Match 'SIMULATION ONLY'
            $text | Should -Match 'ApplyImageToExistingWindowsPartition'
            $state.PSObject.Properties.Name | Should -Not -Contain 'Plan'
            $state.PSObject.Properties.Name | Should -Not -Contain 'Challenge'
            Should -Invoke Invoke-RecoveryTuiConfirmedDeployment -Times $Reviews -Exactly
            Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter {
                $Name -eq 'deployment.simulate' -and
                $Parameters.RepositoryDiskStableId -eq 'repository-disk-id' -and
                $Parameters.TargetDiskStableId -eq 'target-disk-id' -and
                $Parameters.TargetDiskSizeBytes -eq [UInt64]1000000 -and
                $Parameters.TargetWindowsPartitionSizeBytes -eq [UInt64]800000 -and
                $Parameters.ImageIndex -eq 1 -and
                $Parameters.ProviderId -eq 'microsoft.dism' -and
                -not $Parameters.AcknowledgeExistingWindowsReplacement
            }
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter {
                $Name -eq 'deployment.execute' -or
                $Name -eq 'operation.confirmation'
            }
        }
    }

    It 'rejects a deployment target absent from fresh storage inventory' {
        InModuleScope Recovery.Tui {
            $script:readValues = @(
                'E:\RecoveryImages',
                '44444444-4444-4444-4444-444444444444', '1',
                'repository-disk-id', 'repository-partition-id',
                'target-disk-id', 'windows-partition-id', 'W:\',
                'system-partition-id', 'S:\'
            )
            Mock Read-Host {
                $value = $script:readValues[0]
                $script:readValues = @($script:readValues | Select-Object -Skip 1)
                return $value
            }
            Mock Invoke-RecoveryCommand {
                if ($Name -eq 'images.catalog') {
                    return [pscustomobject]@{
                        Status='Succeeded'; Errors=@()
                        Data=[pscustomobject]@{
                            RepositoryId='11111111-1111-1111-1111-111111111111'
                            RepositoryPath='E:\RecoveryImages'
                            Entries=@([pscustomobject]@{
                                    ImageSetId='44444444-4444-4444-4444-444444444444'
                                    State='Available'
                                    CaptureType='GeneralizedDeployment'
                                })
                        }
                    }
                }
                [pscustomobject]@{
                    Status='Succeeded'; Errors=@()
                    Data=[pscustomobject]@{ Disks=@(); Partitions=@() }
                }
            }
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{
                    ContextVersion='1.0'; SessionId=[Guid]::NewGuid()
                })
            $state.SelectedIndex = 8

            [void](Invoke-RecoveryTuiAction -State $state -Action Open)

            $state.CurrentViewModel.Status | Should -Be 'Failed'
            $state.CurrentViewModel.Lines -join ' ' |
                Should -Match 'fresh storage inventory'
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter {
                $Name -eq 'deployment.simulate'
            }
        }
    }

    It 'cancels deployment planning before reading workflow inputs' {
        InModuleScope Recovery.Tui {
            Mock Select-RecoveryTuiWindowsInstallation { $null }
            Mock Read-Host { '' }
            Mock Invoke-RecoveryCommand { [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{Repositories=@();SearchWarnings=@()}} }
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{
                    ContextVersion='1.0'; SessionId=[Guid]::NewGuid()
                })
            $state.SelectedIndex = 8

            [void](Invoke-RecoveryTuiAction -State $state -Action Open)

            $state.CurrentViewModel.Status | Should -Be 'Cancelled'
            $state.CurrentViewModel.Lines -join ' ' |
                Should -Match 'No plan was created or executed'
            Should -Invoke Invoke-RecoveryCommand -Times 1 -Exactly -ParameterFilter { $Name -eq 'images.repositories' }
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter { $Name -ne 'images.repositories' }
        }
    }

    It 'diagnoses and displays a boot-repair plan without retaining or executing it' {
        InModuleScope Recovery.Tui {
            Mock Select-RecoveryTuiWindowsInstallation {
                $inventory = Recovery.Commands\Invoke-RecoveryCommand -Name 'storage.inventory' -Context $State.PlatformContext
                [pscustomobject]@{ Installation=[pscustomobject]@{
                    RootPath='D:\OfflineWindows'; PartitionStableId='windows-partition-id'
                    DiskStableId='target-disk-id'; DiskNumber=2; SizeBytes=1000000
                }; Inventory=$inventory.Data }
            }
            $script:readValues = @(
                '1'
            )
            Mock Read-Host {
                $value = $script:readValues[0]
                Mock Select-RecoveryTuiWindowsInstallation {
                $inventory = Recovery.Commands\Invoke-RecoveryCommand -Name 'storage.inventory' -Context $State.PlatformContext
                [pscustomobject]@{ Installation=[pscustomobject]@{
                    RootPath='D:\OfflineWindows'; PartitionStableId='windows-partition-id'
                    DiskStableId='target-disk-id'; DiskNumber=2; SizeBytes=1000000
                }; Inventory=$inventory.Data }
            }
            $script:readValues = @($script:readValues | Select-Object -Skip 1)
                return $value
            }
            Mock Invoke-RecoveryCommand {
                if ($Name -eq 'storage.inventory') {
                    return [pscustomobject]@{
                        Status='Succeeded'; Errors=@()
                        Data=[pscustomobject]@{
                            Disks=@([pscustomobject]@{
                                    StableId='target-disk-id'
                                    DiskNumber=2; PartitionStyle='GPT'
                                })
                            Partitions=@(
                                [pscustomobject]@{
                                    StableId='windows-partition-id'
                                    DiskNumber=2; PartitionRole='BasicData'
                                }
                                [pscustomobject]@{
                                    StableId='system-partition-id'
                                    DiskNumber=2; PartitionNumber=1; PartitionRole='EfiSystem'; AccessPaths=@('S:\')
                                }
                            )
                        }
                    }
                }
                if ($Name -eq 'boot-repair.diagnose') {
                    return [pscustomobject]@{
                        Status='Succeeded'; Errors=@()
                        Data=[pscustomobject]@{
                            SchemaId='winpe-recovery.boot-diagnosis'
                            State='Repairable'
                            RecommendedAction='RebuildUefiBootFiles'
                            Evidence=[pscustomobject]@{ BcdStorePresent=$false }
                        }
                    }
                }
                if ($Name -eq 'boot-repair.simulate') {
                    return [pscustomobject]@{
                        Status='Succeeded'; Errors=@()
                        Data=[pscustomobject]@{
                            OperationId='33333333-3333-3333-3333-333333333333'
                            ProviderId='microsoft.bcdboot'
                            Parameters=[pscustomobject]@{
                                Target=[pscustomobject]@{
                                    DiskStableId='target-disk-id'
                                    WindowsPartitionStableId='windows-partition-id'
                                    WindowsRoot='D:\OfflineWindows'
                                    SystemPartitionStableId='system-partition-id'
                                    SystemRoot='S:\'
                                }
                            }
                            PlannedMutations=@([pscustomobject]@{
                                    Sequence=1
                                    Action='CreateOrReplaceUefiBootFiles'
                                    Source='D:\OfflineWindows'
                                    Target='S:\'
                                })
                            Warnings=@('Separate verification is required.')
                        }
                    }
                }
                throw "Unexpected command: $Name"
            }
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{
                    ContextVersion='1.0'; SessionId=[Guid]::NewGuid()
                })
            $state.SelectedIndex = 9

            [void](Invoke-RecoveryTuiAction -State $state -Action Open)

            $text = $state.CurrentViewModel.Lines -join ' '
            $state.CurrentPageId | Should -Be 'boot-repair'
            $state.CurrentViewModel.Status | Should -Be 'Succeeded'
            $text | Should -Match 'SIMULATION ONLY'
            $text | Should -Match 'CreateOrReplaceUefiBootFiles'
            $state.PSObject.Properties.Name | Should -Not -Contain 'Plan'
            $state.PSObject.Properties.Name | Should -Not -Contain 'Challenge'
            Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter {
                $Name -eq 'boot-repair.diagnose' -and
                $Parameters.DiskStableId -eq 'target-disk-id' -and
                $Parameters.WindowsPartitionStableId -eq 'windows-partition-id' -and
                $Parameters.SystemPartitionStableId -eq 'system-partition-id' -and
                $Parameters.LayoutSnapshot.PartitionStyle -eq 'GPT' -and
                $Parameters.LayoutSnapshot.BootMode -eq 'UEFI'
            }
            Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter {
                $Name -eq 'boot-repair.simulate' -and
                $Parameters.ProviderId -eq 'microsoft.bcdboot' -and
                -not $Parameters.AcknowledgeBootConfigurationReplacement
            }
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter {
                $Name -eq 'boot-repair.execute' -or
                $Name -eq 'operation.confirmation'
            }
        }
    }

    It 'displays a non-repairable boot diagnosis without planning repair' {
        InModuleScope Recovery.Tui {
            Mock Select-RecoveryTuiWindowsInstallation {
                $inventory = Recovery.Commands\Invoke-RecoveryCommand -Name 'storage.inventory' -Context $State.PlatformContext
                [pscustomobject]@{ Installation=[pscustomobject]@{
                    RootPath='D:\OfflineWindows'; PartitionStableId='windows-partition-id'
                    DiskStableId='target-disk-id'; DiskNumber=2; SizeBytes=1000000
                }; Inventory=$inventory.Data }
            }
            $script:readValues = @(
                '1'
            )
            Mock Read-Host {
                $value = $script:readValues[0]
                Mock Select-RecoveryTuiWindowsInstallation {
                $inventory = Recovery.Commands\Invoke-RecoveryCommand -Name 'storage.inventory' -Context $State.PlatformContext
                [pscustomobject]@{ Installation=[pscustomobject]@{
                    RootPath='D:\OfflineWindows'; PartitionStableId='windows-partition-id'
                    DiskStableId='target-disk-id'; DiskNumber=2; SizeBytes=1000000
                }; Inventory=$inventory.Data }
            }
            $script:readValues = @($script:readValues | Select-Object -Skip 1)
                return $value
            }
            Mock Invoke-RecoveryCommand {
                if ($Name -eq 'storage.inventory') {
                    return [pscustomobject]@{
                        Status='Succeeded'; Errors=@()
                        Data=[pscustomobject]@{
                            Disks=@([pscustomobject]@{
                                    StableId='target-disk-id'
                                    DiskNumber=2; PartitionStyle='GPT'
                                })
                            Partitions=@(
                                [pscustomobject]@{
                                    StableId='windows-partition-id'
                                    DiskNumber=2; PartitionRole='BasicData'
                                }
                                [pscustomobject]@{
                                    StableId='system-partition-id'
                                    DiskNumber=2; PartitionNumber=1; PartitionRole='EfiSystem'; AccessPaths=@('S:\')
                                }
                            )
                        }
                    }
                }
                [pscustomobject]@{
                    Status='Succeeded'; Errors=@()
                    Data=[pscustomobject]@{
                        SchemaId='winpe-recovery.boot-diagnosis'
                        State='ArtifactsPresent'; RecommendedAction='None'
                        Reason='Artifacts are present; boot remains unverified.'
                        Evidence=[pscustomobject]@{
                            WindowsRoot='D:\OfflineWindows'
                            WindowsPartitionStableId='windows-partition-id'
                            SystemRoot='S:\'
                            SystemPartitionStableId='system-partition-id'
                            SystemHivePresent=$true; SoftwareHivePresent=$true
                            WindowsLoaderPresent=$true; BcdStorePresent=$true
                            UefiBootManagerPresent=$true
                        }
                    }
                }
            }
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{
                    ContextVersion='1.0'; SessionId=[Guid]::NewGuid()
                })
            $state.SelectedIndex = 9

            [void](Invoke-RecoveryTuiAction -State $state -Action Open)

            $state.CurrentViewModel.Lines -join ' ' |
                Should -Match 'READ-ONLY DIAGNOSIS.*ArtifactsPresent'
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter {
                $Name -eq 'boot-repair.simulate'
            }
        }
    }

    It 'does not simulate replacement of an existing BCD without exact acknowledgement' {
        InModuleScope Recovery.Tui {
            Mock Select-RecoveryTuiWindowsInstallation {
                $inventory = Recovery.Commands\Invoke-RecoveryCommand -Name 'storage.inventory' -Context $State.PlatformContext
                [pscustomobject]@{ Installation=[pscustomobject]@{
                    RootPath='D:\OfflineWindows'; PartitionStableId='windows-partition-id'
                    DiskStableId='target-disk-id'; DiskNumber=2; SizeBytes=1000000
                }; Inventory=$inventory.Data }
            }
            $script:readValues = @(
                '1', 'no'
            )
            Mock Read-Host {
                $value = $script:readValues[0]
                Mock Select-RecoveryTuiWindowsInstallation {
                $inventory = Recovery.Commands\Invoke-RecoveryCommand -Name 'storage.inventory' -Context $State.PlatformContext
                [pscustomobject]@{ Installation=[pscustomobject]@{
                    RootPath='D:\OfflineWindows'; PartitionStableId='windows-partition-id'
                    DiskStableId='target-disk-id'; DiskNumber=2; SizeBytes=1000000
                }; Inventory=$inventory.Data }
            }
            $script:readValues = @($script:readValues | Select-Object -Skip 1)
                return $value
            }
            Mock Invoke-RecoveryCommand {
                if ($Name -eq 'storage.inventory') {
                    return [pscustomobject]@{
                        Status='Succeeded'; Errors=@()
                        Data=[pscustomobject]@{
                            Disks=@([pscustomobject]@{
                                    StableId='target-disk-id'
                                    DiskNumber=2; PartitionStyle='GPT'
                                })
                            Partitions=@(
                                [pscustomobject]@{
                                    StableId='windows-partition-id'
                                    DiskNumber=2; PartitionRole='BasicData'
                                }
                                [pscustomobject]@{
                                    StableId='system-partition-id'
                                    DiskNumber=2; PartitionNumber=1; PartitionRole='EfiSystem'; AccessPaths=@('S:\')
                                }
                            )
                        }
                    }
                }
                [pscustomobject]@{
                    Status='Succeeded'; Errors=@()
                    Data=[pscustomobject]@{
                        SchemaId='winpe-recovery.boot-diagnosis'
                        State='Repairable'
                        RecommendedAction='RebuildUefiBootFiles'
                        Evidence=[pscustomobject]@{ BcdStorePresent=$true }
                    }
                }
            }
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{
                    ContextVersion='1.0'; SessionId=[Guid]::NewGuid()
                })
            $state.SelectedIndex = 9

            [void](Invoke-RecoveryTuiAction -State $state -Action Open)

            $state.CurrentViewModel.Status | Should -Be 'Cancelled'
            $state.CurrentViewModel.Lines -join ' ' |
                Should -Match 'existing BCD store was not acknowledged'
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter {
                $Name -eq 'boot-repair.simulate'
            }
        }
    }

    It 'rejects a boot-repair pairing absent from fresh storage inventory' {
        InModuleScope Recovery.Tui {
            Mock Select-RecoveryTuiWindowsInstallation {
                $inventory = Recovery.Commands\Invoke-RecoveryCommand -Name 'storage.inventory' -Context $State.PlatformContext
                [pscustomobject]@{ Installation=[pscustomobject]@{
                    RootPath='D:\OfflineWindows'; PartitionStableId='windows-partition-id'
                    DiskStableId='target-disk-id'; DiskNumber=2; SizeBytes=1000000
                }; Inventory=$inventory.Data }
            }
            $script:readValues = @(
                '1'
            )
            Mock Read-Host {
                $value = $script:readValues[0]
                Mock Select-RecoveryTuiWindowsInstallation {
                $inventory = Recovery.Commands\Invoke-RecoveryCommand -Name 'storage.inventory' -Context $State.PlatformContext
                [pscustomobject]@{ Installation=[pscustomobject]@{
                    RootPath='D:\OfflineWindows'; PartitionStableId='windows-partition-id'
                    DiskStableId='target-disk-id'; DiskNumber=2; SizeBytes=1000000
                }; Inventory=$inventory.Data }
            }
            $script:readValues = @($script:readValues | Select-Object -Skip 1)
                return $value
            }
            Mock Invoke-RecoveryCommand {
                [pscustomobject]@{
                    Status='Succeeded'; Errors=@()
                    Data=[pscustomobject]@{ Disks=@(); Partitions=@() }
                }
            }
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{
                    ContextVersion='1.0'; SessionId=[Guid]::NewGuid()
                })
            $state.SelectedIndex = 9

            [void](Invoke-RecoveryTuiAction -State $state -Action Open)

            $state.CurrentViewModel.Status | Should -Be 'Failed'
            $state.CurrentViewModel.Lines -join ' ' |
                Should -Match 'No accessible EFI partition'
            Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter {
                $Name -eq 'storage.inventory'
            }
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter {
                $Name -eq 'boot-repair.diagnose' -or
                $Name -eq 'boot-repair.simulate'
            }
        }
    }

    It 'cancels boot-repair diagnosis before calling the command layer' {
        InModuleScope Recovery.Tui {
            Mock Select-RecoveryTuiWindowsInstallation { $null }
            Mock Read-Host { '' }
            Mock Invoke-RecoveryCommand { throw 'must not run' }
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{
                    ContextVersion='1.0'; SessionId=[Guid]::NewGuid()
                })
            $state.SelectedIndex = 9

            [void](Invoke-RecoveryTuiAction -State $state -Action Open)

            $state.CurrentViewModel.Status | Should -Be 'Cancelled'
            $state.CurrentViewModel.Lines -join ' ' |
                Should -Match 'No plan was created or executed'
            Should -Invoke Invoke-RecoveryCommand -Times 0
        }
    }

    It 'creates and displays a destructive layout plan without retaining or executing it' {
        InModuleScope Recovery.Tui {
            $imageSetId = '66666666-6666-6666-6666-666666666666'
            $script:readValues = @(
                'E:\RecoveryImages', $imageSetId, 'target-disk-id'
            )
            Mock Read-Host {
                $value = $script:readValues[0]
                $script:readValues = @($script:readValues | Select-Object -Skip 1)
                return $value
            }
            Mock Invoke-RecoveryCommand {
                if ($Name -eq 'images.catalog') {
                    return [pscustomobject]@{
                        Status='Succeeded'; Errors=@()
                        Data=[pscustomobject]@{
                            RepositoryPath='E:\RecoveryImages'
                            Entries=@([pscustomobject]@{
                                    ImageSetId='66666666-6666-6666-6666-666666666666'
                                    State='Available'
                                })
                        }
                    }
                }
                if ($Name -eq 'images.layout') {
                    return [pscustomobject]@{
                        Status='Succeeded'; Errors=@()
                        Data=[pscustomobject]@{
                            SchemaId='winpe-recovery.image-set-layout'
                            SchemaVersion='1.0'; ImageSetId=$imageSetId
                            LayoutKind='SemanticDisk'; BootMode='UEFI'
                            PartitionStyle='GPT'
                            Partitions=@(
                                [pscustomobject]@{
                                    Order=1; Role='EFI'
                                    SizeBytes=[UInt64]100000000
                                    Filesystem='FAT32'
                                }
                                [pscustomobject]@{
                                    Order=2; Role='MSR'
                                    SizeBytes=[UInt64]16000000
                                    Filesystem=$null
                                }
                                [pscustomobject]@{
                                    Order=3; Role='Windows'
                                    SizeBytes=[UInt64]700000000
                                    Filesystem='NTFS'
                                }
                            )
                        }
                    }
                }
                if ($Name -eq 'storage.inventory') {
                    return [pscustomobject]@{
                        Status='Succeeded'; Errors=@()
                        Data=[pscustomobject]@{
                            Disks=@([pscustomobject]@{
                                    StableId='target-disk-id'; DiskNumber=5
                                    SizeBytes=[UInt64]1000000000
                                    PartitionStyle='GPT'
                                    IsBoot=$false; IsSystem=$false
                                    IsReadOnly=$false; IsOffline=$false
                                    AddressableForMutation=$true
                                })
                            Partitions=@([pscustomobject]@{
                                    StableId='old-partition-id'; DiskNumber=5
                                    OffsetBytes=[UInt64]1048576
                                    SizeBytes=[UInt64]500000000
                                    Type='Basic'
                                })
                        }
                    }
                }
                if ($Name -eq 'layout.simulate') {
                    return [pscustomobject]@{
                        Status='Succeeded'; Errors=@()
                        Data=[pscustomobject]@{
                            OperationId='77777777-7777-7777-7777-777777777777'
                            ProviderId='microsoft.storage'
                            Parameters=[pscustomobject]@{
                                ImageSetId=$imageSetId
                                Target=[pscustomobject]@{
                                    DiskStableId='target-disk-id'
                                    SizeBytes=[UInt64]1000000000
                                }
                                PlannedPartitions=@(
                                    [pscustomobject]@{
                                        Order=1; Role='EFI'
                                        SizeBytes=[UInt64]100000000
                                        Filesystem='FAT32'
                                    }
                                    [pscustomobject]@{
                                        Order=2; Role='MSR'
                                        SizeBytes=[UInt64]16000000
                                        Filesystem=$null
                                    }
                                    [pscustomobject]@{
                                        Order=3; Role='Windows'
                                        SizeBytes=[UInt64]700000000
                                        Filesystem='NTFS'
                                    }
                                )
                                AllocatedBytes=[UInt64]816000000
                                UnallocatedBytes=[UInt64]184000000
                            }
                            PlannedMutations=@(
                                [pscustomobject]@{
                                    Sequence=1; Action='ClearSelectedDisk'
                                    Target='target-disk-id'
                                }
                                [pscustomobject]@{
                                    Sequence=2; Action='InitializeSelectedDiskGpt'
                                    Target='target-disk-id'
                                }
                            )
                            Warnings=@('This plan destroys every partition and all data.')
                        }
                    }
                }
                throw "Unexpected command: $Name"
            }
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{
                    ContextVersion='1.0'; SessionId=[Guid]::NewGuid()
                })
            $state.SelectedIndex = 10

            [void](Invoke-RecoveryTuiAction -State $state -Action Open)

            $text = $state.CurrentViewModel.Lines -join ' '
            $state.CurrentPageId | Should -Be 'layout'
            $state.CurrentViewModel.Status | Should -Be 'Succeeded'
            $text | Should -Match 'SIMULATION ONLY - NO DISK WAS ERASED'
            $text | Should -Match 'DESTRUCTIVE PLAN'
            $text | Should -Match 'ClearSelectedDisk'
            $state.PSObject.Properties.Name | Should -Not -Contain 'Plan'
            $state.PSObject.Properties.Name | Should -Not -Contain 'Challenge'
            Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter {
                $Name -eq 'layout.simulate' -and
                $Parameters.TargetDiskStableId -eq 'target-disk-id' -and
                $Parameters.TargetDiskSnapshot.SizeBytes -eq
                    [UInt64]1000000000 -and
                $Parameters.ImageSetId -eq [Guid]$imageSetId -and
                $Parameters.ProviderId -eq 'microsoft.storage'
            }
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter {
                $Name -eq 'layout.execute' -or
                $Name -eq 'operation.confirmation'
            }
        }
    }

    It 'rejects an unsafe layout target before simulation' {
        InModuleScope Recovery.Tui {
            $imageSetId = '66666666-6666-6666-6666-666666666666'
            $script:readValues = @(
                'E:\RecoveryImages', $imageSetId, 'target-disk-id'
            )
            Mock Read-Host {
                $value = $script:readValues[0]
                $script:readValues = @($script:readValues | Select-Object -Skip 1)
                return $value
            }
            Mock Invoke-RecoveryCommand {
                if ($Name -eq 'images.catalog') {
                    return [pscustomobject]@{
                        Status='Succeeded'; Errors=@()
                        Data=[pscustomobject]@{
                            RepositoryPath='E:\RecoveryImages'
                            Entries=@([pscustomobject]@{
                                    ImageSetId=$imageSetId; State='Available'
                                })
                        }
                    }
                }
                if ($Name -eq 'images.layout') {
                    return [pscustomobject]@{
                        Status='Succeeded'; Errors=@()
                        Data=[pscustomobject]@{ LayoutKind='SemanticDisk' }
                    }
                }
                [pscustomobject]@{
                    Status='Succeeded'; Errors=@()
                    Data=[pscustomobject]@{
                        Disks=@([pscustomobject]@{
                                StableId='target-disk-id'; DiskNumber=5
                                IsBoot=$true; IsSystem=$false
                                IsReadOnly=$false; IsOffline=$false
                                AddressableForMutation=$true
                            })
                        Partitions=@()
                    }
                }
            }
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{
                    ContextVersion='1.0'; SessionId=[Guid]::NewGuid()
                })
            $state.SelectedIndex = 10

            [void](Invoke-RecoveryTuiAction -State $state -Action Open)

            $state.CurrentViewModel.Status | Should -Be 'Failed'
            $state.CurrentViewModel.Lines -join ' ' | Should -Match 'unsafe'
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter {
                $Name -eq 'layout.simulate'
            }
        }
    }

    It 'cancels layout planning before reading repository content' {
        InModuleScope Recovery.Tui {
            Mock Read-Host { '' }
            Mock Invoke-RecoveryCommand { [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{Repositories=@();SearchWarnings=@()}} }
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{
                    ContextVersion='1.0'; SessionId=[Guid]::NewGuid()
                })
            $state.SelectedIndex = 10

            [void](Invoke-RecoveryTuiAction -State $state -Action Open)

            $state.CurrentViewModel.Status | Should -Be 'Cancelled'
            $state.CurrentViewModel.Lines -join ' ' |
                Should -Match 'No plan was created or executed'
            Should -Invoke Invoke-RecoveryCommand -Times 1 -Exactly -ParameterFilter { $Name -eq 'images.repositories' }
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter { $Name -ne 'images.repositories' }
        }
    }

    It 'executes selected driver recovery on the first Enter action' {
        InModuleScope Recovery.Tui {
            Mock Invoke-RecoveryTuiAutomaticDriverRecovery { param($State); $State }
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{
                    ContextVersion='1.0';SessionId=[Guid]::NewGuid()
                })
            $state.SelectedIndex = 3

            [void](Invoke-RecoveryTuiAction -State $state -Action Open)

            Should -Invoke Invoke-RecoveryTuiAutomaticDriverRecovery -Times 1
        }
    }

    It 'opens the diagnostic shell only through its command-layer page' {
        Mock -ModuleName Recovery.Tui Invoke-RecoveryCommand {
            [pscustomobject]@{ Status='Succeeded'; Data=[pscustomobject]@{ ProcessId=4242; ContextInherited=$false } }
        }
        $state = New-RecoveryTuiState -PlatformContext (New-TestTuiContext)
        [void](Set-RecoveryTuiPage -State $state -PageId tools)
        $state.CurrentViewModel.Status | Should -Be 'Succeeded'
        $state.CurrentViewModel.Lines -join ' ' | Should -Match 'ProcessId: 4242'
        Should -Invoke -ModuleName Recovery.Tui Invoke-RecoveryCommand -Times 1 `
            -ParameterFilter { $Name -eq 'platform.diagnostic-shell' }
    }

    It 'opens Command Prompt only through its command-layer page' {
        Mock -ModuleName Recovery.Tui Invoke-RecoveryCommand {
            [pscustomobject]@{ Status='Succeeded'; Data=[pscustomobject]@{ ProcessId=4343; ReturnedToTui=$true } }
        }
        $state = New-RecoveryTuiState -PlatformContext (New-TestTuiContext)
        [void](Set-RecoveryTuiPage -State $state -PageId command-prompt)
        $state.CurrentViewModel.Status | Should -Be 'Succeeded'
        $state.CurrentViewModel.Lines -join ' ' | Should -Match 'ReturnedToTui: True'
        Should -Invoke -ModuleName Recovery.Tui Invoke-RecoveryCommand -Times 1 `
            -ParameterFilter { $Name -eq 'platform.command-shell' }
    }

    It 'auto-selects the only analytics destination without an acknowledgement input' {
        InModuleScope Recovery.Tui {
            Mock Read-Host { throw 'The only destination must not prompt.' }
            Mock Invoke-RecoveryCommand {
                if ($Name -eq 'analytics.destinations') {
                    return [pscustomobject]@{
                        Status = 'Succeeded'
                        Data = [pscustomobject]@{ Candidates = @([pscustomobject]@{
                                    SuggestedDirectory = 'E:\RecoveryAnalytics'
                                }) }
                    }
                }
                [pscustomobject]@{
                    Status = 'Succeeded'
                    Data = [pscustomobject]@{ Evidence = [pscustomobject]@{
                            JsonPath='E:\RecoveryAnalytics\dump.json'
                            TextPath='E:\RecoveryAnalytics\dump.txt'
                            DiscoveryJsonPath='E:\RecoveryAnalytics\discovery.json'
                        } }
                }
            }
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{
                    ContextVersion='1.0'; SessionId=[Guid]::NewGuid()
                })

            [void](Invoke-RecoveryTuiAnalyticsDump -State $state)

            $state.CurrentViewModel.Status | Should -Be 'Succeeded'
            $state.CurrentViewModel.Lines -join ' ' | Should -Match '\[OK\] AnalyticsSaved'
            $state.LastOperationResult.Status | Should -Be 'OK'
            Should -Invoke Read-Host -Times 0
            Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter {
                $Name -eq 'analytics.dump' -and
                $Parameters.EvidenceDirectory -eq 'E:\RecoveryAnalytics'
            }
        }
    }

    It 'starts selected driver recovery directly with no destructive confirmation' {
        InModuleScope Recovery.Tui {
            Mock Read-Host { 'E:\NIC' }
            Mock Write-Host {}
            Mock Invoke-RecoveryCommand {
                if ($Name -eq 'drivers.offline.discover') {
                    return [pscustomobject]@{ Status='Succeeded'; Errors=@(); Data=[pscustomobject]@{ Matches=@() } }
                }
                if ($Name -eq 'drivers.load.simulate') {
                    return [pscustomobject]@{
                        Status = 'Succeeded'; Errors = @()
                        Data = [pscustomobject]@{
                            OperationId = [Guid]::NewGuid()
                            PlannedMutations = @([pscustomobject]@{
                                    Target = 'E:\NIC\nic.inf'
                                })
                        }
                    }
                }
                if ($Name -eq 'drivers.load.execute') { return [pscustomobject]@{
                    Status = 'Succeeded'; Errors = @()
                    Data = [pscustomobject]@{
                        AttemptedCount=1; SucceededCount=1; FailedCount=0
                        Results=@([pscustomobject]@{
                                Path='E:\NIC\nic.inf'; Succeeded=$true; ExitCode=0
                            })
                        }
                } }
                return [pscustomobject]@{ Status='Succeeded'; Errors=@()
                    Data=[pscustomobject]@{
                        DeviceFunctional=$true; Device='Intel Wi-Fi 6E AX210'
                        PnPCode=0; AfterInventory=[pscustomobject]@{
                            Adapters=@([pscustomobject]@{DriverVersion='23.1.0'})
                        }
                        Connectivity=[pscustomobject]@{
                            State='INTERNET';Transport='WIFI';PrimaryIPv4='10.0.0.17'
                            DefaultGateway='10.0.0.1';ExternalConnectivity=$true
                            DnsResolution=$true
                        }
                        Time=[pscustomobject]@{TimeSource='NetworkTime';TimestampsTrusted=$true}
                    }}
            }
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{
                    ContextVersion='1.0'; SessionId=[Guid]::NewGuid()
                })

            [void](Invoke-RecoveryTuiDriverLoad -State $state)

            $state.CurrentViewModel.Status | Should -Be 'Succeeded'
            $state.CurrentViewModel.Lines -join ' ' | Should -Match 'NETWORK_ADAPTER_RECOVERED'
            Should -Invoke Read-Host -Times 1
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter {
                $Name -eq 'operation.confirmation'
            }
            Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter {
                $Name -eq 'drivers.load.simulate' -and
                $Parameters.Path -eq 'E:\NIC'
            }
            Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter {
                $Name -eq 'drivers.load.execute' -and
                $Parameters.ContainsKey('Plan') -and
                -not $Parameters.ContainsKey('ConfirmationText')
            }
        }
    }

    It 'tries the next compatible candidate when drvload succeeds but the device fails' {
        InModuleScope Recovery.Tui {
            Mock Read-Host { 'E:\NIC' }
            Mock Write-Host {}
            $script:recoverCount = 0
            Mock Invoke-RecoveryCommand {
                if ($Name -eq 'drivers.offline.discover') {
                    return [pscustomobject]@{ Status='Succeeded'; Errors=@(); Data=[pscustomobject]@{ Matches=@() } }
                }
                if ($Name -eq 'drivers.load.simulate') {
                    $infFiles = if ($Parameters.Path -eq 'E:\NIC') {
                        @(
                            [pscustomobject]@{Path='E:\NIC\bad.inf';MatchedHardwareIds=@('PCI\VEN_8086&DEV_2725')}
                            [pscustomobject]@{Path='E:\NIC\good.inf';MatchedHardwareIds=@('PCI\VEN_8086&DEV_2725')}
                        )
                    } else { @([pscustomobject]@{Path=$Parameters.Path;MatchedHardwareIds=@('PCI\VEN_8086&DEV_2725')}) }
                    return [pscustomobject]@{
                        Status='Succeeded'; Errors=@()
                        Data=[pscustomobject]@{
                            OperationId=[Guid]::NewGuid()
                            Parameters=[pscustomobject]@{InfFiles=$infFiles}
                            PlannedMutations=@($infFiles | ForEach-Object {[pscustomobject]@{Target=$_.Path}})
                        }
                    }
                }
                if ($Name -eq 'drivers.load.execute') {
                    return [pscustomobject]@{Status='Succeeded'; Errors=@()
                        Data=[pscustomobject]@{
                            Status='Succeeded'; AttemptedCount=1
                            SucceededCount=1; FailedCount=0
                            Results=@([pscustomobject]@{
                                    Path='candidate.inf';Succeeded=$true;ExitCode=0})
                        }}
                }
                if ($Name -eq 'network.wifi.discover') {
                    return [pscustomobject]@{Status='Succeeded'; Errors=@()
                        Data=[pscustomobject]@{IsWireless=$false;Available=$false;Networks=@()}}
                }
                $script:recoverCount++
                $functional = $script:recoverCount -gt 1
                return [pscustomobject]@{Status='Succeeded'; Errors=@()
                    Data=[pscustomobject]@{
                        DeviceFunctional=$functional
                        Device='Intel Wi-Fi 6E AX210';PnPCode=$(if($functional){0}else{37})
                        AfterInventory=[pscustomobject]@{
                            Adapters=@([pscustomobject]@{DriverVersion='23.1.0'})
                            HardwareCandidates=@()
                        }
                        Connectivity=[pscustomobject]@{
                            State=$(if($functional){'INTERNET'}else{'LINK_ONLY'})
                            Transport='WIFI';PrimaryIPv4=$(if($functional){'10.0.0.17'}else{$null})
                            DefaultGateway=$(if($functional){'10.0.0.1'}else{$null})
                            ExternalConnectivity=$functional;DnsResolution=$functional
                        }
                        Time=[pscustomobject]@{
                            TimeSource='NetworkTime';TimestampsTrusted=$true}
                    }}
            }
            $context = [pscustomobject]@{
                ContextVersion='1.0';SessionId=[Guid]::NewGuid()
                PlatformRoot='X:\RecoveryPlatform';Configuration=@{}
                Environment=[pscustomobject]@{IsWinPE=$true}
                Storage=@();Diagnostics=@();Providers=@();Modules=[pscustomobject]@{}
                Time=[pscustomobject]@{TimeSource='OfflineWindows'}
                Networking=[pscustomobject]@{
                HardwareCandidates=@([pscustomobject]@{
                        Likelihood='LikelyNetworkAdapter';ProblemCode=28
                        HardwareIds=@('PCI\VEN_8086&DEV_2725')
                    })
                }
            }
            $state = New-RecoveryTuiState -PlatformContext $context

            [void](Invoke-RecoveryTuiDriverLoad -State $state)

            $state.CurrentViewModel.Lines -join ' ' |
                Should -Match 'DRIVER_LOADED_DEVICE_FAILED.*TryNextCompatibleCandidate.*NETWORK_ADAPTER_RECOVERED'
            $state.PlatformContext.Time.TimeSource | Should -Be 'NetworkTime'
            $state.NetworkConnectivity.State | Should -Be 'INTERNET'
            Should -Invoke Read-Host -Times 1
            Should -Invoke Invoke-RecoveryCommand -Times 2 -ParameterFilter {
                $Name -eq 'drivers.load.execute'
            }
            Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter {
                $Name -eq 'drivers.load.simulate' -and
                $Parameters.HardwareId -contains 'PCI\VEN_8086&DEV_2725'
            }
            Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter {
                $Name -eq 'network.recover' -and
                $Parameters.ConnectivityTarget -eq '1.1.1.1' -and
                $Parameters.DnsName -eq 'www.microsoft.com'
            }
        }
    }

    It 'uses one simple initiation for automatic driver recovery without confirmation tokens' {
        InModuleScope Recovery.Tui {
            Mock Read-Host { 'y' }
            Mock Write-Host {}
            Mock Invoke-RecoveryCommand {
                if ($Name -eq 'drivers.auto.recover') {
                    return [pscustomobject]@{Status='Succeeded';Errors=@();Data=[pscustomobject]@{
                        Status='Succeeded';TargetCount=1;RecoveredCount=1;FailedCount=0
                        Devices=@([pscustomobject]@{State='Recovered';Target=[pscustomobject]@{
                            FriendlyName='Storage Controller';InstanceId='PCI\TARGET';Category='Storage'}
                            Candidates=@([pscustomobject]@{Path='C:\driver.inf'})
                            Attempts=@([pscustomobject]@{AttemptNumber=1;VerificationSucceeded=$true;DrvloadSucceeded=$true})})
                    }}
                }
                throw "Unexpected command $Name"
            }
            $state=New-RecoveryTuiState -PlatformContext ([pscustomobject]@{
                ContextVersion='1.0';SessionId=[Guid]::NewGuid()
            })
            [void](Invoke-RecoveryTuiAutomaticDriverRecovery -State $state)
            $state.CurrentViewModel.Status | Should -Be 'Succeeded'
            $state.CurrentViewModel.Lines -join ' ' | Should -Match 'device started'
            Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter {$Name -eq 'drivers.auto.recover'}
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter {$Name -eq 'operation.confirmation'}
            Should -Invoke Read-Host -Times 1
        }
    }

    It 'falls back to explicit driver load when automatic recovery leaves targets unresolved' {
        InModuleScope Recovery.Tui {
            Mock Read-Host { 'y' }
            Mock Write-Host {}
            Mock Invoke-RecoveryTuiDriverLoad { param($State); $State.CurrentViewModel = [pscustomobject]@{
                    PageId='drivers'; Title='Load / Inventory Drivers'; Status='Succeeded'; Lines=@()
                }; $State }
            Mock Invoke-RecoveryCommand {
                if ($Name -eq 'drivers.auto.recover') {
                    return [pscustomobject]@{Status='SucceededWithWarnings';Errors=@();Data=[pscustomobject]@{
                        Status='SucceededWithWarnings';TargetCount=1;RecoveredCount=0;FailedCount=1
                        Devices=@([pscustomobject]@{State='CandidatesExhausted';Target=[pscustomobject]@{
                            FriendlyName='Network Controller';InstanceId='PCI\NET';Category='Network'}
                            Candidates=@();Attempts=@()})
                    }}
                }
                throw "Unexpected command $Name"
            }
            $state=New-RecoveryTuiState -PlatformContext ([pscustomobject]@{
                ContextVersion='1.0';SessionId=[Guid]::NewGuid()
            })

            [void](Invoke-RecoveryTuiAutomaticDriverRecovery -State $state)

            Should -Invoke Invoke-RecoveryTuiDriverLoad -Times 1
        }
    }

    It 'previews an all-drives search and loads drivers only after the technician confirms' {
        InModuleScope Recovery.Tui {
            $script:readValues = @('u', 'y')
            Mock Read-Host {
                $value = $script:readValues[0]
                $script:readValues = @($script:readValues | Select-Object -Skip 1)
                return $value
            }
            Mock Write-Host {}
            Mock Invoke-RecoveryCommand {
                if ($Name -eq 'drivers.external.sources') {
                    return [pscustomobject]@{Status='Succeeded';Errors=@();Data=[pscustomobject]@{Sources=@(
                        [pscustomobject]@{Root='E:\';Label='VENTOY';FileSystem='exFAT';SizeBytes=32GB;IsExternal=$true})}}
                }
                if ($Name -eq 'drivers.external.search') {
                    return [pscustomobject]@{Status='Succeeded';Errors=@();Data=[pscustomobject]@{
                        Status='Searched';InfFilesScanned=40;MatchCount=1;Warnings=@();SearchRoots=@('E:')
                        DeviceTargets=@([pscustomobject]@{InstanceId='PCI\STORAGE';FriendlyName='Intel RST Controller';Category='Storage'})
                        Matches=@([pscustomobject]@{TargetInstanceId='PCI\STORAGE';Path='E:\Drivers\RST\iaStorVD.inf';MatchKind='ExactHardwareId'})}}
                }
                if ($Name -eq 'drivers.auto.recover') {
                    return [pscustomobject]@{Status='Succeeded';Errors=@();Data=[pscustomobject]@{
                        Status='Succeeded';TargetCount=1;RecoveredCount=1;FailedCount=0
                        Devices=@([pscustomobject]@{State='Recovered';Target=[pscustomobject]@{
                            FriendlyName='Intel RST Controller';InstanceId='PCI\STORAGE';Category='Storage'}
                            Candidates=@([pscustomobject]@{Path='E:\Drivers\RST\iaStorVD.inf'})
                            Attempts=@([pscustomobject]@{AttemptNumber=1;VerificationSucceeded=$true;DrvloadSucceeded=$true})})}}
                }
                throw "Unexpected command $Name"
            }
            $state=New-RecoveryTuiState -PlatformContext ([pscustomobject]@{ContextVersion='1.0';SessionId=[Guid]::NewGuid()})
            [void](Invoke-RecoveryTuiAutomaticDriverRecovery -State $state)
            $state.CurrentViewModel.Status | Should -Be 'Succeeded'
            $state.CurrentViewModel.Lines -join ' ' | Should -Match 'Storage driver loaded'
            Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter {
                $Name -eq 'drivers.external.search' -and $Parameters.SearchAllDrives -eq $true
            }
            Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter {
                $Name -eq 'drivers.auto.recover' -and $Parameters.SearchAllDrives -eq $true
            }
        }
    }

    It 'loads nothing from the all-drives search when the technician declines the preview' {
        InModuleScope Recovery.Tui {
            $script:readValues = @('u', 'n')
            Mock Read-Host {
                $value = $script:readValues[0]
                $script:readValues = @($script:readValues | Select-Object -Skip 1)
                return $value
            }
            Mock Write-Host {}
            Mock Invoke-RecoveryCommand {
                if ($Name -eq 'drivers.external.sources') {
                    return [pscustomobject]@{Status='Succeeded';Errors=@();Data=[pscustomobject]@{Sources=@(
                        [pscustomobject]@{Root='E:\';Label='USB';FileSystem='FAT32';SizeBytes=8GB;IsExternal=$true})}}
                }
                if ($Name -eq 'drivers.external.search') {
                    return [pscustomobject]@{Status='Succeeded';Errors=@();Data=[pscustomobject]@{
                        Status='Searched';InfFilesScanned=5;MatchCount=1;Warnings=@();SearchRoots=@('E:')
                        DeviceTargets=@([pscustomobject]@{InstanceId='PCI\S';FriendlyName='Storage';Category='Storage'})
                        Matches=@([pscustomobject]@{TargetInstanceId='PCI\S';Path='E:\a\b.inf';MatchKind='ExactHardwareId'})}}
                }
                throw "Unexpected command $Name"
            }
            $state=New-RecoveryTuiState -PlatformContext ([pscustomobject]@{ContextVersion='1.0';SessionId=[Guid]::NewGuid()})
            [void](Invoke-RecoveryTuiAutomaticDriverRecovery -State $state)
            Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter {$Name -eq 'drivers.auto.recover'}
        }
    }

    It 'reports when no drive can be searched' {
        InModuleScope Recovery.Tui {
            Mock Read-Host { 'u' }
            Mock Write-Host {}
            Mock Invoke-RecoveryCommand {
                [pscustomobject]@{Status='Failed';Data=$null;Errors=@([pscustomobject]@{Message='No searchable drives were found.';TechnicalDetails=''})}
            }
            $state=New-RecoveryTuiState -PlatformContext ([pscustomobject]@{ContextVersion='1.0';SessionId=[Guid]::NewGuid()})
            [void](Invoke-RecoveryTuiAutomaticDriverRecovery -State $state)
            $state.CurrentViewModel.Status | Should -Be 'Failed'
            $state.CurrentViewModel.Lines -join ' ' | Should -Match 'No searchable drives'
        }
    }

    It 'offers Wi-Fi association before recovering a driver-loaded wireless adapter' {
        InModuleScope Recovery.Tui {
            $script:readValues = @('E:\NIC', '1', 'fixture-only')
            Mock Read-Host {
                $value = $script:readValues[0]
                $script:readValues = @($script:readValues | Select-Object -Skip 1)
                return $value
            }
            Mock Write-Host {}
            Mock Invoke-RecoveryCommand {
                if ($Name -eq 'drivers.offline.discover') {
                    return [pscustomobject]@{ Status='Succeeded'; Errors=@(); Data=[pscustomobject]@{ Matches=@() } }
                }
                if ($Name -eq 'drivers.load.simulate') {
                    return [pscustomobject]@{
                        Status = 'Succeeded'; Errors = @()
                        Data = [pscustomobject]@{
                            OperationId = [Guid]::NewGuid()
                            PlannedMutations = @([pscustomobject]@{ Target = 'E:\NIC\nic.inf' })
                        }
                    }
                }
                if ($Name -eq 'drivers.load.execute') {
                    return [pscustomobject]@{
                        Status = 'Succeeded'; Errors = @()
                        Data = [pscustomobject]@{
                            AttemptedCount=1; SucceededCount=1; FailedCount=0
                            Results=@([pscustomobject]@{ Path='E:\NIC\nic.inf'; Succeeded=$true; ExitCode=0 })
                        }
                    }
                }
                if ($Name -eq 'network.wifi.discover') {
                    return [pscustomobject]@{
                        Status='Succeeded'; Errors=@()
                        Data=[pscustomobject]@{
                            IsWireless=$true; Available=$true
                            Networks=@('Lab WiFi', 'Guest WiFi')
                        }
                    }
                }
                return [pscustomobject]@{ Status='Succeeded'; Errors=@()
                    Data=[pscustomobject]@{
                        DeviceFunctional=$true; Device='Intel Wi-Fi 6E AX210'; PnPCode=0
                        AfterInventory=[pscustomobject]@{
                            Adapters=@([pscustomobject]@{DriverVersion='23.1.0'})
                        }
                        Connectivity=[pscustomobject]@{
                            State='INTERNET'; Transport='WIFI'; PrimaryIPv4='10.0.0.17'
                            DefaultGateway='10.0.0.1'; ExternalConnectivity=$true
                            DnsResolution=$true
                        }
                        Time=[pscustomobject]@{TimeSource='NetworkTime';TimestampsTrusted=$true}
                    }}
            }
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{
                    ContextVersion='1.0'; SessionId=[Guid]::NewGuid()
                })

            [void](Invoke-RecoveryTuiDriverLoad -State $state)

            $state.CurrentViewModel.Status | Should -Be 'Succeeded'
            Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter {
                $Name -eq 'network.wifi.discover'
            }
            Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter {
                $Name -eq 'network.recover' -and
                $Parameters.WifiSsid -eq 'Lab WiFi' -and
                $null -ne $Parameters.WifiPassphrase
            }
            ($state | ConvertTo-Json -Depth 8) | Should -Not -Match 'fixture-only'
        }
    }

    It 'dispatches a functional page only through the command layer' {
        Mock -ModuleName Recovery.Tui Invoke-RecoveryCommand {
            [pscustomobject]@{
                Status = 'Succeeded'
                Data = [pscustomobject]@{
                    DetectedAtUtc = [DateTime]'2026-09-06T04:34:17Z'
                    Disks = @([pscustomobject]@{ DiskNumber=4; BusType='USB'; SizeBytes=[UInt64]250047627264; PartitionStyle='MBR'; FriendlyName='USB SanDisk 3.2Gen1'; HealthStatus='Healthy'; OperationalStatus=@('Online'); IdentityKind='UniqueId'; StableId='USBSTOR\second'; SerialNumber='0901'; SafetyFlags=@() })
                    Partitions = @([pscustomobject]@{ DiskNumber=4; PartitionNumber=1; AccessPaths=@('I:\'); FileSystem='exFAT'; SizeBytes=[UInt64]250013024256; SizeRemainingBytes=[UInt64]223587467264; VolumeHealthStatus='Warning'; VolumeOperationalStatus=@('Full Repair Needed'); StableId=$null; SafetyFlags=@('MissingStableIdentity','VolumeHealthNotHealthy') })
                }
            }
        }
        $state = New-RecoveryTuiState -PlatformContext (New-TestTuiContext)

        [void](Set-RecoveryTuiPage -State $state -PageId storage)

        $state.CurrentViewModel.Status | Should -Be 'Succeeded'
        $state.CurrentViewModel.Lines -join "`n" | Should -Match 'D4\s+USB.*SanDisk'
        $state.CurrentViewModel.Lines -join "`n" | Should -Match 'P1 I:\\ exFAT.*Full Repair Needed'
        $state.CurrentViewModel.Lines -join "`n" | Should -Match 'USBSTOR\\second'
        Should -Invoke -ModuleName Recovery.Tui Invoke-RecoveryCommand `
            -Times 1 -ParameterFilter {
                $Name -eq 'storage.inventory' -and $Context -eq $state.PlatformContext
            }
    }

    It 'renders a fixed-width ASCII-only screen without a console' {
        $state = New-RecoveryTuiState -PlatformContext (New-TestTuiContext)
        $state.CurrentViewModel = [pscustomobject]@{
            Title = 'Home / Platform Status'
            Status = 'Succeeded'
            Lines = @('Session is ready.')
        }

        $screen = @(Format-RecoveryTuiScreen -State $state -Width 60)

        $screen[0].Length | Should -Be 60
        $screen -join "`n" | Should -Match 'WinPE Recovery Platform'
        $screen -join "`n" | Should -Match '>\s+1\. Home / Platform Status'
        $screen -join "`n" | Should -Match 'Session is ready\.'
        $screen -join "`n" | Should -Not -Match '[^\x00-\x7F]'
    }

    It 'keeps actual network state clock trust and latest operation in every frame' {
        $context = New-TestTuiContext
        $context | Add-Member -NotePropertyName Time -NotePropertyValue `
            ([pscustomobject]@{TimestampsTrusted=$false}) -Force
        $context | Add-Member -NotePropertyName NetworkConnectivity -NotePropertyValue `
            ([pscustomobject]@{State='INTERNET';Transport='WIRED';PrimaryIPv4='10.0.0.17'}) -Force
        $state = New-RecoveryTuiState -PlatformContext $context
        $state.LastOperationResult = [pscustomobject]@{
            Name='LastRecovery';Status='FAIL';Detail='PnPCode=37'
        }

        $text = (Format-RecoveryTuiScreen -State $state -Width 100) -join "`n"

        $text | Should -Match 'NET: INTERNET \| WIRED \| 10\.0\.0\.17'
        $text | Should -Match '\d{1,2}:\d{2} [AP]M .+ \[UNVERIFIED\]'
        $text | Should -Match 'LAST: LastRecovery \[FAIL\] PnPCode=37'
    }

    It 'derives the live clock at minute resolution so it repaints once per minute' {
        InModuleScope Recovery.Tui {
            $context = [pscustomobject]@{
                ContextVersion='1.0';SessionId=[Guid]::NewGuid()
                Time=[pscustomobject]@{TimestampsTrusted=$true}
            }
            $state = New-RecoveryTuiState -PlatformContext $context
            $base = [DateTime]::new(2026, 11, 2, 12, 30, 5)
            $first = Get-RecoveryTuiClockText -State $state -Now $base
            $sameMinute = Get-RecoveryTuiClockText -State $state -Now $base.AddSeconds(50)
            $nextMinute = Get-RecoveryTuiClockText -State $state -Now $base.AddSeconds(60)

            $first | Should -Match '^12:30 PM '
            $first | Should -Not -Match '\d:\d{2}:\d{2}'
            $sameMinute | Should -Be $first
            $nextMinute | Should -Not -Be $first
            $nextMinute | Should -Not -Match 'UNVERIFIED'
        }
    }

    It 'keeps full connectivity probes out of redraw and refreshes them asynchronously' {
        $renderSource = Get-Content (Join-Path $root 'src/Tui/Rendering.ps1') -Raw
        $hostSource = Get-Content (Join-Path $root 'src/Tui/Host.ps1') -Raw

        $renderSource | Should -Not -Match 'Get-RecoveryNetworkConnectivitySnapshot'
        $hostSource | Should -Match '\.BeginInvoke\('
        $hostSource | Should -Match 'ConnectivityRefreshIntervalSeconds'
    }

    It 'keeps time warnings and module failures visible on Home' {
        $page = [pscustomobject]@{
            Id = 'home'
            Title = 'Home / Platform Status'
            Command = 'platform.status'
            Wired = $true
        }
        $result = [pscustomobject]@{
            Status = 'Succeeded'
            Data = [pscustomobject]@{
                SessionId = 'session-1'
                Time = [pscustomobject]@{
                    LocalTime = '2026-09-07T13:00:00'
                    RuntimeLocalTime = '2026-09-07T13:00:00-04:00'
                    RuntimeUtcTime = '2026-09-07T17:00:00Z'
                    TimeZoneId = 'Pacific Standard Time'
                    UtcOffsetMinutes = 0
                    DstState = 'Inactive'
                    TimeSource = 'FirmwareOrRuntimeClock'
                    TimeSourceConfidence = 'Unvalidated'
                    TimestampsTrusted = $false
                    SynchronizationAttempted = $false
                    SynchronizationSucceeded = $false
                    SynchronizationMechanism = $null
                    RtcInterpretation = 'LocalTimeDefault'
                    RtcInterpretationState = 'RegistryDefault'
                    OfflineWindowsTimeZoneId = 'Pacific Standard Time'
                    OfflineWindowsTimeZoneState = 'DetectedMismatch'
                    OfflineWindowsTimeZoneMismatch = $true
                    OfflineWindowsExpectedUtcOffsetMinutes = -420
                    OfflineWindowsDstState = 'Active'
                    ClockCorrectionAttempted = $false
                    ClockCorrectionApplied = $false
                    ClockCorrectionSource = $null
                    ClockCorrectionDelta = $null
                    Warnings = @('Network time synchronization was unavailable.')
                }
                Modules = [pscustomobject]@{
                    DriverLoading = [pscustomobject]@{
                        State = 'Degraded'
                        Reason = 'InventoryClassUnavailable'
                        Error = [pscustomobject]@{ Message = 'Invalid class' }
                    }
                }
            }
        }

        $viewModel = Get-RecoveryTuiViewModel -Page $page -CommandResult $result
        $text = $viewModel.Lines -join "`n"

        $text | Should -Match 'Pacific Standard Time'
        $text | Should -Match 'UTC=2026-09-07T17:00:00Z'
        $text | Should -Match 'Time source: FirmwareOrRuntimeClock'
        $text | Should -Match 'TimestampsTrusted=False'
        $text | Should -Match 'Network sync: Attempted=False\s+Succeeded=False'
        $text | Should -Match 'Offline Windows zone: Pacific Standard Time'
        $text | Should -Match 'Offline Windows timezone differs'
        $text | Should -Match 'Clock correction: Attempted=False\s+Applied=False'
        $text | Should -Match 'WARNING: Network time synchronization was unavailable'
        $text | Should -Match 'Module DriverLoading: Degraded / InventoryClassUnavailable'
        $text | Should -Match 'ERROR: Invalid class'
    }

    It 'keeps the selected final option visible in a short console viewport' {
        $state = New-RecoveryTuiState -PlatformContext (New-TestTuiContext)
        $state.SelectedIndex = 14
        $state.NumberBuffer = '15'

        $screen = @(Format-RecoveryTuiScreen -State $state -Width 60 -Height 20)

        $screen.Count | Should -Be 20
        $screen -join "`n" | Should -Match '>\s+15\. Dump Analytics'
        $screen -join "`n" | Should -Match 'Option: 15_'
    }

    It 'writes fixed-frame padding rows without rejecting empty strings' {
        InModuleScope Recovery.Tui {
            Mock Clear-Host {}
            Mock Write-Host {}
            $state = [pscustomobject]@{
                RenderInitialized = $false
                RenderedLineCount = 0
            }
            $rawUi = [pscustomobject]@{}

            Write-RecoveryTuiFrame -State $state -RawUI $rawUi `
                -Lines @('first', '', 'third') -Width 40

            $state.RenderInitialized | Should -BeTrue
            $state.RenderedLineCount | Should -Be 3
            # The whole padded frame is written with one console call.
            Should -Invoke Write-Host -Times 1
            $state.LastFrame.Count | Should -Be 3
            $state.LastFrame[1] | Should -Be (' ' * 40)
        }
    }

    It 'skips identical frames and repaints only the rows that changed' {
        InModuleScope Recovery.Tui {
            Mock Clear-Host {}
            Mock Write-Host {}
            $state = [pscustomobject]@{
                RenderInitialized = $false; RenderedLineCount = 0
            }
            $rawUi = [pscustomobject]@{
                CursorPosition = $null
            }

            Write-RecoveryTuiFrame -State $state -RawUI $rawUi `
                -Lines @('a', 'b', 'c', 'd') -Width 10
            Write-RecoveryTuiFrame -State $state -RawUI $rawUi `
                -Lines @('a', 'b', 'c', 'd') -Width 10
            # Identical frame: nothing more is written.
            Should -Invoke Write-Host -Times 1 -Exactly

            Write-RecoveryTuiFrame -State $state -RawUI $rawUi `
                -Lines @('a', 'B', 'c', 'D') -Width 10
            # Two separate changed rows are two targeted writes, not a full frame.
            Should -Invoke Write-Host -Times 3 -Exactly
            Should -Invoke Clear-Host -Times 1 -Exactly
            $state.LastFrame[1].TrimEnd() | Should -Be 'B'
            # Cursor is parked below the frame so prompts cannot overwrite it.
            $rawUi.CursorPosition.Y | Should -Be 4
        }
    }

    It 'repaints the full frame when rendering is invalidated or the size changes' {
        InModuleScope Recovery.Tui {
            Mock Clear-Host {}
            Mock Write-Host {}
            $state = [pscustomobject]@{
                RenderInitialized = $false; RenderedLineCount = 0
            }
            $rawUi = [pscustomobject]@{ CursorPosition = $null }

            Write-RecoveryTuiFrame -State $state -RawUI $rawUi `
                -Lines @('a', 'b') -Width 10
            # A prompt wrote below the frame and cleared the initialized flag.
            $state.RenderInitialized = $false
            Write-RecoveryTuiFrame -State $state -RawUI $rawUi `
                -Lines @('a', 'b') -Width 10
            Should -Invoke Clear-Host -Times 2 -Exactly

            # A different line count is a different layout: full repaint.
            Write-RecoveryTuiFrame -State $state -RawUI $rawUi `
                -Lines @('a', 'b', 'c') -Width 10
            Should -Invoke Write-Host -Times 3 -Exactly
        }
    }

    It 'serves a fresh cached page without rerunning its command and refreshes on demand' {
        InModuleScope Recovery.Tui {
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{ ContextVersion = '1.0'; SessionId = [Guid]::NewGuid() })
            Mock Invoke-RecoveryTuiPageCommand {
                [pscustomobject]@{ Status = 'Succeeded'; Data = [pscustomobject]@{ A = 1 } }
            }

            [void](Set-RecoveryTuiPage -State $state -PageId 'providers')
            $first = $state.CurrentViewModel
            [void](Set-RecoveryTuiPage -State $state -PageId 'providers')

            Should -Invoke Invoke-RecoveryTuiPageCommand -Times 1 -Exactly
            $state.CurrentViewModel | Should -Be $first
            $state.LastLoad.FromCache | Should -BeTrue

            [void](Invoke-RecoveryTuiAction -State $state -Action Refresh)
            Should -Invoke Invoke-RecoveryTuiPageCommand -Times 2 -Exactly
            $state.LastLoad.FromCache | Should -BeFalse
        }
    }

    It 'reports no load time for pages that open a console' {
        InModuleScope Recovery.Tui {
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{ ContextVersion = '1.0'; SessionId = [Guid]::NewGuid() })
            Mock Invoke-RecoveryTuiPageCommand {
                [pscustomobject]@{ Status = 'Succeeded'; Data = [pscustomobject]@{ Shell = 'Command Prompt' } }
            }

            [void](Set-RecoveryTuiPage -State $state -PageId 'providers')
            $state.LastLoad.PageId | Should -Be 'providers'
            [void](Set-RecoveryTuiPage -State $state -PageId 'command-prompt')

            $state.LastLoad | Should -BeNullOrEmpty
        }
    }
    It 'never caches interactive pages or failed loads' {
        InModuleScope Recovery.Tui {
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{ ContextVersion = '1.0'; SessionId = [Guid]::NewGuid() })
            Mock Invoke-RecoveryTuiPageCommand {
                [pscustomobject]@{
                    Status = 'Failed'
                    Errors = @([pscustomobject]@{ Code = 'X'; Message = 'boom' })
                }
            }

            [void](Set-RecoveryTuiPage -State $state -PageId 'storage')
            [void](Set-RecoveryTuiPage -State $state -PageId 'storage')
            Should -Invoke Invoke-RecoveryTuiPageCommand -Times 2 -Exactly

            @($state.Pages | Where-Object CacheSeconds -gt 0).Id |
                Should -Not -Contain 'capture'
            @($state.Pages | Where-Object CacheSeconds -gt 0).Id |
                Should -Not -Contain 'tools'
        }
    }

    It 'invalidates cached pages after an interactive workflow' {
        InModuleScope Recovery.Tui {
            $state = New-RecoveryTuiState -PlatformContext ([pscustomobject]@{ ContextVersion = '1.0'; SessionId = [Guid]::NewGuid() })
            Mock Invoke-RecoveryTuiPageCommand {
                [pscustomobject]@{ Status = 'Succeeded'; Data = [pscustomobject]@{ A = 1 } }
            }
            Mock Invoke-RecoveryTuiCapturePlan { param($State) $State }

            [void](Set-RecoveryTuiPage -State $state -PageId 'providers')
            $state.PageCache.Count | Should -Be 1
            $state.SelectedIndex = [array]::IndexOf(@($state.Pages.Id), 'capture')
            [void](Invoke-RecoveryTuiAction -State $state -Action Open)

            $state.PageCache.Count | Should -Be 0
            $state.RenderInitialized | Should -BeFalse
        }
    }

    It 'maps the R key to a page refresh' {
        InModuleScope Recovery.Tui {
            ConvertFrom-RecoveryTuiKey -KeyInfo ([pscustomobject]@{ Key = 'R' }) |
                Should -Be 'Refresh'
            ConvertFrom-RecoveryTuiKey -KeyInfo ([pscustomobject]@{
                    VirtualKeyCode = 82; Character = 'r' }) | Should -Be 'Refresh'
        }
    }

    It 'shows how long a page took to load or how stale its cache is' {
        $state = New-RecoveryTuiState -PlatformContext (New-TestTuiContext)
        $state.CurrentViewModel = [pscustomobject]@{
            PageId = 'storage'; Title = 'Storage Inventory'
            Status = 'Succeeded'; Lines = @('x')
        }
        $state.LastLoad = [pscustomobject]@{
            PageId = 'storage'; Seconds = 1.234; FromCache = $false
            LoadedAtUtc = [DateTime]::UtcNow
        }
        ((Format-RecoveryTuiScreen -State $state -Width 100) -join "`n") |
            Should -Match 'Status: Succeeded  \(loaded in 1\.2s\)'

        $state.LastLoad = [pscustomobject]@{
            PageId = 'storage'; Seconds = 1.234; FromCache = $true
            LoadedAtUtc = [DateTime]::UtcNow.AddSeconds(-12)
        }
        ((Format-RecoveryTuiScreen -State $state -Width 100) -join "`n") |
            Should -Match 'cached 1[12]s ago - press R to refresh'
    }

    It 'qualifies the production state and renderer without reading console input' {
        $result = Test-RecoveryTuiFoundation `
            -PlatformContext (New-TestTuiContext) `
            -Width 60

        $result.Initialized | Should -BeTrue
        $result.PageCount | Should -Be 17
        $result.PageIds | Should -Contain 'tools'
        $result.PageIds | Should -Contain 'command-prompt'
        $result.RenderWidth | Should -Be 60
    }

    It 'returns actionable failure detail when the production renderer is broken' {
        InModuleScope Recovery.Tui {
            Mock Format-RecoveryTuiScreen { @('broken') }

            $failure = $null
            try {
                Test-RecoveryTuiFoundation `
                    -PlatformContext ([pscustomobject]@{ ContextVersion = '1.0' }) `
                    -Width 60
            }
            catch { $failure = $_ }

            $failure | Should -Not -BeNullOrEmpty
            $failure.Exception.Message | Should -Match 'invalid top border'
            $failure.Exception.Message | Should -Match 'width 60'
        }
    }

    It 'normalizes PowerShell host KeyInfo without casting it to ConsoleKeyInfo' {
        InModuleScope Recovery.Tui {
            $up = New-Object System.Management.Automation.Host.KeyInfo(
                38,
                [char]0,
                [System.Management.Automation.Host.ControlKeyStates]0,
                $true
            )
            $digit = New-Object System.Management.Automation.Host.KeyInfo(
                49,
                [char]'1',
                [System.Management.Automation.Host.ControlKeyStates]0,
                $true
            )

            ConvertFrom-RecoveryTuiKey -KeyInfo $up | Should -Be 'Up'
            ConvertFrom-RecoveryTuiKey -KeyInfo $digit | Should -Be 'Digit:1'
        }
    }

    It 'continues to normalize ConsoleKeyInfo input' {
        InModuleScope Recovery.Tui {
            $key = New-Object ConsoleKeyInfo(
                [char]'q',
                [ConsoleKey]::Q,
                $false,
                $false,
                $false
            )

            ConvertFrom-RecoveryTuiKey -KeyInfo $key | Should -Be 'Quit'
        }
    }

    It 'keeps native and destructive tools outside the presentation module' {
        $tokens = $null
        $parseErrors = $null
        $commands = @()
        Get-ChildItem (Join-Path $root 'src/Tui') -Filter '*.ps*1' |
            ForEach-Object {
                $ast = [Management.Automation.Language.Parser]::ParseFile(
                    $_.FullName,
                    [ref]$tokens,
                    [ref]$parseErrors
                )
                $commands += @($ast.FindAll(
                        {
                            param($node)
                            $node -is [Management.Automation.Language.CommandAst]
                        },
                        $true
                    ) | ForEach-Object { $_.GetCommandName() })
            }
        $parseErrors.Count | Should -Be 0
        foreach ($forbidden in @(
                'bcdboot', 'bcdedit', 'Clear-Disk', 'dism', 'diskpart',
                'Format-Volume', 'Get-Disk', 'Get-Partition', 'Get-Volume',
                'Initialize-Disk', 'New-Partition', 'Remove-Partition'
            )) {
            $commands | Should -Not -Contain $forbidden
        }
    }
}
