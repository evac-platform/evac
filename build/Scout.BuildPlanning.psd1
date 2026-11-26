@{
    RootModule = 'Scout.BuildPlanning.psm1'
    ModuleVersion = '0.1.0'
    GUID = '75acbff9-b687-4f88-aef8-6068fabfd916'
    Author = 'EVAC contributors'
    Copyright = 'Copyright contributors. Licensed under GPL-3.0-or-later.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Assert-ScoutBuildProfileImage'
        'Import-ScoutWinPEBuildProfile'
        'New-ScoutImageBuildPlan'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
