#Requires -Version 5.1
Describe 'Guarded disk partition clear' {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '../../src/Storage/Recovery.DiskWipe.psd1') -Force
        Import-Module (Join-Path $PSScriptRoot '../../src/Core/Confirmation/Recovery.Confirmation.psd1') -Force
    }
    BeforeEach {
        $script:disk=[pscustomobject]@{
            StableId='hardware-7'; IdentityKind='UniqueId'; DiskNumber=7; UniqueId='hardware-7'; SerialNumber='SPARE7'
            FriendlyName='Disposable test disk'; SizeBytes=[UInt64]64GB; BusType='SCSI'; LogicalSectorSize=512; PhysicalSectorSize=4096
            DevicePath='test-device-7'; Location='test-slot-7'; Guid='test-gpt'; PartitionStyle='GPT'
            IsBoot=$false; IsSystem=$false; IsOffline=$false; IsReadOnly=$false
            AddressableForMutation=$true; HealthStatus='Healthy'; OperationalStatus=@('Online'); SafetyFlags=@(); ProtectedReasons=@('InternalDisk')
        }
        $script:partition=[pscustomobject]@{
            StableId='partition-7-1'; DiskNumber=7; PartitionNumber=1; OffsetBytes=[UInt64]1MB; SizeBytes=[UInt64]60GB
            FileSystem='NTFS'; FileSystemLabel='Old Windows'; AccessPaths=@('T:\'); GptType='basic'; MbrType=0
            IsBoot=$false; IsSystem=$false; ProtectedReasons=@('InternalDisk')
        }
        $script:inventory=[pscustomobject]@{Disks=@($script:disk);Partitions=@($script:partition)}
        $script:after=$script:inventory | ConvertTo-Json -Depth 10 | ConvertFrom-Json
        $script:after.Disks[0].PartitionStyle='RAW'; $script:after.Disks[0].Guid=''; $script:after.Partitions=@()
        Mock -ModuleName Recovery.DiskWipe Get-RecoveryStorageInventory { $script:inventory }
        Mock -ModuleName Recovery.DiskWipe Test-DiskWipeWinPE { $true }
        Mock -ModuleName Recovery.DiskWipe Invoke-DiskWipeNativeClear { $script:inventory=$script:after }
        Mock -ModuleName Recovery.DiskWipe Invoke-DiskWipeRescan {}
        Mock -ModuleName Recovery.DiskWipe Write-Progress {}
        $script:plan=New-RecoveryDiskWipePlan -TargetDiskStableId 'hardware-7' -Inventory $script:inventory
        $script:challenge=New-RecoveryOperationConfirmationChallenge -OperationPlan $script:plan
        $script:arguments=@{Plan=$script:plan;Challenge=$script:challenge;ConfirmedPlanId=$script:plan.OperationId;ConfirmationText='Y'}
    }
    It 'lists eligible disks without mutation or automatic selection' {
        $result=Get-RecoveryDiskWipeTargets -Inventory $script:inventory
        @($result.Disks).Count | Should -Be 1
        $result.Disks[0].DiskNumber | Should -Be 7
        Should -Invoke -ModuleName Recovery.DiskWipe Invoke-DiskWipeNativeClear -Times 0
    }
    It 'refuses <Flag> when set or unknown' -ForEach @(
        @{Flag='IsBoot'},@{Flag='IsSystem'},@{Flag='IsReadOnly'},@{Flag='IsOffline'}
    ) {
        foreach($value in @($true,$null)) {
            $script:disk.$Flag=$value
            @( (Get-RecoveryDiskWipeTargets -Inventory $script:inventory).Disks ).Count | Should -Be 0
        }
    }
    It 'protects <Bus> media' -ForEach @(@{Bus='USB'},@{Bus='SD'},@{Bus='MMC'},@{Bus='Unknown'}) {
        $script:disk.BusType=$Bus
        @((Get-RecoveryDiskWipeTargets -Inventory $script:inventory).Disks).Count | Should -Be 0
    }
    It 'refuses unsafe or unknown disk properties <Property>' -ForEach @(
        @{Property='HealthStatus';Value='Unknown'},@{Property='OperationalStatus';Value=@()},
        @{Property='SafetyFlags';Value=@('DiskHealthUnknown')},@{Property='ProtectedReasons';Value=@('TechnicianDefined')},
        @{Property='StableId';Value=''},@{Property='IdentityKind';Value='Guid'},
        @{Property='PartitionStyle';Value='Unknown'},@{Property='AddressableForMutation';Value=$false},
        @{Property='LogicalSectorSize';Value=0},@{Property='SizeBytes';Value=0}
    ) {
        $script:disk.$Property=$Value
        @((Get-RecoveryDiskWipeTargets -Inventory $script:inventory).Disks).Count | Should -Be 0
    }
    It 'protects Ventoy labels even on a disk reporting SCSI' {
        $script:partition.FileSystemLabel='VTOYEFI'
        @((Get-RecoveryDiskWipeTargets -Inventory $script:inventory).Disks).Count | Should -Be 0
    }
    It 'protects the running recovery payload disk' {
        $script:partition.AccessPaths=@([IO.Path]::GetPathRoot($PSScriptRoot))
        # Windows has drive roots; on Unix the WinPE-only guard still blocks execution.
        if($env:OS -eq 'Windows_NT') { @((Get-RecoveryDiskWipeTargets -Inventory $script:inventory).Disks).Count | Should -Be 0 }
    }
    It 'refuses duplicate stable disk identities' {
        $script:inventory.Disks=@($script:disk,$script:disk)
        { New-RecoveryDiskWipePlan -TargetDiskStableId 'hardware-7' -Inventory $script:inventory } | Should -Throw
    }
    It 'includes every partition and the quick-clear limitation in the review' {
        $script:plan.Parameters.Target.Partitions[0].Label | Should -Be 'Old Windows'
        $script:plan.Parameters.RequiredConfirmation | Should -Be 'Y'
        ($script:plan.Warnings -join ' ') | Should -Match 'does not overwrite every sector'
    }
    It 'clears exactly the confirmed disk and verifies RAW after rescan' {
        $result=Invoke-RecoveryDiskWipe @script:arguments
        $result.Verified | Should -BeTrue
        $result.TargetDiskNumber | Should -Be 7
        $result.PartitionCount | Should -Be 0
        $result.Journal.State | Should -Be 'Completed'
        Should -Invoke -ModuleName Recovery.DiskWipe Invoke-DiskWipeNativeClear -Times 1 -Exactly -ParameterFilter { $Target.Hardware.DiskNumber -eq 7 }
        Should -Invoke -ModuleName Recovery.DiskWipe Invoke-DiskWipeRescan -Times 1 -Exactly -ParameterFilter { $Number -eq 7 }
    }
    It 'requires affirmative confirmation before clearing' {
        $script:arguments.ConfirmationText='n'
        { Invoke-RecoveryDiskWipe @script:arguments } | Should -Throw
        Should -Invoke -ModuleName Recovery.DiskWipe Invoke-DiskWipeNativeClear -Times 0
    }
    It 'refuses execution outside WinPE' {
        Mock -ModuleName Recovery.DiskWipe Test-DiskWipeWinPE { $false }
        { Invoke-RecoveryDiskWipe @script:arguments } | Should -Throw '*WinPE*'
        Should -Invoke -ModuleName Recovery.DiskWipe Invoke-DiskWipeNativeClear -Times 0
    }
    It 'refuses a target changed since review: <Property>' -ForEach @(
        @{Property='DiskNumber';Value=8},@{Property='UniqueId';Value='replacement'},
        @{Property='SerialNumber';Value='OTHER'},@{Property='SizeBytes';Value=128GB},@{Property='IsReadOnly';Value=$true}
    ) {
        $script:disk.$Property=$Value
        { Invoke-RecoveryDiskWipe @script:arguments } | Should -Throw
        Should -Invoke -ModuleName Recovery.DiskWipe Invoke-DiskWipeNativeClear -Times 0
    }
    It 'refuses a partition changed since review' {
        $script:partition.SizeBytes=59GB
        { Invoke-RecoveryDiskWipe @script:arguments } | Should -Throw '*changed*'
        Should -Invoke -ModuleName Recovery.DiskWipe Invoke-DiskWipeNativeClear -Times 0
    }
    It 'refuses a tampered plan even with a newly issued challenge' {
        $script:plan.Parameters.Mode='ZeroAllSectors'
        $script:arguments.Challenge=New-RecoveryOperationConfirmationChallenge -OperationPlan $script:plan
        { Invoke-RecoveryDiskWipe @script:arguments } | Should -Throw '*changed*'
        Should -Invoke -ModuleName Recovery.DiskWipe Invoke-DiskWipeNativeClear -Times 0
    }
    It 'does not clear an already RAW empty disk' {
        $script:inventory=$script:after
        $p=New-RecoveryDiskWipePlan -TargetDiskStableId 'hardware-7' -Inventory $script:inventory
        $c=New-RecoveryOperationConfirmationChallenge -OperationPlan $p
        (Invoke-RecoveryDiskWipe -Plan $p -Challenge $c -ConfirmedPlanId $p.OperationId -ConfirmationText Y).AlreadyEmpty | Should -BeTrue
        Should -Invoke -ModuleName Recovery.DiskWipe Invoke-DiskWipeNativeClear -Times 0
    }
    It 'reports mutation and a journal when clear fails' {
        Mock -ModuleName Recovery.DiskWipe Invoke-DiskWipeNativeClear { throw 'native failure' }
        try { Invoke-RecoveryDiskWipe @script:arguments; throw 'Expected failure' } catch {
            $_.Exception.Data['TargetMutationStarted'] | Should -BeTrue
            $_.Exception.Data['RecoveryJournal'].State | Should -Be 'Failed'
            $_.Exception.Message | Should -Match 'Reinspect'
        }
    }
    It 'fails if the post-clear disk is not RAW and empty' {
        $script:after.Disks[0].PartitionStyle='GPT'
        { Invoke-RecoveryDiskWipe @script:arguments } | Should -Throw '*RAW*'
    }
    It 'fails on rescan errors without claiming success' {
        Mock -ModuleName Recovery.DiskWipe Invoke-DiskWipeRescan { throw 'rescan failure' }
        { Invoke-RecoveryDiskWipe @script:arguments } | Should -Throw '*rescan failure*'
    }
}

Describe 'Disk clear native boundary' {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '../../src/Storage/Recovery.DiskWipe.psd1') -Force
        & (Get-Module Recovery.DiskWipe) {
            if (-not (Get-Command Clear-Disk -ErrorAction SilentlyContinue)) {
                function script:Clear-Disk { param($InputObject,[switch]$RemoveData,[switch]$RemoveOEM,[switch]$Confirm,$ErrorAction) throw 'Test shim must be mocked.' }
            }
        }
    }
    BeforeEach {
        $native=[pscustomobject]@{Number=7;UniqueId='HW7';SerialNumber='SN7';FriendlyName='Spare';Size=64GB;LogicalSectorSize=512;PhysicalSectorSize=4096;BusType='SCSI';IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$false}
        if (Get-Command New-CimInstance -ErrorAction SilentlyContinue) {
            $properties=@{}
            foreach($property in $native.PSObject.Properties){$properties[$property.Name]=$property.Value}
            $properties.BusType=[UInt16]1 # MSFT_Disk uses the numeric SCSI enumeration.
            $native=New-CimInstance -ClassName MSFT_Disk -Namespace root/Microsoft/Windows/Storage -Property $properties -ClientOnly
        }
        $target=[pscustomobject]@{Hardware=[pscustomobject]@{DiskNumber=7;UniqueId='HW7';SerialNumber='SN7';FriendlyName='Spare';SizeBytes=64GB;LogicalSectorSize=512;PhysicalSectorSize=4096;BusType='SCSI'}}
        Mock -ModuleName Recovery.DiskWipe Test-DiskWipeWinPE {$true}
        Mock -ModuleName Recovery.DiskWipe Get-DiskWipeNativeDisk {$native}
        Mock -ModuleName Recovery.DiskWipe Clear-Disk {}
    }
    It 'passes the freshly checked native disk object to Clear-Disk' {
        & (Get-Module Recovery.DiskWipe) {param($t) Invoke-DiskWipeNativeClear -Target $t} $target
        Should -Invoke -ModuleName Recovery.DiskWipe Clear-Disk -Times 1 -Exactly -ParameterFilter {$InputObject.Number -eq 7 -and $InputObject.UniqueId -eq 'HW7' -and $RemoveData -and $RemoveOEM -and $Confirm -eq $false}
    }
    It 'rejects a substituted native device before clearing' {
        $native.UniqueId='OTHER'
        {& (Get-Module Recovery.DiskWipe) {param($t) Invoke-DiskWipeNativeClear -Target $t} $target} | Should -Throw '*hardware*'
        Should -Invoke -ModuleName Recovery.DiskWipe Clear-Disk -Times 0
    }
    It 'checks WinPE again at the native boundary' {
        Mock -ModuleName Recovery.DiskWipe Test-DiskWipeWinPE {$false}
        {& (Get-Module Recovery.DiskWipe) {param($t) Invoke-DiskWipeNativeClear -Target $t} $target} | Should -Throw '*WinPE*'
        Should -Invoke -ModuleName Recovery.DiskWipe Clear-Disk -Times 0
    }
    It 'refuses a disk that becomes boot-critical at the native boundary' {
        $native.IsBoot=$true
        {& (Get-Module Recovery.DiskWipe) {param($t) Invoke-DiskWipeNativeClear -Target $t} $target} | Should -Throw '*IsBoot*'
        Should -Invoke -ModuleName Recovery.DiskWipe Clear-Disk -Times 0
    }
}
