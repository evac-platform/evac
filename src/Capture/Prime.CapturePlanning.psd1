@{
    RootModule = 'Prime.CapturePlanning.psm1'
    ModuleVersion = '0.1.0'
    GUID = '333e6798-486e-4bb3-8235-f6188f450c66'
    Author = 'EVAC contributors'
    Copyright = 'Copyright contributors. Licensed under GPL-3.0-or-later.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Get-PrimeCaptureStorageBinding'
        'New-PrimeOfflineCapturePlan'
        'New-PrimeCaptureVerificationPlan'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
