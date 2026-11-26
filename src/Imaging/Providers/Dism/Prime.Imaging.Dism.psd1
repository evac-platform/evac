@{
    RootModule = 'Prime.Imaging.Dism.psm1'
    ModuleVersion = '0.2.0'
    GUID = 'bb03d438-9dfa-43ef-a256-2ba6e36913be'
    Author = 'EVAC contributors'
    Copyright = 'Copyright contributors. Licensed under GPL-3.0-or-later.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Invoke-PrimeDismWimCapture'
        'Invoke-PrimeDismWimApply'
        'Invoke-PrimeDismWimInspection'
        'New-PrimeDismImagingProvider'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
