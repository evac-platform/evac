#Requires -Version 5.1
Describe 'Disk wipe TUI' {
    BeforeAll { Import-Module (Join-Path $PSScriptRoot '../../src/Tui/Recovery.Tui.psd1') -Force }
    BeforeEach {
        $state=[pscustomobject]@{CurrentPageId='home';CurrentViewModel=$null;PlatformContext=[pscustomobject]@{}}
        $plan=[pscustomobject]@{OperationId=[Guid]::NewGuid();Parameters=[pscustomobject]@{Target=[pscustomobject]@{
            StableId='spare';Hardware=[pscustomobject]@{DiskNumber=7;FriendlyName='Spare';SizeBytes=64GB;BusType='SATA';SerialNumber='SN7'}
            Partitions=@([pscustomobject]@{PartitionNumber=1;SizeBytes=60GB;FileSystem='NTFS';Label='Old';AccessPaths=@('T:\')})
        }};PlannedMutations=@([pscustomobject]@{Description='Clear partitions'});Warnings=@('Does not overwrite every sector.')}
        $script:answers=New-Object 'System.Collections.Generic.Queue[string]'
        foreach($answer in @('1','Y')){$script:answers.Enqueue($answer)}
        Mock -ModuleName Recovery.Tui Read-Host { $script:answers.Dequeue() }
        Mock -ModuleName Recovery.Tui Write-Host {}
        Mock -ModuleName Recovery.Tui Invoke-RecoveryCommand {
            param($Name,$Parameters)
            switch($Name) {
                storage.wipe.targets { [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{
                    Disks=@([pscustomobject]@{StableId='spare';Description='Disk 7 Spare SN7';PartitionCount=1})
                    ExcludedDisks=@([pscustomobject]@{Description='USB';Reason='protected'})
                }} }
                storage.wipe.plan { [pscustomobject]@{Status='Succeeded';Data=$plan} }
                operation.confirmation { [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{RequiredPhrase='Y'}} }
                storage.wipe.execute { [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{TargetDiskNumber=7}} }
                default { throw "Unexpected command $Name" }
            }
        }
    }
    It 'lives under Maintenance and Tools' {
        $menus=& (Get-Module Recovery.Tui) { Get-RecoveryTuiMenuDefinitions }
        @($menus | Where-Object Id -eq 'menu-tools')[0].Items | Should -Contain 'wipe-disk'
        @($menus | Where-Object Id -eq 'menu-deployment')[0].Items | Should -Not -Contain 'wipe-disk'
    }
    It 'requires explicit disk selection and one confirmation' {
        $result=& (Get-Module Recovery.Tui) { param($s) Invoke-RecoveryTuiDiskWipe -State $s } $state
        $result.CurrentViewModel.Status | Should -Be 'Succeeded'
        Should -Invoke -ModuleName Recovery.Tui Read-Host -Times 2 -Exactly
        Should -Invoke -ModuleName Recovery.Tui Invoke-RecoveryCommand -Times 1 -Exactly -ParameterFilter {$Name -eq 'storage.wipe.plan' -and $Parameters.TargetDiskStableId -eq 'spare'}
        Should -Invoke -ModuleName Recovery.Tui Invoke-RecoveryCommand -Times 1 -Exactly -ParameterFilter {$Name -eq 'storage.wipe.execute' -and $Parameters.ConfirmationText -ceq 'Y'}
        Should -Invoke -ModuleName Recovery.Tui Write-Host -Times 1 -ParameterFilter {$Object -match 'Disk 7: Spare.*SN7'}
    }
    It 'does not select a disk when Enter is pressed' {
        $script:answers.Clear();$script:answers.Enqueue('')
        $result=& (Get-Module Recovery.Tui) { param($s) Invoke-RecoveryTuiDiskWipe -State $s } $state
        $result.CurrentViewModel.Status | Should -Be 'Cancelled'
        Should -Invoke -ModuleName Recovery.Tui Invoke-RecoveryCommand -Times 0 -ParameterFilter {$Name -in @('storage.wipe.plan','storage.wipe.execute')}
    }
    It 'cancels at review without clearing' {
        $script:answers.Clear();foreach($answer in @('1','n')){$script:answers.Enqueue($answer)}
        $result=& (Get-Module Recovery.Tui) { param($s) Invoke-RecoveryTuiDiskWipe -State $s } $state
        $result.CurrentViewModel.Status | Should -Be 'Cancelled'
        Should -Invoke -ModuleName Recovery.Tui Invoke-RecoveryCommand -Times 0 -ParameterFilter {$Name -eq 'storage.wipe.execute'}
    }
    It 'shows execution failures in full details' {
        Mock -ModuleName Recovery.Tui Invoke-RecoveryCommand {
            [pscustomobject]@{Status='Failed';Errors=@([pscustomobject]@{Message='Rescan failed; reinspect disk 7.'})}
        } -ParameterFilter {$Name -eq 'storage.wipe.execute'}
        $result=& (Get-Module Recovery.Tui) { param($s) Invoke-RecoveryTuiDiskWipe -State $s } $state
        $result.CurrentViewModel.Status | Should -Be 'Failed'
        ($result.CurrentViewModel.Lines -join ' ') | Should -Match 'Rescan failed'
    }
}
