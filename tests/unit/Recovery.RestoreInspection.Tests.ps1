#Requires -Version 5.1
Describe 'Recovery.RestoreInspection' {
    BeforeAll {
        $modulePath = Join-Path (Resolve-Path (Join-Path $PSScriptRoot '../..')) 'src/Restore/Recovery.RestoreInspection.psd1'
        function Write-RestoreFixtureJson($Path,$Value) {
            [IO.File]::WriteAllText($Path,($Value | ConvertTo-Json -Depth 12))
        }
    }
    BeforeEach {
        Import-Module $modulePath -Force
        $repositoryId = [Guid]::NewGuid()
        $imageSetId = [Guid]::NewGuid()
        $repository = Join-Path $TestDrive (([Guid]::NewGuid().ToString()) + '/RecoveryImages')
        $setRoot = Join-Path $repository $imageSetId.ToString()
        $images = Join-Path $setRoot 'images'
        [void][IO.Directory]::CreateDirectory($images)
        $wim = Join-Path $images 'windows.wim'
        # Deliberately synthetic bytes: this service must not imply native WIM validity.
        [IO.File]::WriteAllText($wim,'image')
        $sha = (Get-FileHash -LiteralPath $wim).Hash.ToLowerInvariant()
        Write-RestoreFixtureJson (Join-Path $repository 'repository.json') @{
            SchemaId='winpe-recovery.repository';SchemaVersion='1.0';RepositoryId=$repositoryId.ToString()
            CreatedAtUtc=[DateTime]::UtcNow.ToString('o');FriendlyName='Restore fixture';PublicationMode='AtomicRename'
        }
        $manifest = @{
            SchemaId='winpe-recovery.image-set-manifest';SchemaVersion='1.0';ImageSetId=$imageSetId.ToString()
            CreatedAtUtc=[DateTime]::UtcNow.ToString('o');CaptureType='WindowsVolumeCapture';VerificationStatus='Passed'
            Images=@(@{Path='images/windows.wim';Format='WIM';ImageIndex=1;SizeBytes=5})
            Provenance=@{OperationId=[Guid]::NewGuid().ToString();PlatformVersion='0.1.0';ProviderId='microsoft.dism'}
        }
        $layout = @{
            SchemaId='winpe-recovery.image-set-layout';SchemaVersion='1.0';ImageSetId=$imageSetId.ToString()
            LayoutKind='WindowsVolume';Partitions=@(@{Order=1;Role='Windows';FileSystem='NTFS';SizeBytes=500000000000})
        }
        $checksums = @{
            SchemaId='winpe-recovery.image-set-checksums';SchemaVersion='1.0';ImageSetId=$imageSetId.ToString()
            Algorithm='SHA-256';Files=@(@{Path='images/windows.wim';SizeBytes=5;Sha256=$sha})
        }
        Write-RestoreFixtureJson (Join-Path $setRoot 'manifest.json') $manifest
        Write-RestoreFixtureJson (Join-Path $setRoot 'layout.json') $layout
        Write-RestoreFixtureJson (Join-Path $setRoot 'checksums.json') $checksums
        Write-RestoreFixtureJson (Join-Path $setRoot 'metadata.json') @{
            SchemaId='winpe-recovery.image-set-metadata';SchemaVersion='1.0';ImageSetId=$imageSetId.ToString();FriendlyName='Windows recovery'
        }
        $parameters = @{RepositoryId=$repositoryId;RepositoryPath=$repository;ImageSetId=$imageSetId}
    }
    It 'binds source integrity without authorizing restore or inferring target capacity from compressed size' {
        $before = @(Get-ChildItem -LiteralPath $repository -File -Recurse | ForEach-Object { $_.FullName + ':' + (Get-FileHash -LiteralPath $_.FullName).Hash })
        $r = Get-RecoveryWindowsVolumeRestoreSource @parameters
        $r.IntegrityPassed | Should -BeTrue
        $r.AuthorizesMutation | Should -BeFalse
        $r.NativeInspectionRequired | Should -BeTrue
        $r.BootQualification | Should -Be 'Pending'
        $r.Scope | Should -Be 'WindowsVolumeOnly'
        $r.ImageSetId | Should -Be $imageSetId
        $r.Sha256 | Should -Be $sha
        $r.StoredSizeBytes | Should -Be 5
        $r.OriginalWindowsVolumeSizeBytes | Should -Be 500000000000
        $r.MetadataSha256.manifest | Should -Match '^[a-f0-9]{64}$'
        $after = @(Get-ChildItem -LiteralPath $repository -File -Recurse | ForEach-Object { $_.FullName + ':' + (Get-FileHash -LiteralPath $_.FullName).Hash })
        ($after -join '|') | Should -Be ($before -join '|')
    }
    It 'hashes once per protected attempt and blocks image writes until the attempt closes' -Skip:($env:OS -ne 'Windows_NT') {
        Mock Get-RecoveryFileSha256 -ModuleName Recovery.RestoreInspection { (Get-FileHash -LiteralPath $LiteralPath).Hash.ToLowerInvariant() }
        $id=Start-RecoveryRestoreVerificationAttempt
        try {
            $one=Get-RecoveryWindowsVolumeRestoreSource @parameters -VerificationAttemptId $id
            $two=Get-RecoveryWindowsVolumeRestoreSource @parameters -VerificationAttemptId $id
            $two.Sha256 | Should -Be $one.Sha256
            { $handle=[IO.File]::Open($wim,[IO.FileMode]::Open,[IO.FileAccess]::Write,[IO.FileShare]::ReadWrite); $handle.Dispose() } | Should -Throw
            Should -Invoke Get-RecoveryFileSha256 -ModuleName Recovery.RestoreInspection -Times 1 -Exactly -ParameterFilter { $LiteralPath -eq $wim }
        } finally { Stop-RecoveryRestoreVerificationAttempt -AttemptId $id }
        $handle=[IO.File]::OpenWrite($wim);$handle.Dispose()
    }
    It 'requires a fresh hash in each new attempt even when the saved dates are unchanged' {
        Mock Get-RecoveryFileSha256 -ModuleName Recovery.RestoreInspection { (Get-FileHash -LiteralPath $LiteralPath).Hash.ToLowerInvariant() }
        foreach ($n in 1..2) {
            $id=Start-RecoveryRestoreVerificationAttempt
            try { [void](Get-RecoveryWindowsVolumeRestoreSource @parameters -VerificationAttemptId $id) }
            finally { Stop-RecoveryRestoreVerificationAttempt -AttemptId $id }
        }
        Should -Invoke Get-RecoveryFileSha256 -ModuleName Recovery.RestoreInspection -Times 2 -Exactly -ParameterFilter { $LiteralPath -eq $wim }
    }
    It 'rehashes when custody is lost and detects same-length corruption' -Skip:($env:OS -ne 'Windows_NT') {
        Mock Get-RecoveryFileSha256 -ModuleName Recovery.RestoreInspection { (Get-FileHash -LiteralPath $LiteralPath).Hash.ToLowerInvariant() }
        $id=Start-RecoveryRestoreVerificationAttempt
        try {
            [void](Get-RecoveryWindowsVolumeRestoreSource @parameters -VerificationAttemptId $id)
            InModuleScope Recovery.RestoreInspection -Parameters @{Id=$id} {
                param($Id)
                $script:restoreVerificationAttempts[$Id.ToString()].Lease.Dispose()
            }
            [IO.File]::WriteAllText($wim,'other')
            { Get-RecoveryWindowsVolumeRestoreSource @parameters -VerificationAttemptId $id } | Should -Throw '*SHA-256 mismatch*'
            Should -Invoke Get-RecoveryFileSha256 -ModuleName Recovery.RestoreInspection -Times 2 -Exactly -ParameterFilter { $LiteralPath -eq $wim }
        } finally { Stop-RecoveryRestoreVerificationAttempt -AttemptId $id }
    }
    It 'invalidates reuse when image metadata changes within an attempt' -Skip:($env:OS -ne 'Windows_NT') {
        Mock Get-RecoveryFileSha256 -ModuleName Recovery.RestoreInspection { (Get-FileHash -LiteralPath $LiteralPath).Hash.ToLowerInvariant() }
        $id=Start-RecoveryRestoreVerificationAttempt
        try {
            [void](Get-RecoveryWindowsVolumeRestoreSource @parameters -VerificationAttemptId $id)
            $metadataPath=Join-Path $setRoot 'metadata.json'
            $metadata=Get-Content $metadataPath -Raw | ConvertFrom-Json
            $metadata.FriendlyName='Changed image description'
            Write-RestoreFixtureJson $metadataPath $metadata
            [void](Get-RecoveryWindowsVolumeRestoreSource @parameters -VerificationAttemptId $id)
            Should -Invoke Get-RecoveryFileSha256 -ModuleName Recovery.RestoreInspection -Times 2 -Exactly -ParameterFilter { $LiteralPath -eq $wim }
        } finally { Stop-RecoveryRestoreVerificationAttempt -AttemptId $id }
    }
    It 'does not trust an unknown or serialized attempt identifier' {
        Mock Get-RecoveryFileSha256 -ModuleName Recovery.RestoreInspection { (Get-FileHash -LiteralPath $LiteralPath).Hash.ToLowerInvariant() }
        $id=[Guid]::NewGuid()
        1..2 | ForEach-Object { [void](Get-RecoveryWindowsVolumeRestoreSource @parameters -VerificationAttemptId $id) }
        Should -Invoke Get-RecoveryFileSha256 -ModuleName Recovery.RestoreInspection -Times 2 -Exactly -ParameterFilter { $LiteralPath -eq $wim }
    }
    It 'falls back to full validation when read protection is unavailable' {
        Mock New-RecoveryRestoreImageReadLease -ModuleName Recovery.RestoreInspection { $null }
        Mock Get-RecoveryFileSha256 -ModuleName Recovery.RestoreInspection { (Get-FileHash -LiteralPath $LiteralPath).Hash.ToLowerInvariant() }
        $id=Start-RecoveryRestoreVerificationAttempt
        try { 1..2 | ForEach-Object { [void](Get-RecoveryWindowsVolumeRestoreSource @parameters -VerificationAttemptId $id) } }
        finally { Stop-RecoveryRestoreVerificationAttempt -AttemptId $id }
        Should -Invoke Get-RecoveryFileSha256 -ModuleName Recovery.RestoreInspection -Times 2 -Exactly -ParameterFilter { $LiteralPath -eq $wim }
    }
    It 'requires explicit matching repository identity' {
        $parameters.RepositoryId = [Guid]::NewGuid()
        { Get-RecoveryWindowsVolumeRestoreSource @parameters } | Should -Throw '*identity*'
    }
    It 'rejects empty explicit identities' {
        $parameters.ImageSetId = [Guid]::Empty
        { Get-RecoveryWindowsVolumeRestoreSource @parameters } | Should -Throw '*non-empty*'
    }
    It 'rejects generalized deployment sources without weakening the deployment boundary' {
        $manifest.CaptureType = 'GeneralizedDeployment'
        $manifest.GeneralizationDeclaration = @{DeclaredByTechnician=$true}
        Write-RestoreFixtureJson (Join-Path $setRoot 'manifest.json') $manifest
        { Get-RecoveryWindowsVolumeRestoreSource @parameters } | Should -Throw '*WindowsVolumeCapture*'
    }
    It 'rejects unverified or quarantined sets' -ForEach @(@{State='Unverified'},@{State='Quarantined'}) {
        if ($State -eq 'Quarantined') { [IO.File]::WriteAllText((Join-Path $setRoot 'QUARANTINED'),'test') }
        else { $manifest.VerificationStatus='NotRun';Write-RestoreFixtureJson (Join-Path $setRoot 'manifest.json') $manifest }
        { Get-RecoveryWindowsVolumeRestoreSource @parameters } | Should -Throw '*available*'
    }
    It 'detects same-size image corruption despite an Available catalog entry' {
        [IO.File]::WriteAllText($wim,'other')
        { Get-RecoveryWindowsVolumeRestoreSource @parameters } | Should -Throw '*SHA-256 mismatch*'
    }
    It 'rejects ambiguous checksums' {
        $checksums.Files += $checksums.Files[0]
        Write-RestoreFixtureJson (Join-Path $setRoot 'checksums.json') $checksums
        { Get-RecoveryWindowsVolumeRestoreSource @parameters } | Should -Throw '*unambiguous*'
    }
    It 'rejects multiple image records' {
        $manifest.Images += $manifest.Images[0]
        Write-RestoreFixtureJson (Join-Path $setRoot 'manifest.json') $manifest
        { Get-RecoveryWindowsVolumeRestoreSource @parameters } | Should -Throw '*exactly one WIM*'
    }
    It 'rejects unsupported or missing source volume scope' -ForEach @(@{Field='LayoutKind';Value='SemanticDisk'},@{Field='FileSystem';Value='FAT32'},@{Field='SizeBytes';Value=0}) {
        if($Field -eq 'LayoutKind') { $layout.LayoutKind=$Value }
        else { $layout.Partitions[0][$Field]=$Value }
        Write-RestoreFixtureJson (Join-Path $setRoot 'layout.json') $layout
        { Get-RecoveryWindowsVolumeRestoreSource @parameters } | Should -Throw '*Windows NTFS volume*'
    }
    It 'detects metadata changing while the WIM is hashed' {
        Mock Get-RecoveryFileSha256 -ModuleName Recovery.RestoreInspection -MockWith {
            return (Get-FileHash -LiteralPath $LiteralPath).Hash.ToLowerInvariant()
        }
        Mock Get-RecoveryFileSha256 -ModuleName Recovery.RestoreInspection -ParameterFilter { $LiteralPath -like '*.wim' } -MockWith {
            [IO.File]::AppendAllText((Join-Path (Split-Path (Split-Path $LiteralPath -Parent) -Parent) 'manifest.json'),' ')
            return (Get-FileHash -LiteralPath $LiteralPath).Hash.ToLowerInvariant()
        }
        { Get-RecoveryWindowsVolumeRestoreSource @parameters } | Should -Throw '*metadata changed*'
    }
    It 'rejects traversal in the manifest image path' {
        $manifest.Images[0].Path='../outside.wim'
        Write-RestoreFixtureJson (Join-Path $setRoot 'manifest.json') $manifest
        { Get-RecoveryWindowsVolumeRestoreSource @parameters } | Should -Throw '*available*'
    }
    It 'rejects a reparse point in a parent directory' -Skip:($env:OS -ne 'Windows_NT') {
        $real = Join-Path $setRoot 'actual-images'
        Move-Item -LiteralPath $images -Destination $real
        New-Item -ItemType Junction -Path $images -Target $real | Out-Null
        { Get-RecoveryWindowsVolumeRestoreSource @parameters } | Should -Throw '*reparse*'
        # Remove only the junction itself, preserving the real fixture directory.
        [IO.Directory]::Delete($images)
    }
    It 'binds the commit marker for repositories using marker publication' {
        $markerPath=Join-Path $repository 'repository.json'
        $marker=Get-Content $markerPath -Raw | ConvertFrom-Json
        $marker.PublicationMode='CommitMarker'
        Write-RestoreFixtureJson $markerPath $marker
        { Get-RecoveryWindowsVolumeRestoreSource @parameters } | Should -Throw '*available*'
        [IO.File]::WriteAllText((Join-Path $setRoot 'COMMITTED'),'committed')
        $r=Get-RecoveryWindowsVolumeRestoreSource @parameters
        $r.MetadataSha256.Committed | Should -Match '^[a-f0-9]{64}$'
    }
}
