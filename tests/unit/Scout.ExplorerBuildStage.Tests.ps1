#Requires -Version 5.1

Describe 'Mandatory Scout Explorer++ staging' {
    BeforeAll {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $imageBuildPath = Join-Path $root 'build/Scout.ImageBuild.psm1'
        Import-Module $imageBuildPath -Force
        $entry = Join-Path $root 'build/Invoke-ScoutBuild.ps1'
        $tokens = $null; $parseErrors = $null
        $entryAst = [Management.Automation.Language.Parser]::ParseFile($entry,[ref]$tokens,[ref]$parseErrors)
        if ($parseErrors.Count) { throw ($parseErrors | Out-String) }
        foreach ($name in @('New-ScoutExplorerInputDirectory','Remove-ScoutExplorerInputDirectory')) {
            $definition = $entryAst.Find({param($ast)
                $ast -is [Management.Automation.Language.FunctionDefinitionAst] -and $ast.Name -eq $name
            },$true)
            . ([scriptblock]::Create($definition.Extent.Text))
        }
    }

    AfterAll { Remove-Module Scout.ImageBuild -ErrorAction SilentlyContinue }

    It 'uses unique per-build inputs outside system temp and cleans only its own files' {
        $first = $null; $second = $null
        try {
            $first = New-ScoutExplorerInputDirectory
            $second = New-ScoutExplorerInputDirectory
            $first | Should -Not -Be $second
            $first.StartsWith([IO.Path]::GetFullPath([IO.Path]::GetTempPath()),[StringComparison]::OrdinalIgnoreCase) | Should -BeFalse
            $package = Join-Path $first 'package'
            [void][IO.Directory]::CreateDirectory($package)
            [IO.File]::WriteAllText((Join-Path $package 'Explorer++.exe'),'fixture')
            Remove-ScoutExplorerInputDirectory -Path $first
            Test-Path -LiteralPath $first | Should -BeFalse
            Test-Path -LiteralPath $second | Should -BeTrue
        }
        finally {
            if ($first) { Remove-ScoutExplorerInputDirectory -Path $first }
            if ($second) { Remove-ScoutExplorerInputDirectory -Path $second }
        }
    }

    It 'retains the full verified package after original staging disappears and rejects a changed snapshot' {
        InModuleScope Scout.ImageBuild -Parameters @{FixtureRoot=$TestDrive} {
            param($FixtureRoot)
            $source = Join-Path $FixtureRoot 'package'
            $snapshot = Join-Path $FixtureRoot 'staging/explorerplusplus'
            $mount = Join-Path $FixtureRoot 'mount/tools/explorerplusplus'
            [void][IO.Directory]::CreateDirectory($source)
            $names = @('Explorer++.exe','License.txt','Readme.txt','explorerplusplus-package.json')
            $plan = [pscustomobject]@{ PayloadFiles = @(foreach ($name in $names) {
                $file = Join-Path $source $name
                [IO.File]::WriteAllText($file, "fixture: $name")
                [pscustomobject]@{
                    RelativePath = "tools/explorerplusplus/$name"
                    Sha256 = (Get-FileHash -LiteralPath $file).Hash
                }
            }) }
            Copy-ScoutPlannedExplorerPackage -Plan $plan -Source $source -Destination $snapshot
            foreach ($name in $names) { [IO.File]::Delete((Join-Path $source $name)) }
            Copy-ScoutPlannedExplorerPackage -Plan $plan -Source $snapshot -Destination $mount
            foreach ($name in $names) {
                [IO.File]::ReadAllText((Join-Path $mount $name)) | Should -Be "fixture: $name"
            }
            [IO.File]::WriteAllText((Join-Path $snapshot 'Explorer++.exe'),'changed')
            { Copy-ScoutPlannedExplorerPackage -Plan $plan -Source $snapshot -Destination (Join-Path $FixtureRoot 'invalid') } |
                Should -Throw '*planned SHA-256*'
            $plan.PayloadFiles = @($plan.PayloadFiles | Where-Object RelativePath -CNE 'tools/explorerplusplus/License.txt')
            { Copy-ScoutPlannedExplorerPackage -Plan $plan -Source $snapshot -Destination (Join-Path $FixtureRoot 'missing') } |
                Should -Throw '*all four verified package files*'
        }
    }
}
