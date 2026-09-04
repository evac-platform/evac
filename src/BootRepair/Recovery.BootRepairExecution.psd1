@{
    RootModule = 'Recovery.BootRepairExecution.psm1'
    ModuleVersion = '0.1.0'
    GUID = 'afba5a89-258a-4aa2-88b7-79a5f0d33064'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Invoke-RecoveryUefiBootRepair'
        'Invoke-RecoveryBcdBoot'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
