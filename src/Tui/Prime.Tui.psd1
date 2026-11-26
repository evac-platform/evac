@{
    RootModule = 'Prime.Tui.psm1'
    ModuleVersion = '0.1.0'
    GUID = 'd4fa7798-298d-4387-b627-2ba1b9ec1818'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Format-PrimeTuiScreen'
        'Get-PrimeTuiViewModel'
        'Invoke-PrimeTuiAction'
        'Invoke-PrimeTuiRollout'
        'Invoke-PrimeTuiScan'
        'Move-PrimeTuiSelection'
        'New-PrimeTuiState'
        'Set-PrimeTuiPage'
        'Start-PrimeTui'
        'Test-PrimeTuiFoundation'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
