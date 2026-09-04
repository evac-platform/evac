@{
    RootModule = 'Recovery.Confirmation.psm1'
    ModuleVersion = '0.2.0'
    GUID = 'e57185d1-0738-4479-8b87-af049233299a'
    Author = 'WinPE Recovery Platform contributors'
    Copyright = 'Copyright contributors. Licensed under Apache-2.0.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'New-RecoveryOperationConfirmationChallenge'
        'Test-RecoveryOperationConfirmation'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
