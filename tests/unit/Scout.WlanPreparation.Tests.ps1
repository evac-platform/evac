#Requires -Version 5.1
Describe 'Scout WLAN service export' -Skip:($env:OS -ne 'Windows_NT') {
    BeforeAll {
        $source = Join-Path $PSScriptRoot '../../tools/Prepare-ScoutWlan.ps1'
        $tokens = $null
        $errors = $null
        $ast = [Management.Automation.Language.Parser]::ParseFile($source,[ref]$tokens,[ref]$errors)
        if ($errors) { throw ($errors -join '; ') }
        $declaration = $ast.Find({
            param($node)
            $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Export-ServiceKey'
        },$true)
        . ([scriptblock]::Create($declaration.Extent.Text))
    }

    It 'keeps portable service settings and excludes host state' {
        $keyName = 'Software\EVAC-WlanTest-' + [Guid]::NewGuid().ToString('N')
        $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($keyName)
        try {
            $key.SetValue('ImagePath','example.sys')
            foreach ($name in 'Parameters','State','SharedState','Parameters\State') {
                $child = $key.CreateSubKey($name)
                try { $child.SetValue('Example','fixture') } finally { $child.Dispose() }
            }
            $export = @(Export-ServiceKey -Key $key -SubKey '' -ServiceName 'Fixture')
            $export.Count | Should -Be 2
            $export.SubKey | Should -Contain 'Parameters'
            ($export | Where-Object SubKey -eq '').Values.Name | Should -Contain 'ImagePath'
        } finally {
            $key.Dispose()
            [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($keyName,$false)
        }
    }
}
