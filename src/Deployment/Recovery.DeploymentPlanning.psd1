@{
    RootModule = 'Recovery.DeploymentPlanning.psm1'
    ModuleVersion = '0.1.0'
    GUID = 'cb294d25-ed09-41ff-921d-88e2ac017f1d'
    Author = 'WinPE Recovery Platform contributors'
    Copyright = 'Copyright contributors. Licensed under GPL-3.0-or-later.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'New-RecoveryOfflineDeploymentPlan'
        'New-RecoveryOfflineDeploymentVerificationPlan'
        'New-RecoveryOfflineVolumeRestorePlan'
        'New-RecoveryOfflineVolumeRestoreVerificationPlan'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
