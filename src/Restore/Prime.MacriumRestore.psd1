@{
    RootModule = 'Prime.MacriumRestore.psm1'
    ModuleVersion = '0.1.0'
    GUID = '8d3f2c41-6e0b-4a7d-b5c9-2f1e7a9d4b63'
    PowerShellVersion = '5.1'
    Description = 'Read, verify and restore Macrium Reflect 8 full disk images (.mrimg) without Macrium software.'
    FunctionsToExport = @(
        'Get-PrimeMacriumImage'
        'Test-PrimeMacriumImage'
        'Find-PrimeMacriumImageFile'
        'Get-PrimeMacriumRestoreTargets'
        'New-PrimeMacriumRestorePlan'
        'Invoke-PrimeMacriumRestore'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
