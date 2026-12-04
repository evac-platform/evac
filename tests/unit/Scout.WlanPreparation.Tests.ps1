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

Describe 'Builder Wi-Fi elevation boundary' {
    BeforeAll {
        $root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
        $builder = Get-Content -LiteralPath (Join-Path $root 'build/Start-EvacBuilder.ps1') -Raw
    }
    It 'passes Wi-Fi opt-in to the unprivileged build instead of elevating a script' {
        $builder | Should -Match '-IncludeWifi:\$chkWireless\.Checked'
        $builder | Should -Not -Match 'Prepare-ScoutWlan\.ps1|-InstalledPrepId'
        $builder | Should -Not -Match '-Verb RunAs[^\r\n]*\$\{?scriptSetRoot'
    }
    It 'prepares Wi-Fi only through the fixed protected MSI executable with no arguments' {
        $entry = Get-Content -LiteralPath (Join-Path $root 'build/Invoke-ScoutBuild.ps1') -Raw
        $entry | Should -Match 'Invoke-ScoutWifiSourcePreparation -Enabled -Review'
        $entry | Should -Match '\$SourceWim = Invoke-ScoutWifiSourcePreparation -Enabled'
        $source = Get-Content -LiteralPath (Join-Path $root 'build/Scout.WifiSource.psm1') -Raw
        $source | Should -Match 'EVAC-WinreSource\.exe'
        $source | Should -Match 'Invoke-ScoutElevationBrokerOperation -Operation Prepare-WinreWifiSource -TimeoutSeconds 300'
        $source | Should -Not -Match 'Start-Process|-Verb RunAs|-ArgumentList'
        $server = Get-Content -LiteralPath (Join-Path $root 'broker/Invoke-EvacScoutElevationBroker.ps1') -Raw
        $server | Should -Match 'Prepare-WinreWifiSource takes no operation arguments'
        $server | Should -Match '(?s)Assert-ScoutPackagedWifiHelper -Path \$helper.*?Get-FileHash -LiteralPath \$helper.*?Start-Process -FilePath \$helper'
    }
    It 'reviews Wi-Fi without starting the helper and rejects a stale servicing broker before preparation' {
        $entryPath = Join-Path $root 'build/Invoke-ScoutBuild.ps1'
        $client = Join-Path $TestDrive 'old-broker.ps1'
        Set-Content -LiteralPath $client -Value "param([string]`$Operation); throw 'The broker must not execute during this check.'"
        $previous = $env:EVAC_ELEVATION_BROKER_CLIENT
        try {
            $env:EVAC_ELEVATION_BROKER_CLIENT = $client
            { & $entryPath -IncludeWifi -SourceWim 'fixture.wim' -ImageIndex 1 } | Should -Not -Throw
            { & $entryPath -IncludeWifi -ConfirmBuild -SourceWim 'fixture.wim' -ImageIndex 1 } |
                Should -Throw '*requires the updated Scout servicing broker*'
        }
        finally { $env:EVAC_ELEVATION_BROKER_CLIENT = $previous }
    }
    It 'rejects installed-helper mode from a source checkout' -Skip:($env:OS -ne 'Windows_NT') {
        $script = Join-Path $root 'tools/Prepare-ScoutWlan.ps1'
        { & $script -InstalledPrepId ([Guid]::NewGuid()) } | Should -Throw '*requires the default Builder installation*'
    }
}
