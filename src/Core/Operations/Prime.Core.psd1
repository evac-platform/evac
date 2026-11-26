@{
    RootModule = 'Prime.Core.psm1'
    ModuleVersion = '0.3.0'
    GUID = 'e7ce7cb7-84ba-43e8-9867-f1f765b96ac8'
    Author = 'EVAC contributors'
    Copyright = 'Copyright contributors. Licensed under GPL-3.0-or-later.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Get-PrimeOperationPlanFingerprint'
        'New-PrimeCapability'
        'New-PrimeOperationError'
        'New-PrimeOperationId'
        'New-PrimeOperationPlan'
        'New-PrimeOperationProgress'
        'New-PrimeOperationResult'
        'New-PrimeProviderDescriptor'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
