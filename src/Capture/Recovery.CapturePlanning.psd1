@{
    RootModule = 'Recovery.CapturePlanning.psm1'
    ModuleVersion = '0.1.0'
    GUID = '333e6798-486e-4bb3-8235-f6188f450c66'
    Author = 'WinPE Recovery Platform contributors'
    Copyright = 'Copyright contributors. Licensed under GPL-3.0-or-later.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Get-RecoveryCaptureStorageBinding'
        'New-RecoveryOfflineCapturePlan'
        'New-RecoveryCaptureVerificationPlan'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
