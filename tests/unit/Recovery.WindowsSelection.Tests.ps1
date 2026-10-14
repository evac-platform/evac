#Requires -Version 5.1

Describe 'Windows installation discovery and selection' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'src/Tui/Recovery.Tui.psd1') -Force
    }

    It 'binds discovered source identities and rejects the running partition through an alias' {
        InModuleScope Recovery.Commands {
            $originalRoot = $env:SystemRoot
            try {
                $env:SystemRoot = 'R:\Windows'
                Mock Get-RecoveryFreshStorageInventory {
                    [pscustomobject]@{
                        Disks=@([pscustomobject]@{DiskNumber=1;StableId='disk'})
                        Partitions=@(
                            [pscustomobject]@{DiskNumber=1;PartitionNumber=1;StableId='runtime';SizeBytes=100;AccessPaths=@('R:\','\\?\Volume{runtime}\')}
                            [pscustomobject]@{DiskNumber=1;PartitionNumber=2;StableId='offline';SizeBytes=200;AccessPaths=@('W:\')}
                            [pscustomobject]@{DiskNumber=1;PartitionNumber=3;StableId='locked';SizeBytes=300;AccessPaths=@('L:\')}
                        )
                    }
                }
                Mock Get-RecoveryWindowsInstallation {
                    @(
                        [pscustomobject]@{RootPath='\\?\Volume{runtime}\';DiskNumber=1;PartitionNumber=1;DiskStableId='disk';PartitionStableId='runtime';WindowsPresence='Confirmed';IsAccessible=$true}
                        [pscustomobject]@{RootPath='W:\';DiskNumber=1;PartitionNumber=2;DiskStableId='disk';PartitionStableId='offline';WindowsPresence='Confirmed';IsAccessible=$true}
                        [pscustomobject]@{RootPath='L:\';DiskNumber=1;PartitionNumber=3;DiskStableId='disk';PartitionStableId='locked';WindowsPresence='UnknownLockedVolume';IsAccessible=$false}
                    )
                }
                $result = Invoke-RecoveryCommand -Name 'windows.installations' -Context ([pscustomobject]@{
                    ContextVersion='1.0';SessionId=[Guid]::NewGuid();Environment=[pscustomobject]@{IsWinPE=$true}
                })
                $result.Status | Should -Be 'Succeeded'
                $result.Data.RunningRoot | Should -Be 'R:\'
                $result.Data.Installations[0].IsRunningEnvironment | Should -BeTrue
                $result.Data.Installations[0].CanSelect | Should -BeFalse
                $result.Data.Installations[1].CanSelect | Should -BeTrue
                $result.Data.Installations[1].SizeBytes | Should -Be 200
                $result.Data.Installations[2].CanSelect | Should -BeFalse
                Should -Invoke Get-RecoveryFreshStorageInventory -Times 1 -ParameterFilter { $IncludeProtectionAssessment }
            }
            finally { $env:SystemRoot = $originalRoot }
        }
    }

    Context 'Numbered Windows chooser' {
        BeforeEach {
            InModuleScope Recovery.Tui {
                $script:choice='2'
                $script:discovery=[pscustomobject]@{
                    RunningRoot='R:\';IsWinPE=$true;Inventory=[pscustomobject]@{Disks=@();Partitions=@()}
                    Installations=@(
                        [pscustomobject]@{RootPath='R:\';CanSelect=$false;IsRunningEnvironment=$true;IsAccessible=$true}
                        [pscustomobject]@{RootPath='L:\';CanSelect=$false;IsRunningEnvironment=$false;IsAccessible=$false}
                        [pscustomobject]@{RootPath='W:\';CanSelect=$true;DiskNumber=1;PartitionNumber=2;SizeBytes=100;DiskStableId='one';PartitionStableId='first'}
                        [pscustomobject]@{RootPath='V:\';CanSelect=$true;DiskNumber=2;PartitionNumber=3;SizeBytes=200;DiskStableId='two';PartitionStableId='second'}
                    )
                }
                Mock Invoke-RecoveryCommand { [pscustomobject]@{Status='Succeeded';Data=$script:discovery} }
                Mock Write-Host {}
                Mock Read-Host { $script:choice }
            }
        }
        It 'selects exactly the chosen installation with one input and displays the recovery environment' {
            InModuleScope Recovery.Tui {
                $selection=Select-RecoveryTuiWindowsInstallation -State ([pscustomobject]@{PlatformContext=[pscustomobject]@{}})
                $selection.Installation.RootPath | Should -Be 'V:\'
                $selection.Installation.DiskStableId | Should -Be 'two'
                $selection.Installation.PartitionStableId | Should -Be 'second'
                Should -Invoke Read-Host -Times 1 -Exactly
                Should -Invoke Write-Host -ParameterFilter { $Object -match 'Running recovery environment: R:.*not selectable' }
                Should -Invoke Write-Host -ParameterFilter { $Object -match 'L:.*Locked or inaccessible' }
            }
        }
        It 'cancels without choosing a default installation' {
            InModuleScope Recovery.Tui {
                $script:choice=''
                Select-RecoveryTuiWindowsInstallation -State ([pscustomobject]@{PlatformContext=[pscustomobject]@{}}) | Should -BeNullOrEmpty
            }
        }
        It 'rejects invalid choices without selecting a disk' -ForEach @(@{Value='0'},@{Value='3'},@{Value='W:\'}) {
            InModuleScope Recovery.Tui -Parameters @{Value=$Value} {
                param($Value)
                $script:choice=$Value
                { Select-RecoveryTuiWindowsInstallation -State ([pscustomobject]@{PlatformContext=[pscustomobject]@{}}) } | Should -Throw '*displayed Windows installation number*'
            }
        }
        It 'stops when no offline installation is accessible' {
            InModuleScope Recovery.Tui {
                $script:discovery.Installations=@($script:discovery.Installations | Where-Object CanSelect -eq $false)
                { Select-RecoveryTuiWindowsInstallation -State ([pscustomobject]@{PlatformContext=[pscustomobject]@{}}) } | Should -Throw '*No accessible offline Windows*'
                Should -Invoke Read-Host -Times 0
            }
        }
    }
}
