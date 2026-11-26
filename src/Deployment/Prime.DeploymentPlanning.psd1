@{
    RootModule = 'Prime.DeploymentPlanning.psm1'
    ModuleVersion = '0.1.0'
    GUID = 'cb294d25-ed09-41ff-921d-88e2ac017f1d'
    Author = 'EVAC contributors'
    Copyright = 'Copyright contributors. Licensed under GPL-3.0-or-later.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'New-PrimeOfflineDeploymentPlan'
        'New-PrimeOfflineDeploymentVerificationPlan'
        'New-PrimeOfflineVolumeRestorePlan'
        'New-PrimeOfflineVolumeRestoreVerificationPlan'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
