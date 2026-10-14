#Requires -Version 5.1

Describe 'Repository search through the command surface and TUI' {
    BeforeAll {
        $root=Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Tui/Recovery.Tui.psd1') -Force
    }
    It 'binds discovered markers to fresh identities, prefers drive paths, and skips unreadable roots' {
        InModuleScope Recovery.Commands {
            Mock Get-RecoveryFreshStorageInventory {
                [pscustomobject]@{
                    Disks=@([pscustomobject]@{DiskNumber=1;StableId='usb'})
                    Partitions=@(
                        [pscustomobject]@{DiskNumber=1;PartitionNumber=1;StableId='locked';AccessPaths=@('L:\')}
                        [pscustomobject]@{DiskNumber=1;PartitionNumber=2;StableId='tools';AccessPaths=@('\\?\Volume{tools}\','G:\')}
                        [pscustomobject]@{DiskNumber=1;PartitionNumber=3;StableId='bad';AccessPaths=@('H:\')}
                    )
                }
            }
            Mock Find-RecoveryImageRepository {
                if ($SearchRoot[0] -eq 'L:\') { throw 'Locked volume' }
                [pscustomobject]@{
                    RepositoryPath=($SearchRoot[0]+'RecoveryImages');RepositoryId='c5e57343-6176-4d6b-aa5c-4dd5de937007'
                    FriendlyName='Tools USB recovery images';PublicationMode='AtomicRename'
                    State=$(if ($SearchRoot[0] -eq 'H:\') {'Corrupt'} else {'Available'});Reason=$null
                }
            }
            $result=Invoke-RecoveryCommand -Name images.repositories -Context ([pscustomobject]@{
                ContextVersion='1.0';SessionId=[Guid]::NewGuid()
            })
            $result.Status | Should -Be 'Succeeded'
            $result.Data.Repositories.Count | Should -Be 2
            $result.Data.Repositories[0].RepositoryPath | Should -Be 'G:\RecoveryImages'
            $result.Data.Repositories[0].DiskStableId | Should -Be 'usb'
            $result.Data.Repositories[0].PartitionStableId | Should -Be 'tools'
            $result.Data.Repositories[0].CanSelect | Should -BeTrue
            $result.Data.Repositories[1].CanSelect | Should -BeFalse
            $result.Data.SearchWarnings.Count | Should -Be 1
            Should -Invoke Find-RecoveryImageRepository -Times 0 -ParameterFilter { $SearchRoot[0] -like '*Volume*' }
            Should -Invoke Get-RecoveryFreshStorageInventory -Times 1 -Exactly
        }
    }

    Context 'Repository prompt' {
        BeforeEach {
            InModuleScope Recovery.Tui {
                $script:answers=@('1')
                $script:repo=[pscustomobject]@{
                    RepositoryPath='G:\RecoveryImages';RepositoryId='c5e57343-6176-4d6b-aa5c-4dd5de937007'
                    DiskStableId='usb';PartitionStableId='tools';DiskNumber=1;PartitionNumber=3
                    CanSelect=$true;State='Available';Reason=$null;FriendlyName='Tools USB recovery images'
                }
                $script:repos=@($script:repo)
                Mock Read-Host {
                    $answer=$script:answers[0]
                    $script:answers=@($script:answers | Select-Object -Skip 1)
                    $answer
                }
                Mock Write-Host {}
                Mock Invoke-RecoveryCommand {
                    if ($Name -eq 'images.repositories') {
                        return [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{Repositories=$script:repos;SearchWarnings=@()}}
                    }
                    throw "Unexpected command: $Name"
                }
                $script:state=[pscustomobject]@{LastImageRepositoryPath='';PlatformContext=[pscustomobject]@{}}
            }
        }
        It 'selects a friendly named repository and carries its current physical identities' {
            InModuleScope Recovery.Tui {
                $selected=Select-RecoveryTuiRepository -State $script:state
                $selected.RepositoryPath | Should -Be 'G:\RecoveryImages'
                $selected.DiskStableId | Should -Be 'usb'
                $selected.PartitionStableId | Should -Be 'tools'
                Should -Invoke Write-Host -ParameterFilter { $Object -match '1\. Tools USB recovery images.*G:.*Partition 3' }
                Should -Invoke Read-Host -Times 1 -Exactly
            }
        }
        It 'preserves explicit manual paths without inventing physical identities' {
            InModuleScope Recovery.Tui {
                $script:answers=@('N:\Custom\RecoveryImages')
                $selected=Select-RecoveryTuiRepository -State $script:state
                $selected.RepositoryPath | Should -Be 'N:\Custom\RecoveryImages'
                $selected.DiskStableId | Should -BeNullOrEmpty
                Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter { $Name -eq 'images.repositories' }
            }
        }
        It 'cancels search selection without reusing the previous repository' {
            InModuleScope Recovery.Tui {
                $script:state.LastImageRepositoryPath='OLD:\RecoveryImages'
                $script:answers=@('')
                (Select-RecoveryTuiRepository -State $script:state).RepositoryPath | Should -BeNullOrEmpty
            }
        }
        It 'rejects an invalid selection instead of choosing a default' {
            InModuleScope Recovery.Tui {
                $script:answers=@('2')
                { Select-RecoveryTuiRepository -State $script:state } | Should -Throw '*displayed repository number*'
            }
        }
        It 'reports an empty search and permits cancellation of the manual fallback' {
            InModuleScope Recovery.Tui {
                $script:repos=@()
                $script:answers=@('')
                (Select-RecoveryTuiRepository -State $script:state).RepositoryPath | Should -BeNullOrEmpty
                Should -Invoke Read-Host -Times 1 -Exactly
            }
        }
        It 'uses selected repository identities during capture without manual identity prompts' {
            InModuleScope Recovery.Tui {
                $script:state=New-RecoveryTuiState -PlatformContext ([pscustomobject]@{ContextVersion='1.0';SessionId=[Guid]::NewGuid()})
                $script:answers=@('1','Laptop snapshot','')
                Mock Select-RecoveryTuiWindowsInstallation {
                    [pscustomobject]@{Installation=[pscustomobject]@{RootPath='W:\';DiskStableId='internal';PartitionStableId='windows';SizeBytes=1000000}}
                }
                Mock Invoke-RecoveryCommand {
                    switch ($Name) {
                        'images.repositories' { [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{Repositories=@($script:repo);SearchWarnings=@()}} }
                        'images.catalog' { [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{RepositoryId=$script:repo.RepositoryId;RepositoryPath=$script:repo.RepositoryPath}} }
                        'capture.simulate' { [pscustomobject]@{Status='Failed';Errors=@();Data=$null} }
                        default { throw "Unexpected command $Name" }
                    }
                }
                [void](Invoke-RecoveryTuiCapturePlan -State $script:state)
                Should -Invoke Invoke-RecoveryCommand -Times 1 -ParameterFilter {
                    $Name -eq 'capture.simulate' -and $Parameters.DestinationDiskStableId -eq 'usb' -and
                    $Parameters.DestinationPartitionStableId -eq 'tools' -and $Parameters.FriendlyName -eq 'Laptop snapshot'
                }
                Should -Invoke Read-Host -Times 0 -ParameterFilter { $Prompt -like 'Repository *stable identity*' }
                Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter { $Name -eq 'capture.execute' }
            }
        }
        It 'stops capture when the repository marker changes after selection' {
            InModuleScope Recovery.Tui {
                $script:state=New-RecoveryTuiState -PlatformContext ([pscustomobject]@{ContextVersion='1.0';SessionId=[Guid]::NewGuid()})
                Mock Select-RecoveryTuiWindowsInstallation {
                    [pscustomobject]@{Installation=[pscustomobject]@{RootPath='W:\';DiskStableId='internal';PartitionStableId='windows';SizeBytes=1000000}}
                }
                Mock Invoke-RecoveryCommand {
                    switch ($Name) {
                        'images.repositories' { [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{Repositories=@($script:repo);SearchWarnings=@()}} }
                        'images.catalog' { [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{RepositoryId=[Guid]::NewGuid().ToString();RepositoryPath=$script:repo.RepositoryPath}} }
                        default { throw "Unexpected command $Name" }
                    }
                }
                [void](Invoke-RecoveryTuiCapturePlan -State $script:state)
                $script:state.CurrentViewModel.Status | Should -Be 'Failed'
                $script:state.CurrentViewModel.Lines -join ' ' | Should -Match 'identity changed'
                $script:state.PlatformContext.CaptureHistory.Count | Should -Be 1
                $script:state.PlatformContext.CaptureHistory[0].Lines -join ' ' |
                    Should -Match 'identity changed'
                $script:state.PlatformContext.CaptureHistory[0].PSObject.Properties.Name |
                    Should -Not -Contain 'Plan'
                Should -Invoke Invoke-RecoveryCommand -Times 0 -ParameterFilter { $Name -eq 'capture.simulate' }
            }
        }
    }
}
