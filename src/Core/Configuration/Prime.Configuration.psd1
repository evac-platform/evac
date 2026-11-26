@{
    RootModule = 'Prime.Configuration.psm1'
    ModuleVersion = '0.1.0'
    GUID = '9f92aefa-e081-4ed1-8272-dc9a7fb496f2'
    Author = 'EVAC contributors'
    Copyright = 'Copyright contributors. Licensed under GPL-3.0-or-later.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Assert-PrimePlatformConfiguration'
        'Get-PrimeBuiltInConfiguration'
        'Import-PrimePlatformConfiguration'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
