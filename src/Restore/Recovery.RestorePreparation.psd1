@{
    RootModule = 'Recovery.RestorePreparation.psm1'
    ModuleVersion = '0.1.0'
    GUID = '5b2f6a10-7c31-4d9e-9a54-3e1d8f0b6c27'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'New-RecoveryRestoreWipeLayoutDocument'
        'Get-RecoveryRestoreTargetCandidates'
        'New-RecoveryWindowsPartitionReformatPlan'
        'Invoke-RecoveryWindowsPartitionReformat'
        'Set-RecoveryRestoreTargetAccessPaths'
        'New-RecoveryRestoreEfiPlan'
        'Invoke-RecoveryRestoreEfiPreparation'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
