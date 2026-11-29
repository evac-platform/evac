#Requires -Version 5.1
Describe 'Portable VHDX source diagnostics' {
    BeforeAll {
        $root=Resolve-Path (Join-Path $PSScriptRoot '../..')
        Import-Module (Join-Path $root 'tools/VhdxDiagnostics/Evac.VhdxDiagnostics.psm1') -Force
        $script:createdStubs = @()
        if (-not (Get-Command Set-Disk -ErrorAction SilentlyContinue)) {
            function global:Set-Disk { [CmdletBinding()]param($Number,$IsReadOnly,$IsOffline); throw 'Must be mocked.' }; $script:createdStubs += 'Set-Disk'
        }
        if (-not (Get-Command Get-Partition -ErrorAction SilentlyContinue)) {
            function global:Get-Partition { [CmdletBinding()]param($DriveLetter,$DiskNumber,$PartitionNumber); throw 'Must be mocked.' }; $script:createdStubs += 'Get-Partition'
        }
        if (-not (Get-Command Get-Disk -ErrorAction SilentlyContinue)) {
            function global:Get-Disk { [CmdletBinding()]param($Number); throw 'Must be mocked.' }; $script:createdStubs += 'Get-Disk'
        }
        if (-not ('Evac.Diagnostics.VolumeLockProbe' -as [type])) { Add-Type -Path (Join-Path $root 'tools/VhdxDiagnostics/VolumeLockProbe.cs') }
    }
    AfterAll {
        # Remove only the stand-ins this file created so they cannot leak into later test files.
        foreach ($name in $script:createdStubs) { Remove-Item -LiteralPath "function:global:$name" -ErrorAction SilentlyContinue }
        Remove-Variable -Name evacDiagnosticUiTestState -Scope Global -ErrorAction SilentlyContinue
    }
    BeforeEach {
        $script:diagnosticSource=[pscustomobject]@{Number=7;FriendlyName='Fixture';UniqueId='fixture-source'
            SerialNumber='fixture-serial';Size=128MB;LogicalSectorSize=512;PhysicalSectorSize=4096
            PartitionStyle='GPT';BusType='SCSI';IsReadOnly=$false;IsOffline=$false;IsBoot=$false;IsSystem=$false}
        $script:diagnosticLive=$script:diagnosticSource.PSObject.Copy()
        Mock -ModuleName Evac.VhdxDiagnostics Get-EvacDiagnosticDisks { @($script:diagnosticLive) }
        Mock -ModuleName Evac.VhdxDiagnostics Test-EvacDiagnosticWinPE { $true }
        Mock -ModuleName Evac.VhdxDiagnostics Get-EvacDiagnosticScriptDisk { [pscustomobject]@{UniqueId='diagnostic-media'} }
        Mock -ModuleName Evac.VhdxDiagnostics Set-Disk {
            param($Number,$IsReadOnly,$IsOffline)
            if ($PSBoundParameters.ContainsKey('IsReadOnly')) { $script:diagnosticLive.IsReadOnly=$IsReadOnly }
            if ($PSBoundParameters.ContainsKey('IsOffline')) { $script:diagnosticLive.IsOffline=$IsOffline }
        }
    }
    It 'never changes flags without confirmation' {
        { Invoke-EvacDiagnosticFlagProbe $script:diagnosticSource $false } | Should -Throw '*affirmative*'
        Should -Invoke -ModuleName Evac.VhdxDiagnostics Set-Disk -Times 0
    }
    It 'refuses state tests on ordinary Windows' {
        Mock -ModuleName Evac.VhdxDiagnostics Test-EvacDiagnosticWinPE { $false }
        { Invoke-EvacDiagnosticFlagProbe $script:diagnosticSource $true } | Should -Throw '*WinPE*'
        Should -Invoke -ModuleName Evac.VhdxDiagnostics Set-Disk -Times 0
    }
    It 'refuses boot/system disks and unknown safety flags' {
        $script:diagnosticLive.IsSystem=$true
        { Invoke-EvacDiagnosticFlagProbe $script:diagnosticSource $true } | Should -Throw '*boot/system*'
        $script:diagnosticLive.IsSystem=$null
        { Invoke-EvacDiagnosticFlagProbe $script:diagnosticSource $true } | Should -Throw '*unknown*'
        Should -Invoke -ModuleName Evac.VhdxDiagnostics Set-Disk -Times 0
    }
    It 'rejects an ambiguous identity before mutation' {
        Mock -ModuleName Evac.VhdxDiagnostics Get-EvacDiagnosticDisks { @($script:diagnosticLive,$script:diagnosticLive) }
        { Invoke-EvacDiagnosticFlagProbe $script:diagnosticSource $true } | Should -Throw '*ambiguous*'
        Should -Invoke -ModuleName Evac.VhdxDiagnostics Set-Disk -Times 0
    }
    It 'refuses to change the disk that holds the diagnostic kit' {
        Mock -ModuleName Evac.VhdxDiagnostics Get-EvacDiagnosticScriptDisk { [pscustomobject]@{UniqueId='fixture-source'} }
        { Invoke-EvacDiagnosticFlagProbe $script:diagnosticSource $true } | Should -Throw '*recovery media*'
        Should -Invoke -ModuleName Evac.VhdxDiagnostics Set-Disk -Times 0
    }
    It 'records a read-only refusal and independently tests offline with restoration' {
        Mock -ModuleName Evac.VhdxDiagnostics Set-Disk {
            param($Number,$IsReadOnly,$IsOffline)
            if ($PSBoundParameters.ContainsKey('IsReadOnly')) { throw 'Operation not supported on a critical disk. 41009' }
            if ($PSBoundParameters.ContainsKey('IsOffline')) { $script:diagnosticLive.IsOffline=$IsOffline }
        }
        $result=Invoke-EvacDiagnosticFlagProbe $script:diagnosticSource $true
        $result.Steps.Count | Should -Be 2
        $result.Steps[0].Error.Exceptions[0].Message | Should -BeLike '*41009*'
        $result.Steps[1].Status | Should -Be 'Succeeded'
        $script:diagnosticLive.IsReadOnly | Should -BeFalse
        $script:diagnosticLive.IsOffline | Should -BeFalse
    }
    It 'restores a partial change made by a setter that throws' {
        Mock -ModuleName Evac.VhdxDiagnostics Set-Disk {
            param($Number,$IsReadOnly,$IsOffline)
            if ($PSBoundParameters.ContainsKey('IsReadOnly')) {
                $script:diagnosticLive.IsReadOnly=$IsReadOnly
                if ($IsReadOnly) { throw 'mock failure after partial state change' }
            }
            if ($PSBoundParameters.ContainsKey('IsOffline')) { $script:diagnosticLive.IsOffline=$IsOffline }
        }
        $result=Invoke-EvacDiagnosticFlagProbe $script:diagnosticSource $true
        $result.Steps[0].Status | Should -Be 'Failed'
        $result.Steps[0].RestoreErrors.Count | Should -Be 0
        $script:diagnosticLive.IsReadOnly | Should -BeFalse
    }
    It 'stops subsequent tests and retains evidence if restoration fails' {
        Mock -ModuleName Evac.VhdxDiagnostics Set-Disk {
            param($Number,$IsReadOnly,$IsOffline)
            if ($PSBoundParameters.ContainsKey('IsReadOnly')) {
                if (-not $IsReadOnly) { throw 'mock restoration failure' }
                $script:diagnosticLive.IsReadOnly=$true
            }
        }
        $result=Invoke-EvacDiagnosticFlagProbe $script:diagnosticSource $true
        $result.Steps.Count | Should -Be 1
        $result.Steps[0].Status | Should -Be 'RestorationFailed'
        $result.Steps[0].RestoreErrors[0].Exceptions[0].Message | Should -BeLike '*restoration failure*'
        Should -Invoke -ModuleName Evac.VhdxDiagnostics Set-Disk -Times 0 -ParameterFilter { $PSBoundParameters.ContainsKey('IsOffline') }
    }
    It 'preserves probe errors and avoids another mutation when source identity changes' {
        Mock -ModuleName Evac.VhdxDiagnostics Set-Disk { $script:diagnosticLive.UniqueId='different-device'; throw 'mock disconnect' }
        $result=Invoke-EvacDiagnosticFlagProbe $script:diagnosticSource $true
        $result.Steps.Count | Should -Be 1
        $result.Steps[0].Status | Should -Be 'RestorationFailed'
        $result.After | Should -BeNullOrEmpty
        $result.AfterError.Exceptions[0].Message | Should -BeLike '*missing or ambiguous*'
        Should -Invoke -ModuleName Evac.VhdxDiagnostics Set-Disk -Times 1
    }
    It 'holds all volume locks together and releases in reverse order' {
        $script:diagnosticEvents=New-Object 'System.Collections.Generic.List[string]'
        Mock -ModuleName Evac.VhdxDiagnostics Get-EvacDiagnosticPartitions {
            @([pscustomobject]@{AccessPaths=@('\\?\Volume{11111111-1111-1111-1111-111111111111}\')},
              [pscustomobject]@{AccessPaths=@('\\?\Volume{22222222-2222-2222-2222-222222222222}\')})
        }
        Mock -ModuleName Evac.VhdxDiagnostics New-EvacDiagnosticVolumeLock {
            $probe=[pscustomobject]@{Path=''}
            $probe | Add-Member ScriptMethod Acquire {param($path) $this.Path=$path; $script:diagnosticEvents.Add('lock '+$path)}
            $probe | Add-Member ScriptMethod Release { $script:diagnosticEvents.Add('release '+$this.Path) }
            return $probe
        }
        $result=Invoke-EvacDiagnosticLockProbe $script:diagnosticSource $true
        $result.AllVolumesLocked | Should -BeTrue
        $script:diagnosticEvents.Count | Should -Be 4
        $script:diagnosticEvents[0] | Should -BeLike 'lock *11111111*'
        $script:diagnosticEvents[1] | Should -BeLike 'lock *22222222*'
        $script:diagnosticEvents[2] | Should -BeLike 'release *22222222*'
        $script:diagnosticEvents[3] | Should -BeLike 'release *11111111*'
    }
    It 'releases previously acquired locks if a later lock fails' {
        $script:diagnosticEvents=New-Object 'System.Collections.Generic.List[string]'
        Mock -ModuleName Evac.VhdxDiagnostics Get-EvacDiagnosticPartitions {
            @([pscustomobject]@{AccessPaths=@('\\?\Volume{11111111-1111-1111-1111-111111111111}\')},
              [pscustomobject]@{AccessPaths=@('\\?\Volume{22222222-2222-2222-2222-222222222222}\')})
        }
        Mock -ModuleName Evac.VhdxDiagnostics New-EvacDiagnosticVolumeLock {
            $probe=[pscustomobject]@{Path=''}
            $probe | Add-Member ScriptMethod Acquire {param($path) $this.Path=$path; if ($path -like '*22222222*') {throw 'mock file open'}; $script:diagnosticEvents.Add('lock '+$path)}
            $probe | Add-Member ScriptMethod Release { $script:diagnosticEvents.Add('release '+$this.Path) }
            return $probe
        }
        $result=Invoke-EvacDiagnosticLockProbe $script:diagnosticSource $true
        $result.AllVolumesLocked | Should -BeFalse
        $result.Volumes[1].Error.Exceptions[0].Message | Should -BeLike '*mock file open*'
        $script:diagnosticEvents[-1] | Should -BeLike 'release *11111111*'
    }
    It 'reads bounded capture records without modifying the partial capture' {
        $dir=Join-Path $TestDrive 'EvacVhdxCaptures/.vhdx-test.partial'
        [void][IO.Directory]::CreateDirectory($dir)
        [IO.File]::WriteAllText((Join-Path $dir 'plan.json'),'{"Parameters":{"Mode":"UsedSpace"}}')
        [IO.File]::WriteAllText((Join-Path $dir 'failure.json'),'{"PublicationBlocked":true}')
        $result=@(Read-EvacDiagnosticCaptureRecords @($TestDrive))
        $result.Count | Should -Be 1
        $result[0].Plan.Parameters.Mode | Should -Be 'UsedSpace'
        $result[0].Failure.PublicationBlocked | Should -BeTrue
        @(Get-ChildItem -LiteralPath $dir).Count | Should -Be 2
    }
    It 'saves diagnostics after source disconnect using only a freshly bound destination' -Skip:($env:OS -ne 'Windows_NT') {
        $letter=[IO.Path]::GetPathRoot($TestDrive).Substring(0,1)
        $destination=[pscustomobject]@{DriveLetter=$letter;Offset=1MB;Size=1GB;PartitionNumber=3
            DiskUniqueId='fixture-report';DiskSerialNumber='report-serial';DiskSize=2GB}
        Mock -ModuleName Evac.VhdxDiagnostics Get-EvacDiagnosticDisks {throw 'Source disconnected'}
        Mock -ModuleName Evac.VhdxDiagnostics Get-Partition { [pscustomobject]@{DiskNumber=9;Offset=1MB;Size=1GB;PartitionNumber=3} }
        Mock -ModuleName Evac.VhdxDiagnostics Get-Disk { [pscustomobject]@{Number=9;UniqueId='fixture-report';SerialNumber='report-serial';Size=2GB;IsReadOnly=$false} }
        $file=Join-Path $TestDrive 'disconnected-report.json'
        Save-EvacDiagnosticReport @{ProbeError='source disconnected'} $destination $file $script:diagnosticSource
        (Get-Content -LiteralPath $file -Raw | ConvertFrom-Json).ProbeError | Should -Be 'source disconnected'
    }
    It 'refuses to write a report if the selected destination becomes the source' {
        $destination=[pscustomobject]@{DriveLetter='Q';Offset=1MB;Size=1GB;PartitionNumber=3
            DiskUniqueId='fixture-source';DiskSerialNumber='fixture-serial';DiskSize=128MB}
        Mock -ModuleName Evac.VhdxDiagnostics Get-Partition { [pscustomobject]@{DiskNumber=7;Offset=1MB;Size=1GB;PartitionNumber=3} }
        Mock -ModuleName Evac.VhdxDiagnostics Get-Disk { $script:diagnosticLive }
        { Save-EvacDiagnosticReport @{} $destination 'Q:\diagnostic.json' $script:diagnosticSource } | Should -Throw '*selected source*'
    }
    It 'rejects arbitrary paths before the native volume-lock helper opens a handle' {
        $probe=New-Object Evac.Diagnostics.VolumeLockProbe
        try { { $probe.Acquire('C:\') } | Should -Throw '*volume GUID*' }
        finally { $probe.Dispose() }
    }
    Context 'Combined interactive check' -Skip:($env:OS -ne 'Windows_NT') {
        BeforeEach {
            $global:evacDiagnosticUiTestState=[pscustomobject]@{Source=$script:diagnosticSource;DriveLetter=$env:SystemDrive.TrimEnd(':');Answers=(New-Object 'System.Collections.Generic.Queue[string]')}
            foreach ($answer in @('1','1','4','Y')) { $global:evacDiagnosticUiTestState.Answers.Enqueue($answer) }
            Mock Import-Module {}
            Mock Write-Host {}
            Mock Read-Host { $global:evacDiagnosticUiTestState.Answers.Dequeue() }
            Mock Test-Path {param($Path) $Path -like '*MiniNT' }
            Mock Get-EvacDiagnosticDisks { @($global:evacDiagnosticUiTestState.Source) }
            Mock Get-EvacDiagnosticSnapshot { [pscustomobject]@{Partitions=@()} }
            Mock Get-Volume { [pscustomobject]@{DriveLetter=$global:evacDiagnosticUiTestState.DriveLetter;FileSystem='NTFS';FileSystemLabel='Fixture reports';SizeRemaining=1GB} }
            Mock Get-Partition { [pscustomobject]@{DiskNumber=9;Offset=1MB;Size=1GB;PartitionNumber=3} }
            Mock Get-Disk { [pscustomobject]@{Number=9;UniqueId='fixture-report';SerialNumber='report-serial';Size=2GB;IsReadOnly=$false;IsOffline=$false} }
            Mock Save-EvacDiagnosticReport {}
            Mock Read-EvacDiagnosticCaptureRecords { @() }
            Mock Invoke-EvacDiagnosticFlagProbe { [pscustomobject]@{Steps=@([pscustomobject]@{RestoreErrors=@()});AfterError=$null} }
            Mock Invoke-EvacDiagnosticLockProbe { [pscustomobject]@{AllVolumesLocked=$true} }
        }
        AfterEach { Remove-Variable evacDiagnosticUiTestState -Scope Global -ErrorAction SilentlyContinue }
        It 'saves the flag results before starting the volume-lock probe' {
            & (Join-Path $root 'tools/VhdxDiagnostics/Start-Diagnostics.ps1')
            Should -Invoke Invoke-EvacDiagnosticFlagProbe -Times 1
            Should -Invoke Invoke-EvacDiagnosticLockProbe -Times 1
            Should -Invoke Save-EvacDiagnosticReport -Times 4
            $global:evacDiagnosticUiTestState.Answers.Count | Should -Be 0
        }
        It 'skips the lock probe when flag restoration fails' {
            Mock Invoke-EvacDiagnosticFlagProbe { [pscustomobject]@{Steps=@([pscustomobject]@{RestoreErrors=@('mock restore failure')});AfterError=$null} }
            & (Join-Path $root 'tools/VhdxDiagnostics/Start-Diagnostics.ps1')
            Should -Invoke Invoke-EvacDiagnosticFlagProbe -Times 1
            Should -Invoke Invoke-EvacDiagnosticLockProbe -Times 0
            Should -Invoke Save-EvacDiagnosticReport -Times 3
        }
    }
}
