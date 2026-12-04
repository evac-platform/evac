#Requires -Version 5.1
Describe 'MSI data-root permission boundary' {
    BeforeAll {
        $root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
        [xml]$wix = Get-Content (Join-Path $root 'installer/EvacBuilder.wxs') -Raw
        $namespaces = New-Object Xml.XmlNamespaceManager($wix.NameTable)
        $namespaces.AddNamespace('w', 'http://schemas.microsoft.com/wix/2006/wi')
    }
    It 'uses embedded deferred SYSTEM code instead of permission entries on writable data paths' {
        $permissions = $wix.SelectNodes('//w:DirectoryRef[@Id="EvacDataFolder" or @Id="EvacWorkFolder" or @Id="EvacWlanFolder" or @Id="EvacOutputsFolder"]//w:Permission', $namespaces)
        $permissions.Count | Should -Be 0
        $action = $wix.SelectSingleNode('//w:CustomAction[@Id="InitializeEvacData"]', $namespaces)
        $action.BinaryKey | Should -Be 'EvacDataInitializerBinary'
        $action.Execute | Should -Be 'deferred'
        $action.Impersonate | Should -Be 'no'
        $action.Return | Should -Be 'check'
    }
}

Describe 'Embedded MSI initializer bootstrap' -Skip:($env:OS -ne 'Windows_NT') {
    BeforeAll {
        $root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
        $csc = Join-Path $env:SystemRoot 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
        $automation = Join-Path $env:SystemRoot 'Microsoft.NET/assembly/GAC_MSIL/System.Management.Automation/v4.0_3.0.0.0__31bf3856ad364e35/System.Management.Automation.dll'
        function New-InitializerFixture([string]$Source) {
            $directory = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            [void][IO.Directory]::CreateDirectory($directory)
            $resource = Join-Path $directory 'source.psm1'
            Set-Content $resource $Source
            $exe = Join-Path $directory 'initializer.exe'
            & $csc /nologo /target:exe /platform:x64 ("/out:$exe") ("/reference:$automation") ("/resource:$resource,Evac.ScriptStore.Source") (Join-Path $root 'installer/DataRootInitializer.cs')
            if ($LASTEXITCODE -ne 0) { throw 'Fixture compilation failed.' }
            $exe
        }
    }
    It 'loads its embedded module rather than installed or user-writable script paths' {
        # The real bootstrap is compiled with a harmless embedded function.
        # No ProgramData inspection or mutation takes place in this test.
        $exe = New-InitializerFixture @'
function Initialize-ScoutScriptStore {
    if (-not (Get-Acl -LiteralPath $env:TEMP).AreAccessRulesProtected) { throw 'Compiler TEMP was not protected.' }
    Add-Type -TypeDefinition 'public static class EvacBootstrapFixture { public static string Status() { return "embedded fixture"; } }'
    [Console]::WriteLine([EvacBootstrapFixture]::Status())
}
Export-ModuleMember -Function Initialize-ScoutScriptStore
'@
        $output = & $exe
        $LASTEXITCODE | Should -Be 0
        $output | Should -Be 'embedded fixture'
    }
    It 'fails installation when the embedded initializer fails' {
        $exe = New-InitializerFixture "function Initialize-ScoutScriptStore { throw 'fixture refusal' }; Export-ModuleMember -Function Initialize-ScoutScriptStore"
        # Windows PowerShell 5.1 maps expected native stderr into an error record.
        # Keep reading it even if the surrounding runner uses Stop.
        $output = & { $ErrorActionPreference = 'Continue'; & $exe 2>&1 }
        $LASTEXITCODE | Should -Be 1
        ($output -join ' ') | Should -Match 'fixture refusal'
    }
}
