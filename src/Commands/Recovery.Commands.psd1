@{
    RootModule = 'Recovery.Commands.psm1'
    ModuleVersion = '0.3.0'
    GUID = '0c621f92-8e49-4f20-b1c4-e186c4962ee9'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Get-RecoveryCommandCatalog'
        'Invoke-RecoveryCommand'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
