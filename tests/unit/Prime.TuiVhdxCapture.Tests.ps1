#Requires -Version 5.1
Describe 'Whole-disk VHDX capture TUI' {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '../../src/Tui/Prime.Tui.psd1') -Force
    }
    BeforeEach {
        $state=[pscustomobject]@{CurrentPageId='home';CurrentViewModel=$null;PlatformContext=[pscustomobject]@{}}
        $inventory=[pscustomobject]@{
            Disks=@([pscustomobject]@{StableId='source';DiskNumber=7;FriendlyName='Fixture';SizeBytes=128MB;PartitionStyle='GPT';BusType='SCSI'})
            Partitions=@([pscustomobject]@{StableId='dest-part';ParentDiskStableId='destination';DiskNumber=9;PartitionNumber=2;FileSystem='NTFS';IsReadOnly=$false;AccessPaths=@('E:\');SizeRemainingBytes=20GB})
        }
        $plan=[pscustomobject]@{OperationId=[Guid]::NewGuid();Parameters=[pscustomobject]@{
            Name='Fixture';Sources=@([pscustomobject]@{StableId='source';SizeBytes=128MB;PartitionStyle='GPT';BootRecommendation='UEFI-Generation2';Partitions=@();FileName='disk-001.vhdx';OriginalIsOffline=$false;OriginalIsReadOnly=$false;SparsePayloadBytes=16MB})
            DestinationDiskStableId='destination';DestinationPartitionStableId='dest-part';StagingPath='E:\partial';FinalPath='E:\final';RequiredFreeBytes=2GB
        };PlannedMutations=@();Warnings=@()}
        $answers=New-Object 'System.Collections.Generic.Queue[string]'
        foreach($answer in @('1','1','Fixture','1','Y')) {$answers.Enqueue($answer)}
        Mock -ModuleName Prime.Tui Read-Host {$answers.Dequeue()}
        Mock -ModuleName Prime.Tui Write-Host {}
        Mock -ModuleName Prime.Tui Join-Path {'E:\EvacVhdxCaptures'}
        Mock -ModuleName Prime.Tui Invoke-PrimeCommand {
            param($Name,$Parameters)
            switch($Name) {
                capture.vhdx.inventory {[pscustomobject]@{Status='Succeeded';Data=$inventory}}
                capture.vhdx.plan {[pscustomobject]@{Status='Succeeded';Data=$plan}}
                operation.confirmation {[pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{RequiredPhrase='Y'}}}
                capture.vhdx.execute {[pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{CaptureSetPath='E:\final';DiskCount=1}}}
                default {throw 'Unexpected command.'}
            }
        }
    }
    It 'runs capture, verification and publication through one affirmative review' {
        $result=& (Get-Module Prime.Tui) {param($value) Invoke-PrimeTuiVhdxCapture -State $value} $state
        $result.CurrentViewModel.Status | Should -Be Succeeded
        Should -Invoke -ModuleName Prime.Tui Read-Host -Times 5 -Exactly
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Times 1 -ParameterFilter {
            $Name -eq 'capture.vhdx.plan' -and $Parameters.Mode -eq 'UsedSpaceOffline'
        }
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Times 1 -ParameterFilter {
            $Name -eq 'capture.vhdx.execute' -and $Parameters.ConfirmationText -ceq 'Y' -and $Parameters.CleanShutdownConfirmed -eq $true
        }
    }
    It 'cancels without a plan or execution when no sources are selected' {
        $answers.Clear();$answers.Enqueue('')
        $result=& (Get-Module Prime.Tui) {param($value) Invoke-PrimeTuiVhdxCapture -State $value} $state
        $result.CurrentViewModel.Status | Should -Be Cancelled
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Times 0 -ParameterFilter {$Name -eq 'capture.vhdx.plan' -or $Name -eq 'capture.vhdx.execute'}
    }
    It 'cancels at review without executing' {
        $answers.Clear();foreach($answer in @('1','1','Fixture','2','N')) {$answers.Enqueue($answer)}
        $result=& (Get-Module Prime.Tui) {param($value) Invoke-PrimeTuiVhdxCapture -State $value} $state
        $result.CurrentViewModel.Status | Should -Be Cancelled
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Times 0 -ParameterFilter {$Name -eq 'capture.vhdx.execute'}
    }
    It 'rejects invalid source selections without choosing a default disk' {
        $answers.Clear();$answers.Enqueue('0')
        $result=& (Get-Module Prime.Tui) {param($value) Invoke-PrimeTuiVhdxCapture -State $value} $state
        $result.CurrentViewModel.Status | Should -Be Failed
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Times 0 -ParameterFilter {$Name -eq 'capture.vhdx.execute'}
    }
    It 'offers whole-disk capture as mode 2 and rejects the retired mode 3' {
        $answers.Clear();foreach($answer in @('1','1','Laptop','2','Y')) {$answers.Enqueue($answer)}
        $result=& (Get-Module Prime.Tui) {param($value) Invoke-PrimeTuiVhdxCapture -State $value} $state
        $result.CurrentViewModel.Status | Should -Be Succeeded
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Times 1 -ParameterFilter {
            $Name -eq 'capture.vhdx.plan' -and $Parameters.Mode -eq 'WholeDisk'
        }
        $answers.Clear();foreach($answer in @('1','1','Laptop','3')) {$answers.Enqueue($answer)}
        $result=& (Get-Module Prime.Tui) {param($value) Invoke-PrimeTuiVhdxCapture -State $value} $state
        $result.CurrentViewModel.Status | Should -Be Failed
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Times 1 -ParameterFilter {$Name -eq 'capture.vhdx.execute'}
    }

}
