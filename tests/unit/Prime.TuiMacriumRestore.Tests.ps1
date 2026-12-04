#Requires -Version 5.1
Describe 'Macrium image restore TUI' {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '../../src/Tui/Prime.Tui.psd1') -Force
    }
    BeforeEach {
        $state = [pscustomobject]@{ CurrentPageId = 'home'; CurrentViewModel = $null; PlatformContext = [pscustomobject]@{} }
        $image = [pscustomobject]@{
            ImagePath = 'E:\Backups\PC.mrimg'; ReflectVersion = 'v8.0.7783'; CreatedAtUtc = '2026-11-05T16:32:52Z'; ComputerName = 'PC'
            SourceDiskDescription = 'Test SSD'; OriginalDiskBytes = 500GB; PartitionStyle = 'GPT'; RestoreBytes = 60GB; RequiredDiskBytes = 500GB
            IsSupported = $true; UnsupportedReasons = @()
            Partitions = @([pscustomobject]@{ Number = 1; Role = 'EfiSystem'; FileSystem = 'FAT32'; SizeBytes = 200MB; OriginalDriveLetter = ''; OffsetBytes = 1MB })
        }
        $plan = [pscustomobject]@{
            OperationId = [Guid]::NewGuid()
            Parameters = [pscustomobject]@{
                Image = [pscustomobject]@{ IndexMd5 = 'abc'; Partitions = $image.Partitions }
                Target = [pscustomobject]@{ DiskNumber = 3; FriendlyName = 'Target'; SizeBytes = 512GB; BusType = 'SATA'; SerialNumber = 'SN3'; StableId = 'target'
                    Partitions = @([pscustomobject]@{ PartitionNumber = 1; SizeBytes = 100GB; FileSystem = 'NTFS'; Label = 'Old'; AccessPaths = @('F:\') }) }
            }
            PlannedMutations = @([pscustomobject]@{ Sequence = 1; Description = 'Verify' }); Warnings = @('Note')
        }
        $script:answers = New-Object 'System.Collections.Generic.Queue[string]'
        foreach ($answer in @('1', 'Y')) { $script:answers.Enqueue($answer) }
        Mock -ModuleName Prime.Tui Read-Host { $script:answers.Dequeue() }
        Mock -ModuleName Prime.Tui Write-Host { }
        $executionResult=[pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{ReadBackVerifiedBytes=60GB;PartitionsRestored=4;TargetDiskNumber=3};Errors=@()}
        Mock -ModuleName Prime.Tui Invoke-PrimeCommand {
            param($Name, $Parameters)
            switch ($Name) {
                restore.macrium.images { [pscustomobject]@{ Status = 'Succeeded'; Data = @([pscustomobject]@{ Path = 'E:\Backups\PC.mrimg'; SizeBytes = 30GB; LastWriteUtc = '2026-11-05 16:33Z' }) } }
                restore.macrium.inspect { [pscustomobject]@{ Status = 'Succeeded'; Data = $image } }
                restore.macrium.targets { [pscustomobject]@{ Status = 'Succeeded'; Data = [pscustomobject]@{
                            Disks = @([pscustomobject]@{ Description = 'Disk 3 Target 512 GiB'; BusType = 'SATA'; PartitionStyle = 'GPT'; SerialNumber = 'SN3'; PartitionCount = 1; StableId = 'target' })
                            ExcludedDisks = @([pscustomobject]@{ Description = 'Disk 2 USB'; Reason = 'it holds the image file' }) } } }
                restore.macrium.plan { [pscustomobject]@{ Status = 'Succeeded'; Data = $plan } }
                operation.confirmation { [pscustomobject]@{ Status = 'Succeeded'; Data = [pscustomobject]@{ RequiredPhrase = 'Y' } } }
                restore.macrium.execute { $executionResult }
                default { throw "Unexpected command $Name." }
            }
        }
    }
    It 'keeps image selection and goes directly to review for one disk' {
        $result = & (Get-Module Prime.Tui) { param($value) Invoke-PrimeTuiMacriumRestore -State $value } $state
        $result.CurrentViewModel.Status | Should -Be Succeeded
        Should -Invoke -ModuleName Prime.Tui Read-Host -Times 2 -Exactly
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Times 1 -ParameterFilter { $Name -eq 'restore.macrium.plan' -and $Parameters.TargetDiskStableId -eq 'target' -and $Parameters.ImagePath -eq 'E:\Backups\PC.mrimg' }
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Times 1 -ParameterFilter { $Name -eq 'restore.macrium.execute' -and $Parameters.ConfirmationText -ceq 'Y' }
    }
    It 'cancels without planning when no image is chosen' {
        $script:answers.Clear(); $script:answers.Enqueue('')
        $result = & (Get-Module Prime.Tui) { param($value) Invoke-PrimeTuiMacriumRestore -State $value } $state
        $result.CurrentViewModel.Status | Should -Be Cancelled
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Times 0 -ParameterFilter { $Name -like 'restore.macrium.plan' -or $Name -eq 'restore.macrium.execute' }
    }
    It 'cancels at review without erasing' {
        $script:answers.Clear(); foreach ($answer in @('1', 'n')) { $script:answers.Enqueue($answer) }
        $result = & (Get-Module Prime.Tui) { param($value) Invoke-PrimeTuiMacriumRestore -State $value } $state
        $result.CurrentViewModel.Status | Should -Be Cancelled
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Times 0 -ParameterFilter { $Name -eq 'restore.macrium.execute' }
    }
    It 'requests the selected power action only after verified success' -ForEach @(
        @{CompletionChoice='r';Action='Reboot'},@{CompletionChoice='S';Action='Shutdown'}
    ) {
        $state.PlatformContext | Add-Member NoteProperty Environment ([pscustomobject]@{IsWinPE=$true})
        $script:answers.Clear();foreach($entry in @('1',$CompletionChoice)){$script:answers.Enqueue($entry)}
        $result=& (Get-Module Prime.Tui) {param($value) Invoke-PrimeTuiMacriumRestore $value} $state
        $result.ExitAction | Should -Be $Action
        $result.IsRunning | Should -BeFalse
        Should -Invoke -ModuleName Prime.Tui Read-Host -Exactly 2
    }
    It 'keeps recovery open for failed cancelled or unverified execution' -ForEach @(
        @{ExecutionStatus='Failed';Verified=1GB},@{ExecutionStatus='Cancelled';Verified=1GB},@{ExecutionStatus='Succeeded';Verified=0}
    ) {
        $state.PlatformContext | Add-Member NoteProperty Environment ([pscustomobject]@{IsWinPE=$true})
        $script:answers.Clear();foreach($entry in @('1','R')){$script:answers.Enqueue($entry)}
        $executionResult.Status=$ExecutionStatus;$executionResult.Data.ReadBackVerifiedBytes=$Verified
        $result=& (Get-Module Prime.Tui) {param($value) Invoke-PrimeTuiMacriumRestore $value} $state
        $result.PSObject.Properties.Name | Should -Not -Contain 'ExitAction'
    }
    It 'does not execute when Enter is pressed at the single-disk review' {
        $script:answers.Clear(); foreach ($answer in @('1', '')) { $script:answers.Enqueue($answer) }
        $result = & (Get-Module Prime.Tui) { param($value) Invoke-PrimeTuiMacriumRestore -State $value } $state
        $result.CurrentViewModel.Status | Should -Be Cancelled
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Times 0 -ParameterFilter { $Name -eq 'restore.macrium.execute' }
    }
    It 'stops before choosing a disk when the image is not supported' {
        $image.IsSupported = $false; $image.UnsupportedReasons = @('The image is encrypted.')
        $script:answers.Clear(); $script:answers.Enqueue('1')
        $result = & (Get-Module Prime.Tui) { param($value) Invoke-PrimeTuiMacriumRestore -State $value } $state
        $result.CurrentViewModel.Status | Should -Be Failed
        ($result.CurrentViewModel.Lines -join ' ') | Should -Match 'encrypted'
        Should -Invoke -ModuleName Prime.Tui Invoke-PrimeCommand -Times 0 -ParameterFilter { $Name -eq 'restore.macrium.targets' }
    }
}
