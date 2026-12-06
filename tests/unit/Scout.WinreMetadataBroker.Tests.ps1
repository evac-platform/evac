#Requires -Version 5.1
Describe 'Scout protected WinRE broker metadata boundary' -Skip:($env:OS -ne 'Windows_NT') {
    BeforeAll {
        $scriptPath = Join-Path $PSScriptRoot '../../broker/Invoke-EvacScoutElevationBroker.ps1'
        $tokens = $null; $errors = $null
        $ast = [Management.Automation.Language.Parser]::ParseFile((Resolve-Path $scriptPath), [ref]$tokens, [ref]$errors)
        if ($errors) { throw ($errors -join '; ') }
        # Load only assignments and resolvers for the policy, never the broker
        # loop or a native DISM operation.
        $names = 'ReadableImageRoots','ExactReadableImageFiles','ProtectedWinreMetadataPath','WritableImageRoots','ExactWritableImageFiles'
        foreach ($assignment in $ast.EndBlock.Statements) {
            if ($assignment -is [Management.Automation.Language.AssignmentStatementAst] -and $assignment.Left.VariablePath.UserPath -in $names) {
                . ([scriptblock]::Create($assignment.Extent.Text))
            }
        }
        foreach ($name in 'ConvertTo-NormalizedLocalPath','Test-IsPathWithinRoot','Resolve-AllowlistedPath','Resolve-AllowlistedImagePath') {
            $f = $ast.Find({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $false)
            if (-not $f) { throw "Missing broker function: $name" }
            . ([scriptblock]::Create($f.Extent.Text))
        }
        function Assert-NoExistingReparsePoint { param($Path) }
        function Assert-ScoutPackagedWifiHelper { param($Path) }
    }

    It 'permits only read-only information on the exact protected output and invokes protection checks' {
        Mock Test-Path { $true }
        Mock Assert-NoExistingReparsePoint {}
        Mock Assert-ScoutPackagedWifiHelper {}
        Resolve-AllowlistedImagePath -ReadOnly -Path $ProtectedWinreMetadataPath | Should -Be $ProtectedWinreMetadataPath
        Should -Invoke Assert-ScoutPackagedWifiHelper -Exactly -Times 1 -ParameterFilter { $Path -eq $ProtectedWinreMetadataPath }
        Should -Invoke Assert-NoExistingReparsePoint -ParameterFilter { $Path -eq $ProtectedWinreMetadataPath }
        { Resolve-AllowlistedImagePath -Path $ProtectedWinreMetadataPath } | Should -Throw '*outside the broker allowlist*'
    }
    It 'does not accept sibling files, original provisioned WIM or adjacent roots' {
        Mock Test-Path { $true }
        $stage = Split-Path -Parent $ProtectedWinreMetadataPath
        foreach ($candidate in (Join-Path $stage 'other.wim'), (Join-Path (Split-Path -Parent $stage) 'WinreInput\source.wim')) {
            { Resolve-AllowlistedImagePath -ReadOnly -Path $candidate } | Should -Throw '*outside the broker allowlist*'
        }
    }
    It 'fails closed when the protected path has unsafe permissions' {
        Mock Test-Path { $true }
        Mock Assert-ScoutPackagedWifiHelper { throw 'Path not protected' }
        { Resolve-AllowlistedImagePath -ReadOnly -Path $ProtectedWinreMetadataPath } | Should -Throw '*not protected*'
    }
}
