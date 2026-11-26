@{
    RootModule = 'Prime.Time.psm1'
    ModuleVersion = '0.1.0'
    GUID = 'f40fe87d-bf6a-4d12-8fca-493aa1c4f944'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Get-PrimeLocalNow'
        'Get-PrimeTimestamp'
        'Get-PrimeTimeStatus'
        'Get-PrimeUtcNow'
        'Initialize-PrimeTime'
        'New-PrimeManualTimeCorrectionPlan'
        'Set-PrimeManualTime'
        'Set-PrimeRuntimeTimeZone'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
