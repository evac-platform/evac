#Requires -Version 5.1
Describe 'Disk wipe TUI' {
    BeforeAll { Import-Module (Join-Path $PSScriptRoot '../../src/Tui/Prime.Tui.psd1') -Force }
    BeforeEach {
        $state=[pscustomobject]@{CurrentPageId='home';CurrentViewModel=$null;PlatformContext=[pscustomobject]@{}}
        $plan=[pscustomobject]@{OperationId=[Guid]::NewGuid();Parameters=[pscustomobject]@{Target=[pscustomobject]@{
            StableId='spare';Hardware=[pscustomobject]@{DiskNumber=7;FriendlyName='Spare';SizeBytes=64GB;BusType='SATA';SerialNumber='SN7'}
            Partitions=@([pscustomobject]@{PartitionNumber=1;SizeBytes=60GB;FileSystem='NTFS';Label='Old';AccessPaths=@('T:\')})
        }};PlannedMutations=@([pscustomobject]@{Description='Clear partitions'});Warnings=@('Does not overwrite every sector.')}
        $script:answers=New-Object 'System.Collections.Generic.Queue[string]'
        foreach($answer in @('Y')){$script:answers.Enqueue($answer)}
        Mock -ModuleName Prime.Tui Read-Host { $script:answers.Dequeue() }
        Mock -ModuleName Prime.Tui Write-Host {}
        Mock -ModuleName Prime.Tui Invoke-PrimeCommand {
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
        $menus=& (Get-Module Prime.Tui) { Get-PrimeTuiMenuDefinitions }
        @($menus | Where-Object Id -eq 'menu-tools')[0].Items | Should -Contain 'wipe-disk'
        @($menus | Where-Object Id -eq 'menu-deployment')[0].Items | Should -Not -Contain 'wipe-disk'
    }
    It 'skips the sole eligible disk picker and requires one confirmation' {
        $result=& (Get-Module Prime.Tui) { param($s) Invoke-PrimeTuiDiskWipe -State $s } $state
        $result.CurrentViewModel.Status | Should -Be 'Succeeded'
        Should -Invoke -ModuleName Prime.Tui Read-Host -Times 1 -Exactly
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Times 1 -Exactly -ParameterFilter {$Name -eq 'storage.wipe.plan' -and $Parameters.TargetDiskStableId -eq 'spare'}
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Times 1 -Exactly -ParameterFilter {$Name -eq 'storage.wipe.execute' -and $Parameters.ConfirmationText -ceq 'Y'}
        Should -Invoke -ModuleName Prime.Tui Write-Host -Times 1 -ParameterFilter {$Object -match 'Disk 7: Spare.*SN7'}
    }
    It 'does not clear the sole eligible disk when Enter is pressed at review' {
        $script:answers.Clear();$script:answers.Enqueue('')
        $result=& (Get-Module Prime.Tui) { param($s) Invoke-PrimeTuiDiskWipe -State $s } $state
        $result.CurrentViewModel.Status | Should -Be 'Cancelled'
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Times 0 -ParameterFilter {$Name -eq 'storage.wipe.execute'}
    }
    It 'cancels at review without clearing' {
        $script:answers.Clear();foreach($answer in @('n')){$script:answers.Enqueue($answer)}
        $result=& (Get-Module Prime.Tui) { param($s) Invoke-PrimeTuiDiskWipe -State $s } $state
        $result.CurrentViewModel.Status | Should -Be 'Cancelled'
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Times 0 -ParameterFilter {$Name -eq 'storage.wipe.execute'}
    }
    It 'requires the picker for multiple eligible disks and never plans on blank input' {
        Mock -ModuleName Prime.Tui Invoke-PrimeCommand {
            [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{
                Disks=@(
                    [pscustomobject]@{StableId='spare';Description='Disk 7';PartitionCount=1},
                    [pscustomobject]@{StableId='other';Description='Disk 8';PartitionCount=0}
                )
                ExcludedDisks=@()
            }}
        } -ParameterFilter {$Name -eq 'storage.wipe.targets'}
        $script:answers.Clear();$script:answers.Enqueue('')
        $result=& (Get-Module Prime.Tui) { param($s) Invoke-PrimeTuiDiskWipe -State $s } $state
        $result.CurrentViewModel.Status | Should -Be 'Cancelled'
        Should -Invoke -ModuleName Prime.Tui Read-Host -Exactly 1 -ParameterFilter {$Prompt -like 'Choose a disk*'}
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Times 0 -ParameterFilter {$Name -in @('storage.wipe.plan','storage.wipe.execute')}
    }
    It 'shows execution failures in full details' {
        Mock -ModuleName Prime.Tui Invoke-PrimeCommand {
            [pscustomobject]@{Status='Failed';Errors=@([pscustomobject]@{Message='Rescan failed; reinspect disk 7.'})}
        } -ParameterFilter {$Name -eq 'storage.wipe.execute'}
        $result=& (Get-Module Prime.Tui) { param($s) Invoke-PrimeTuiDiskWipe -State $s } $state
        $result.CurrentViewModel.Status | Should -Be 'Failed'
        ($result.CurrentViewModel.Lines -join ' ') | Should -Match 'Rescan failed'
    }
}
