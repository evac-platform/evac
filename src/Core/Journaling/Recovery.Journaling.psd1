@{
    RootModule = 'Recovery.Journaling.psm1'
    ModuleVersion = '0.2.0'
    GUID = 'f9e3bb62-38ca-4890-a8e9-e086ee63a080'
    Author = 'WinPE Recovery Platform contributors'
    Copyright = 'Copyright contributors. Licensed under GPL-3.0-or-later.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Add-RecoveryOperationCheckpoint'
        'New-RecoveryOperationJournal'
        'Read-RecoveryOperationJournalSnapshot'
        'Save-RecoveryOperationJournalSnapshot'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
