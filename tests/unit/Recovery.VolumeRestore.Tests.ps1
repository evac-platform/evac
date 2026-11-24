#Requires -Version 5.1
Describe 'Guarded Windows volume restore' {
    BeforeAll {
        $root=Resolve-Path (Join-Path $PSScriptRoot '../..')
        foreach($module in @('Core/Operations/Recovery.Core','Core/Confirmation/Recovery.Confirmation','Restore/Recovery.RestoreInspection','Deployment/Recovery.DeploymentPlanning','Deployment/Recovery.DeploymentExecution','Deployment/Recovery.DeploymentVerification')) {
            Import-Module (Join-Path $root ('src/'+$module+'.psd1')) -Force
        }
        function Write-VolumeRestoreJson($Path,$Value) { [IO.File]::WriteAllText($Path,($Value | ConvertTo-Json -Depth 14)) }
        function New-TestRestorePlan { New-RecoveryOfflineVolumeRestorePlan @script:arguments }
        function Invoke-TestRestore($Plan) {
            $challenge=New-RecoveryOperationConfirmationChallenge -OperationPlan $Plan
            Invoke-RecoveryOfflineVolumeRestore -Plan $Plan -Challenge $challenge -ConfirmedPlanId $Plan.OperationId -ConfirmationText $challenge.RequiredPhrase -Confirm:$false
        }
    }
    BeforeEach {
        $case=Join-Path $TestDrive ([Guid]::NewGuid().ToString())
        $repo=Join-Path $case 'RecoveryImages';$repoId=[Guid]::NewGuid();$setId=[Guid]::NewGuid()
        $set=Join-Path $repo $setId.ToString();$windows=Join-Path $case 'windows';$efi=Join-Path $case 'efi'
        foreach($directory in @((Join-Path $set 'images'),$windows,$efi)) { [void][IO.Directory]::CreateDirectory($directory) }
        $image=Join-Path $set 'images/windows.wim';[IO.File]::WriteAllText($image,'image')
        $hash=(Get-FileHash -LiteralPath $image).Hash.ToLowerInvariant()
        Write-VolumeRestoreJson (Join-Path $repo 'repository.json') @{SchemaId='winpe-recovery.repository';SchemaVersion='1.0';RepositoryId=$repoId.ToString();CreatedAtUtc=[DateTime]::UtcNow.ToString('o');PublicationMode='AtomicRename';FriendlyName='Fixture'}
        Write-VolumeRestoreJson (Join-Path $set 'manifest.json') @{
            SchemaId='winpe-recovery.image-set-manifest';SchemaVersion='1.0';ImageSetId=$setId.ToString();CaptureType='WindowsVolumeCapture';VerificationStatus='Passed'
            Images=@(@{Path='images/windows.wim';Format='WIM';ImageIndex=1;SizeBytes=5})
            Provenance=@{OperationId=[Guid]::NewGuid().ToString();PlatformVersion='0.1.0';ProviderId='microsoft.dism'}
        }
        Write-VolumeRestoreJson (Join-Path $set 'checksums.json') @{SchemaId='winpe-recovery.image-set-checksums';SchemaVersion='1.0';ImageSetId=$setId.ToString();Algorithm='SHA-256';Files=@(@{Path='images/windows.wim';SizeBytes=5;Sha256=$hash})}
        Write-VolumeRestoreJson (Join-Path $set 'metadata.json') @{SchemaId='winpe-recovery.image-set-metadata';SchemaVersion='1.0';ImageSetId=$setId.ToString();FriendlyName='Volume fixture'}
        Write-VolumeRestoreJson (Join-Path $set 'layout.json') @{SchemaId='winpe-recovery.image-set-layout';SchemaVersion='1.0';ImageSetId=$setId.ToString();LayoutKind='WindowsVolume';Partitions=@(@{Order=1;Role='Windows';FileSystem='NTFS';SizeBytes=8GB})}
        $script:inventory=[pscustomobject]@{Disks=@(
            [pscustomobject]@{StableId='target-disk';DiskNumber=7;SizeBytes=10GB;PartitionStyle='GPT';AddressableForMutation=$true;IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$false;ProtectedReasons=@()}
            [pscustomobject]@{StableId='repo-disk';DiskNumber=8;SizeBytes=10GB;PartitionStyle='GPT';AddressableForMutation=$true;IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$false;ProtectedReasons=@()}
        );Partitions=@(
            [pscustomobject]@{StableId='windows-part';DiskNumber=7;SizeBytes=8GB;SizeRemainingBytes=7GB;PartitionRole='BasicData';FileSystem='NTFS';AccessPaths=@($windows);AddressableForMutation=$true;IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$false;ProtectedReasons=@()}
            [pscustomobject]@{StableId='efi-part';DiskNumber=7;SizeBytes=256MB;SizeRemainingBytes=200MB;PartitionRole='EfiSystem';FileSystem='FAT32';AccessPaths=@($efi);AddressableForMutation=$true;IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$false;ProtectedReasons=@()}
            [pscustomobject]@{StableId='repo-part';DiskNumber=8;SizeBytes=8GB;SizeRemainingBytes=4GB;PartitionRole='BasicData';FileSystem='NTFS';AccessPaths=@($case);AddressableForMutation=$true;IsBoot=$false;IsSystem=$false;IsOffline=$false;IsReadOnly=$false;ProtectedReasons=@()}
        )}
        $script:arguments=@{RepositoryId=$repoId;RepositoryPath=$repo;RepositoryDiskStableId='repo-disk';RepositoryPartitionStableId='repo-part';ImageSetId=$setId;ImageIndex=1;ProviderId='microsoft.dism';TargetDiskStableId='target-disk';TargetDiskSizeBytes=10GB;TargetWindowsPartitionStableId='windows-part';TargetWindowsPartitionSizeBytes=8GB;TargetWindowsRoot=$windows;TargetSystemPartitionStableId='efi-part';TargetSystemRoot=$efi;TargetLayoutSnapshot=[pscustomobject]@{DiskStableId='target-disk';PartitionStyle='GPT';BootMode='UEFI';Partitions=@([pscustomobject]@{Role='Windows';PartitionStableId='windows-part'},[pscustomobject]@{Role='System';PartitionStableId='efi-part'})}}
        $script:nativeSize=1GB;$script:nativeAvailable=$true;$script:swapAfterApply=$false;$script:inheritedMarker=$null;$script:inheritedMarkerKind=$null
        foreach($module in @('Recovery.DeploymentPlanning','Recovery.RestoreInspection','Recovery.DeploymentExecution','Recovery.DeploymentVerification')) {
            Mock Get-RecoveryStorageInventory -ModuleName $module { $script:inventory }
        }
        Mock Invoke-RecoveryImagingOperation -ModuleName Recovery.RestoreInspection { [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{MetadataAvailable=$script:nativeAvailable;Images=@([pscustomobject]@{ImageIndex=1;ImageSizeBytes=$script:nativeSize;Architecture=9})}} }
        Mock Select-RecoveryImagingProvider -ModuleName Recovery.DeploymentExecution { [pscustomobject]@{ProviderId='microsoft.dism'} }
        Mock Invoke-RecoveryImagingOperation -ModuleName Recovery.DeploymentExecution {
            foreach($relative in @('Windows/System32/Config/SYSTEM','Windows/System32/Config/SOFTWARE','Windows/System32/ntoskrnl.exe','Windows/System32/winload.efi','Windows/System32/drivers/disk.sys','Windows/System32/drivers/partmgr.sys','Windows/System32/drivers/volmgr.sys')) {
                $path=Join-Path $Parameters.ApplyPath $relative;[void][IO.Directory]::CreateDirectory((Split-Path -Parent $path));[IO.File]::WriteAllText($path,'fixture')
            }
            if ($script:inheritedMarkerKind -eq 'Directory') {
                [void][IO.Directory]::CreateDirectory((Join-Path $Parameters.ApplyPath 'RecoveryPlatform/restore-evidence.json'))
            }
            elseif ($null -ne $script:inheritedMarker) {
                $marker=Join-Path $Parameters.ApplyPath 'RecoveryPlatform/restore-evidence.json';[void][IO.Directory]::CreateDirectory((Split-Path -Parent $marker));[IO.File]::WriteAllText($marker,$script:inheritedMarker)
            }
            if ($script:swapAfterApply) { $script:inventory.Disks[0].StableId='different-disk' }
            [pscustomobject]@{Status='Succeeded';Data=[pscustomobject]@{Applied=$true}}
        }
        Mock Invoke-RecoveryUefiBootFileProvision -ModuleName Recovery.DeploymentExecution {
            foreach($relative in @('EFI/Microsoft/Boot/bootmgfw.efi','EFI/Microsoft/Boot/BCD')) {
                $path=Join-Path $SystemRoot $relative;[void][IO.Directory]::CreateDirectory((Split-Path -Parent $path));[IO.File]::WriteAllText($path,'fixture')
            }
            [pscustomobject]@{Firmware='UEFI'}
        }
        Mock Invoke-RecoveryBcdStoreInspection -ModuleName Recovery.DeploymentVerification { 'path \Windows\system32\winload.efi' }
    }
    It 'plans a distinct volume restore with expanded-space checks without writing' {
        $plan=New-TestRestorePlan
        $plan.OperationType | Should -Be 'RestoreOfflineWindows'
        $plan.Parameters.Source.CaptureType | Should -Be 'WindowsVolumeCapture'
        $plan.Parameters.Restore.RequiredFreeBytes | Should -Be 2GB
        $plan.Parameters.Restore.RequiredFreeBytes | Should -BeGreaterThan $plan.Parameters.Source.SizeBytes
        $plan.PlannedMutations[0].DiagnosticRoot | Should -Be $plan.Parameters.Restore.WorkRoot
        Test-Path $plan.Parameters.Restore.WorkRoot | Should -BeFalse
        @(Get-ChildItem $windows -Force).Count | Should -Be 0
    }
    It 'performs one image hash across inspection, planning and restore in one protected attempt' -Skip:($env:OS -ne 'Windows_NT') {
        Mock Get-RecoveryFileSha256 -ModuleName Recovery.RestoreInspection { (Get-FileHash -LiteralPath $LiteralPath).Hash.ToLowerInvariant() }
        $id=Start-RecoveryRestoreVerificationAttempt
        try {
            $script:arguments.VerificationAttemptId=$id
            [void](Get-RecoveryWindowsVolumeRestoreSource -RepositoryId $repoId -RepositoryPath $repo -ImageSetId $setId -VerificationAttemptId $id)
            [void](Get-RecoveryVolumeRestoreRequirements -ImagePath $image -ProviderId microsoft.dism -VerificationAttemptId $id)
            $plan=New-TestRestorePlan
            (Invoke-TestRestore $plan).Status | Should -Be 'SucceededWithWarnings'
            Should -Invoke Get-RecoveryFileSha256 -ModuleName Recovery.RestoreInspection -Times 1 -Exactly -ParameterFilter { $LiteralPath -eq $image }
            Should -Invoke Invoke-RecoveryImagingOperation -ModuleName Recovery.RestoreInspection -Times 1 -Exactly -ParameterFilter { $OperationType -eq 'InspectWim' }
        } finally { Stop-RecoveryRestoreVerificationAttempt -AttemptId $id }
    }
    It 'retains the generalized deployment type boundary' {
        { New-RecoveryOfflineDeploymentPlan @script:arguments } | Should -Throw '*GeneralizedDeployment*'
        $plan=New-TestRestorePlan;$challenge=New-RecoveryOperationConfirmationChallenge $plan
        { Invoke-RecoveryOfflineDeployment -Plan $plan -Challenge $challenge -ConfirmedPlanId $plan.OperationId -ConfirmationText $challenge.RequiredPhrase -Confirm:$false } | Should -Throw '*supported*'
        Should -Invoke Invoke-RecoveryImagingOperation -ModuleName Recovery.DeploymentExecution -Times 0
    }
    It 'restores from a repository with a uniquely inventoried numeric USB serial identity' {
        $serial='03046424112125063741'
        $script:inventory.Disks[1].StableId=$serial
        $script:arguments.RepositoryDiskStableId=$serial
        $plan=New-TestRestorePlan
        $plan.Parameters.Source.RepositoryDiskStableId | Should -BeExactly $serial
        (Invoke-TestRestore $plan).Status | Should -Be 'SucceededWithWarnings'
    }
    It 'accepts a numeric target stable identity only when uniquely inventoried' {
        $serial='12345678901234567890'
        $script:inventory.Disks[0].StableId=$serial
        $script:arguments.TargetDiskStableId=$serial
        $script:arguments.TargetLayoutSnapshot.DiskStableId=$serial
        (New-TestRestorePlan).Parameters.Target.DiskStableId | Should -BeExactly $serial
    }
    It 'continues to reject raw disk numbers and numeric partition identities' -ForEach @(
        @{Field='RepositoryDiskStableId';Value='8'}
        @{Field='TargetDiskStableId';Value='7'}
        @{Field='RepositoryPartitionStableId';Value='8'}
    ) {
        $script:arguments[$Field]=$Value
        { New-TestRestorePlan } | Should -Throw '*stable identity*'
        Should -Invoke Invoke-RecoveryImagingOperation -ModuleName Recovery.DeploymentExecution -Times 0
    }
    It 'rejects a duplicate numeric disk identity before planning or applying an image' {
        $serial='03046424112125063741'
        $script:inventory.Disks[0].StableId=$serial
        $script:inventory.Disks[1].StableId=$serial
        $script:arguments.RepositoryDiskStableId=$serial
        { New-TestRestorePlan } | Should -Throw '*stable identity*'
        Should -Invoke Invoke-RecoveryImagingOperation -ModuleName Recovery.DeploymentExecution -Times 0
    }
    It 'rejects insufficient expanded capacity during planning' {
        $script:nativeSize=9GB
        { New-TestRestorePlan } | Should -Throw '*insufficient*'
    }
    It 'refuses native inspection failure and unknown expanded size' -ForEach @(@{Kind='Unavailable'},@{Kind='Zero'}) {
        if($Kind -eq 'Unavailable') {$script:nativeAvailable=$false} else {$script:nativeSize=0}
        { New-TestRestorePlan } | Should -Throw '*Native WIM inspection*'
    }
    It 'refuses existing target data without clearing it' {
        [IO.File]::WriteAllText((Join-Path $windows 'keep.txt'),'keep')
        { New-TestRestorePlan } | Should -Throw '*empty*'
        [IO.File]::ReadAllText((Join-Path $windows 'keep.txt')) | Should -Be 'keep'
    }
    It 'rejects unsafe or unknown target flags' -ForEach @(@{Flag='IsBoot';Value=$true},@{Flag='IsReadOnly';Value=$true},@{Flag='IsOffline';Value=$null}) {
        $script:inventory.Disks[0].$Flag=$Value
        { New-TestRestorePlan } | Should -Throw '*safety state*'
    }
    It 'rejects a technician protected target' {
        $script:inventory.Disks[0].ProtectedReasons=@('TechnicianDefined')
        { New-TestRestorePlan } | Should -Throw '*technician protection*'
    }
    It 'applies, provisions boot files, persists all journal checkpoints and verifies without claiming boot success' {
        $plan=New-TestRestorePlan;$result=Invoke-TestRestore $plan
        $result.Status | Should -Be 'SucceededWithWarnings'
        $result.OperationType | Should -Be 'RestoreOfflineWindows'
        $result.Data.Journal.State | Should -Be 'Completed'
        @(Get-ChildItem (Join-Path $plan.Parameters.Restore.WorkRoot '.journal') -File -Recurse).Count | Should -Be 9
        $evidence=Get-Content $result.Data.EvidencePath -Raw | ConvertFrom-Json
        $evidence.SchemaId | Should -Be 'winpe-recovery.restore-evidence'
        $verified=Test-RecoveryOfflineVolumeRestore -Plan $result.Data.VerificationPlan
        $verified.Data.Passed | Should -BeTrue
        $verified.Data.BootTested | Should -BeFalse
        $verified.Data.Assertion | Should -Be 'OfflineVolumeRestoreVerification: Passed'
        Should -Invoke Invoke-RecoveryImagingOperation -ModuleName Recovery.DeploymentExecution -Times 1 -ParameterFilter { $Parameters.ScratchDirectory -like '*RecoveryRestore*scratch' -and $Parameters.LogPath -like '*restore-dism.log' }
        (Get-FileHash $image).Hash.ToLowerInvariant() | Should -Be $hash
    }
    It 'keeps evidence inherited from an earlier restore and writes a new marker' {
        $oldId=[Guid]::NewGuid().ToString()
        $script:inheritedMarker=(@{SchemaId='winpe-recovery.restore-evidence';SchemaVersion='1.0';DeploymentOperationId=$oldId;ImageSetId='older'} | ConvertTo-Json)
        $plan=New-TestRestorePlan;$result=Invoke-TestRestore $plan
        $result.Status | Should -Be 'SucceededWithWarnings'
        $evidence=Get-Content $result.Data.EvidencePath -Raw | ConvertFrom-Json
        $evidence.DeploymentOperationId | Should -Be $plan.OperationId
        $archive=Join-Path $windows ('RecoveryPlatform/restore-evidence.previous-'+$oldId+'.json')
        (Get-Content $archive -Raw | ConvertFrom-Json).DeploymentOperationId | Should -Be $oldId
        ($result.Warnings -join ' ') | Should -Match 'earlier operation.*restore-evidence\.previous-'
        (Test-RecoveryOfflineVolumeRestore -Plan $result.Data.VerificationPlan).Data.Passed | Should -BeTrue
    }
    It 'keeps an unrecognized or damaged pre-existing marker aside and writes a new one' -ForEach @(
        @{Name='zero-filled';Zeros=960;Text=''}
        @{Name='not json';Text='not json at all'}
        @{Name='another schema';Text='{"SchemaId":"something.else"}'}
    ) {
        # NUL characters cannot appear in test data: the NUnit XML report rejects them.
        $content=if ($Zeros) { [string][char]0 * $Zeros } else { $Text }
        $script:inheritedMarker=$content
        $plan=New-TestRestorePlan;$result=Invoke-TestRestore $plan
        $result.Status | Should -Be 'SucceededWithWarnings'
        (Get-Content $result.Data.EvidencePath -Raw | ConvertFrom-Json).DeploymentOperationId | Should -Be $plan.OperationId
        $archived=@(Get-ChildItem (Join-Path $windows 'RecoveryPlatform') -Filter 'restore-evidence.previous-*.json')
        $archived.Count | Should -Be 1
        [IO.File]::ReadAllText($archived[0].FullName) | Should -Be $content
        ($result.Warnings -join ' ') | Should -Match 'kept as restore-evidence\.previous-'
    }
    It 'refuses a pre-existing marker that is a directory' {
        $script:inheritedMarkerKind='Directory'
        $plan=New-TestRestorePlan;$result=Invoke-TestRestore $plan
        $result.Status | Should -Be 'Failed'
        $result.Errors[0].TechnicalDetails | Should -BeLike '*not a regular file*'
    }
    It 'refuses a marker already written by the same operation' {
        $plan=New-TestRestorePlan
        $script:inheritedMarker=(@{SchemaId='winpe-recovery.restore-evidence';DeploymentOperationId=$plan.OperationId} | ConvertTo-Json)
        $result=Invoke-TestRestore $plan
        $result.Status | Should -Be 'Failed'
        $result.Errors[0].TechnicalDetails | Should -BeLike '*already written by this operation*'
    }
    It 'rejects a mismatched confirmation before creating diagnostics or applying an image' {
        $plan=New-TestRestorePlan;$challenge=New-RecoveryOperationConfirmationChallenge $plan
        { Invoke-RecoveryOfflineVolumeRestore -Plan $plan -Challenge $challenge -ConfirmedPlanId $plan.OperationId -ConfirmationText 'wrong' -Confirm:$false } | Should -Throw
        Test-Path $plan.Parameters.Restore.WorkRoot | Should -BeFalse
        Should -Invoke Invoke-RecoveryImagingOperation -ModuleName Recovery.DeploymentExecution -Times 0
    }
    It 'rejects changed source bytes after review' {
        $plan=New-TestRestorePlan;[IO.File]::WriteAllText($image,'other')
        { Invoke-TestRestore $plan } | Should -Throw '*SHA-256*'
        Test-Path $plan.Parameters.Restore.WorkRoot | Should -BeFalse
    }
    It 'rejects metadata changed after review' {
        $plan=New-TestRestorePlan
        [IO.File]::AppendAllText((Join-Path $set 'layout.json'),' ')
        { Invoke-TestRestore $plan } | Should -Throw '*metadata binding changed*'
    }
    It 'rejects target identity changes before applying' {
        $plan=New-TestRestorePlan;$script:inventory.Disks[0].StableId='different'
        { Invoke-TestRestore $plan } | Should -Throw '*identity*'
        Should -Invoke Invoke-RecoveryImagingOperation -ModuleName Recovery.DeploymentExecution -Times 0
    }
    It 'revalidates target identity after apply before boot-file writes' {
        $plan=New-TestRestorePlan;$script:swapAfterApply=$true
        $result=Invoke-TestRestore $plan
        $result.Status | Should -Be 'Failed'
        $result.Data.Journal.State | Should -Be 'Failed'
        Should -Invoke Invoke-RecoveryUefiBootFileProvision -ModuleName Recovery.DeploymentExecution -Times 0
        @(Get-ChildItem (Join-Path $plan.Parameters.Restore.WorkRoot '.journal') -File -Recurse).Count | Should -BeGreaterThan 3
    }
    It 'preserves a failed checkpoint if boot provisioning fails' {
        $plan=New-TestRestorePlan
        Mock Invoke-RecoveryUefiBootFileProvision -ModuleName Recovery.DeploymentExecution { throw 'native boot failure' }
        $result=Invoke-TestRestore $plan
        $result.Status | Should -Be 'Failed'
        $result.Errors[0].TechnicalDetails | Should -Be 'native boot failure'
        $result.Data.Journal.State | Should -Be 'Failed'
        Test-Path (Join-Path $windows 'RecoveryPlatform/restore-evidence.json') | Should -BeFalse
    }
    It 'fails structural verification if no BCD loader entry exists' {
        $plan=New-TestRestorePlan;$result=Invoke-TestRestore $plan
        Mock Invoke-RecoveryBcdStoreInspection -ModuleName Recovery.DeploymentVerification { 'no loader' }
        $verified=Test-RecoveryOfflineVolumeRestore -Plan $result.Data.VerificationPlan
        $verified.Status | Should -Be 'Failed'
        $verified.Data.BootTested | Should -BeFalse
    }
    It 'cancels before the first mutation without creating diagnostics' {
        $plan=New-TestRestorePlan;$challenge=New-RecoveryOperationConfirmationChallenge $plan
        $token=New-Object Threading.CancellationTokenSource;$token.Cancel()
        try {
            $result=Invoke-RecoveryOfflineVolumeRestore -Plan $plan -Challenge $challenge -ConfirmedPlanId $plan.OperationId -ConfirmationText $challenge.RequiredPhrase -CancellationToken $token.Token -Confirm:$false
            $result.Status | Should -Be 'Cancelled'
            Test-Path $plan.Parameters.Restore.WorkRoot | Should -BeFalse
            Should -Invoke Invoke-RecoveryImagingOperation -ModuleName Recovery.DeploymentExecution -Times 0
        } finally { $token.Dispose() }
    }
}
