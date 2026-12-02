#Requires -Version 5.1
Describe 'VHDX restore TUI' {
    BeforeAll {Import-Module (Join-Path $PSScriptRoot '../../src/Tui/Prime.Tui.psd1') -Force}
    BeforeEach {
        $state=[pscustomobject]@{CurrentPageId='home';CurrentViewModel=$null;PlatformContext=[pscustomobject]@{}}
        $answers=New-Object 'Collections.Generic.Queue[string]';foreach($answer in @('1','1','1','Y')){$answers.Enqueue($answer)}
        Mock -ModuleName Prime.Tui Read-Host {$answers.Dequeue()}
        Mock -ModuleName Prime.Tui Write-Host {}
        $plan=[pscustomobject]@{OperationId=[Guid]::NewGuid();Parameters=[pscustomobject]@{Target=[pscustomobject]@{DiskNumber=9;SizeBytes=3MB};TargetPartitions=@([pscustomobject]@{PartitionNumber=1;OffsetBytes=1MB;SizeBytes=1MB})};PlannedMutations=@([pscustomobject]@{Sequence=1;Description='Overwrite the selected target.'});Warnings=@('All data will be destroyed.')}
        $executionResult=[pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{Verified=$true;JournalPath='report'};Errors=@([pscustomobject]@{Message='Failure'})}
        Mock -ModuleName Prime.Tui Invoke-PrimeCommand {
            param($Name,$Parameters)
            switch($Name){
                restore.vhdx.images {[pscustomobject]@{Status='Succeeded';Data=@([pscustomobject]@{CaptureSetPath='E:\capture'})}}
                restore.vhdx.sources {[pscustomobject]@{Status='Succeeded';Data=@([pscustomobject]@{FileName='disk-001.vhdx';SizeBytes=3MB;PartitionStyle='GPT';LogicalSectorSize=512})}}
                restore.vhdx.targets {[pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{Disks=@([pscustomobject]@{Disk=[pscustomobject]@{DiskNumber=9;StableId='target';FriendlyName='Fixture';SizeBytes=3MB};Partitions=@()});ExcludedDisks=@()}}}
                restore.vhdx.plan {[pscustomobject]@{Status='Succeeded';Data=$plan}}
                operation.confirmation {[pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{RequiredPhrase='Y'}}}
                restore.vhdx.execute {$executionResult}
                default {throw 'Unexpected command'}
            }
        }
    }
    It 'requires three discovered selections and one affirmative overwrite review' {
        $result=& (Get-Module Prime.Tui) {param($value) Invoke-PrimeTuiVhdxRestore $value} $state
        $result.CurrentViewModel.Status | Should -Be Succeeded -Because ($result.CurrentViewModel.Lines -join ' ')
        Should -Invoke -ModuleName Prime.Tui Read-Host -Exactly 4
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Exactly 1 -ParameterFilter {$Name -eq 'restore.vhdx.plan' -and $Parameters.TargetDiskStableId -ceq 'target' -and $Parameters.ImageFileName -ceq 'disk-001.vhdx'}
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Exactly 1 -ParameterFilter {$Name -eq 'restore.vhdx.execute' -and $Parameters.ConfirmationText -ceq 'Y' -and $Parameters.ConfirmedPlanId -eq $plan.OperationId}
    }
    It 'requests the selected power action only after verified success' -ForEach @(
        @{CompletionChoice='r';Action='Reboot'},@{CompletionChoice='S';Action='Shutdown'}
    ) {
        $state.PlatformContext | Add-Member NoteProperty Environment ([pscustomobject]@{IsWinPE=$true})
        $answers.Clear();foreach($entry in @('1','1','1',$CompletionChoice)){$answers.Enqueue($entry)}
        $result=& (Get-Module Prime.Tui) {param($value) Invoke-PrimeTuiVhdxRestore $value} $state
        $result.ExitAction | Should -Be $Action
        $result.IsRunning | Should -BeFalse
        Should -Invoke -ModuleName Prime.Tui Read-Host -Exactly 4
    }
    It 'keeps recovery open for failed cancelled or unverified execution' -ForEach @(
        @{ExecutionStatus='Failed';Verified=$true},@{ExecutionStatus='Cancelled';Verified=$true},@{ExecutionStatus='Succeeded';Verified=$false},@{ExecutionStatus='Succeeded';Verified='true'}
    ) {
        $state.PlatformContext | Add-Member NoteProperty Environment ([pscustomobject]@{IsWinPE=$true})
        $answers.Clear();foreach($entry in @('1','1','1','R')){$answers.Enqueue($entry)}
        $executionResult.Status=$ExecutionStatus;$executionResult.Data.Verified=$Verified
        $result=& (Get-Module Prime.Tui) {param($value) Invoke-PrimeTuiVhdxRestore $value} $state
        $result.CurrentViewModel.Status | Should -Be $ExecutionStatus
        $result.PSObject.Properties.Name | Should -Not -Contain 'ExitAction'
    }
    It 'cancels before target discovery when the source selection is blank' {
        $answers.Clear();$answers.Enqueue('')
        $result=& (Get-Module Prime.Tui) {param($value) Invoke-PrimeTuiVhdxRestore $value} $state
        $result.CurrentViewModel.Status | Should -Be Cancelled -Because ($result.CurrentViewModel.Lines -join ' ')
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Times 0 -ParameterFilter {$Name -eq 'restore.vhdx.execute' -or $Name -eq 'restore.vhdx.plan'}
    }
    It 'does not execute when the review is declined' {
        $answers.Clear();foreach($answer in @('1','1','1','N')){$answers.Enqueue($answer)}
        $result=& (Get-Module Prime.Tui) {param($value) Invoke-PrimeTuiVhdxRestore $value} $state
        $result.CurrentViewModel.Status | Should -Be Cancelled -Because ($result.CurrentViewModel.Lines -join ' ')
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Times 0 -ParameterFilter {$Name -eq 'restore.vhdx.execute'}
    }
    It 'does not choose a default destination when selection is blank' {
        $answers.Clear();foreach($answer in @('1','1','')){$answers.Enqueue($answer)}
        $result=& (Get-Module Prime.Tui) {param($value) Invoke-PrimeTuiVhdxRestore $value} $state
        $result.CurrentViewModel.Status | Should -Be Cancelled -Because ($result.CurrentViewModel.Lines -join ' ')
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Times 0 -ParameterFilter {$Name -eq 'restore.vhdx.plan' -or $Name -eq 'restore.vhdx.execute'}
    }
}
