@{
    RootModule = 'Recovery.Browser.psm1'
    ModuleVersion = '0.1.0'
    GUID = '07d97db3-668c-42ca-b89a-7876a293de16'
    Author = 'WinPE Recovery Platform contributors'
    Copyright = 'Copyright contributors. Licensed under GPL-3.0-or-later.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @('Get-RecoveryChromiumPackage','Start-RecoveryChromium','Find-RecoveryBrowserProfile','New-RecoveryBrowserProfile')
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
