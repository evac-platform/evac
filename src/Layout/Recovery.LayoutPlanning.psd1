@{
    RootModule = 'Recovery.LayoutPlanning.psm1'
    ModuleVersion = '0.3.0'
    GUID = 'fca346c2-88dd-4f72-a4f3-276633a39de6'
    Author = 'WinPE Recovery Platform contributors'
    Copyright = 'Copyright contributors. Licensed under GPL-3.0-or-later.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'New-RecoveryBareMetalLayoutPlan'
        'New-RecoveryLayoutVerificationPlan'
        'Get-RecoveryDiskSnapshotFingerprint'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
