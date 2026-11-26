@{
    RootModule = 'Prime.DiskWipe.psm1'
    ModuleVersion = '0.1.0'
    GUID = 'f3955bb5-a68f-4afc-af99-d7f5f4250cd6'
    PowerShellVersion = '5.1'
    Description = 'Reviewed WinPE whole-disk partition clearing for restore preparation.'
    FunctionsToExport = @('Get-PrimeDiskWipeTargets', 'New-PrimeDiskWipePlan', 'Invoke-PrimeDiskWipe')
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
}
