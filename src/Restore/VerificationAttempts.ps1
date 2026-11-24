# Attempt IDs are explicit across command/planning boundaries. Handles and hash
# custody remain private here and must never be serialized into plans or logs.
$script:restoreVerificationAttempts=@{}
$ExecutionContext.SessionState.Module.OnRemove={
    foreach ($entry in $script:restoreVerificationAttempts.Values) {
        if ($null -ne $entry.Lease) { $entry.Lease.Dispose() }
    }
}

function Start-RecoveryRestoreVerificationAttempt {
    $id=[Guid]::NewGuid()
    $script:restoreVerificationAttempts[$id.ToString()]=@{Lease=$null;ImagePath='';MetadataKey='';Sha256='';Requirements=$null;ProviderId=''}
    return $id
}

function Stop-RecoveryRestoreVerificationAttempt {
    param([Guid]$AttemptId)
    $key=$AttemptId.ToString()
    if ($script:restoreVerificationAttempts.ContainsKey($key)) {
        $entry=$script:restoreVerificationAttempts[$key]
        if ($null -ne $entry.Lease) { $entry.Lease.Dispose() }
        $script:restoreVerificationAttempts.Remove($key)
    }
}

function New-RecoveryRestoreImageReadLease {
    param([string]$ImagePath)
    # Unsupported hosts/filesystems safely retain full revalidation.
    try {
        if ($null -eq ('Recovery.Restore.ImageReadLease' -as [type])) {
            Add-Type -Path (Join-Path $PSScriptRoot 'RestoreImageReadLease.cs') -ErrorAction Stop
        }
        return New-Object Recovery.Restore.ImageReadLease($ImagePath)
    } catch { return $null }
}

function Get-RecoveryRestoreImageSha256 {
    param([string]$ImagePath,[string]$MetadataKey,[Guid]$VerificationAttemptId)
    $entry=$null
    if ($script:restoreVerificationAttempts.ContainsKey($VerificationAttemptId.ToString())) {
        $entry=$script:restoreVerificationAttempts[$VerificationAttemptId.ToString()]
    }
    if ($null -ne $entry) {
        if ($null -ne $entry.Lease -and $entry.ImagePath -ieq $ImagePath -and
            $entry.MetadataKey -ceq $MetadataKey -and $entry.Sha256 -and $entry.Lease.IsCurrent()) {
            return [string]$entry.Sha256
        }
        if ($null -ne $entry.Lease) { $entry.Lease.Dispose() }
        $entry.Lease=$null; $entry.Sha256=''; $entry.Requirements=$null; $entry.ProviderId=''
        $entry.Lease=New-RecoveryRestoreImageReadLease -ImagePath $ImagePath
    }
    try {
        $sha=Get-RecoveryFileSha256 -LiteralPath $ImagePath -Activity 'Checking restore source'
        if ($null -ne $entry -and $null -ne $entry.Lease -and $entry.Lease.IsCurrent()) {
            $entry.ImagePath=$ImagePath; $entry.MetadataKey=$MetadataKey; $entry.Sha256=$sha
        }
        return $sha
    }
    catch {
        if ($null -ne $entry -and $null -ne $entry.Lease) { $entry.Lease.Dispose(); $entry.Lease=$null }
        throw
    }
}
