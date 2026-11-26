@{
    RootModule = 'Prime.RestorePreparation.psm1'
    ModuleVersion = '0.1.0'
    GUID = '5b2f6a10-7c31-4d9e-9a54-3e1d8f0b6c27'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'New-PrimeRestoreWipeLayoutDocument'
        'Get-PrimeRestoreTargetCandidates'
        'New-PrimeWindowsPartitionReformatPlan'
        'Invoke-PrimeWindowsPartitionReformat'
        'Set-PrimeRestoreTargetAccessPaths'
        'New-PrimeRestoreEfiPlan'
        'Invoke-PrimeRestoreEfiPreparation'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
