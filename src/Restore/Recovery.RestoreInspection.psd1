@{
    RootModule = 'Recovery.RestoreInspection.psm1'
    ModuleVersion = '0.1.0'
    GUID = 'df97520a-919f-43d4-aac1-c18d95bf9ad2'
    PowerShellVersion = '5.1'
    FunctionsToExport = @('Get-RecoveryWindowsVolumeRestoreSource','Get-RecoveryVolumeRestoreRequirements','Assert-RecoveryVolumeRestoreTarget','Assert-RecoveryVolumeRestoreExecutionSource','Start-RecoveryRestoreVerificationAttempt','Stop-RecoveryRestoreVerificationAttempt')
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
