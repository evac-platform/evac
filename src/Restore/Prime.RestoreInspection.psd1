@{
    RootModule = 'Prime.RestoreInspection.psm1'
    ModuleVersion = '0.1.0'
    GUID = 'df97520a-919f-43d4-aac1-c18d95bf9ad2'
    PowerShellVersion = '5.1'
    FunctionsToExport = @('Get-PrimeWindowsVolumeRestoreSource','Get-PrimeVolumeRestoreRequirements','Assert-PrimeVolumeRestoreTarget','Assert-PrimeVolumeRestoreExecutionSource','Start-PrimeRestoreVerificationAttempt','Stop-PrimeRestoreVerificationAttempt')
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
