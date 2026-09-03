@{
    RootModule = 'Recovery.Imaging.psm1'
    ModuleVersion = '0.1.0'
    GUID = '0f1b9425-56e6-4011-ac3c-a06369dc1d8c'
    Author = 'WinPE Recovery Platform contributors'
    Copyright = 'Copyright contributors. Licensed under Apache-2.0.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Get-RecoveryImagingProviders'
        'Invoke-RecoveryImagingOperation'
        'Select-RecoveryImagingProvider'
        'Test-RecoveryProviderCapability'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
