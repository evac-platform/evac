@{
    RootModule = 'Recovery.BootRepairPlanning.psm1'
    ModuleVersion = '0.1.0'
    GUID = 'd6127e79-cb38-4ec5-a5df-e88f5ae832c6'
    Author = 'WinPE Recovery Platform contributors'
    Copyright = 'Copyright contributors. Licensed under GPL-3.0-or-later.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Get-RecoveryBootDiagnosis'
        'New-RecoveryBootRepairPlan'
        'New-RecoveryBootRepairVerificationPlan'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
