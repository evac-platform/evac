@{
    RootModule = 'Recovery.Core.psm1'
    ModuleVersion = '0.3.0'
    GUID = 'e7ce7cb7-84ba-43e8-9867-f1f765b96ac8'
    Author = 'WinPE Recovery Platform contributors'
    Copyright = 'Copyright contributors. Licensed under GPL-3.0-or-later.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Get-RecoveryOperationPlanFingerprint'
        'New-RecoveryCapability'
        'New-RecoveryOperationError'
        'New-RecoveryOperationId'
        'New-RecoveryOperationPlan'
        'New-RecoveryOperationProgress'
        'New-RecoveryOperationResult'
        'New-RecoveryProviderDescriptor'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
