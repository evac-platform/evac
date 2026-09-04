@{
    RootModule = 'Recovery.BootRepairVerification.psm1'
    ModuleVersion = '0.1.0'
    GUID = 'ad28d23f-1a51-44f3-9299-df33e8dc157c'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Invoke-RecoveryBcdStoreInspection'
        'Test-RecoveryUefiBootRepair'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
