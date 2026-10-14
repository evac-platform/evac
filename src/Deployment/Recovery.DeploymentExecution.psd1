@{
    RootModule = 'Recovery.DeploymentExecution.psm1'
    ModuleVersion = '0.1.0'
    GUID = '2e20b898-7224-490b-9ec9-a72e9ee829d3'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Invoke-RecoveryOfflineDeployment'
        'Invoke-RecoveryOfflineVolumeRestore'
        'Invoke-RecoveryUefiBootFileProvision'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
