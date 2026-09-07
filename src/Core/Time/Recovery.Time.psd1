@{
    RootModule = 'Recovery.Time.psm1'
    ModuleVersion = '0.1.0'
    GUID = 'f40fe87d-bf6a-4d12-8fca-493aa1c4f944'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Get-RecoveryLocalNow'
        'Get-RecoveryTimestamp'
        'Get-RecoveryTimeStatus'
        'Get-RecoveryUtcNow'
        'Initialize-RecoveryTime'
        'New-RecoveryManualTimeCorrectionPlan'
        'Set-RecoveryManualTime'
        'Set-RecoveryRuntimeTimeZone'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
