@{
    RootModule = 'Recovery.BuildPlanning.psm1'
    ModuleVersion = '0.1.0'
    GUID = '75acbff9-b687-4f88-aef8-6068fabfd916'
    Author = 'WinPE Recovery Platform contributors'
    Copyright = 'Copyright contributors. Licensed under Apache-2.0.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Assert-RecoveryBuildProfileImage'
        'Import-RecoveryWinPEBuildProfile'
        'New-RecoveryImageBuildPlan'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
