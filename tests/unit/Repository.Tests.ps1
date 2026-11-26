#Requires -Version 5.1

Describe 'Repository safety conventions' {
    It 'runs under a supported Pester version' {
        $pester = Get-Module -Name Pester

        $pester | Should -Not -BeNullOrEmpty
        $pester.Version | Should -BeGreaterOrEqual ([Version]'5.5.0')
    }

    It 'ignores generated WIM and ISO artifacts' {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $gitIgnore = Get-Content -LiteralPath (Join-Path $root '.gitignore') -Raw

        $gitIgnore | Should -Match '(?m)^\*\.wim$'
        $gitIgnore | Should -Match '(?m)^\*\.iso$'
    }

    It 'distinguishes exact WinPE boot evidence from operator-reported physical Windows boot' {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $readme = Get-Content -LiteralPath (Join-Path $root 'README.md') -Raw

        $readme | Should -Match 'Exact candidates have booted'
        $readme | Should -Match '(?s)operator.*reports.*uncompressed capture.*Windows installation booted successfully'
        $readme | Should -Match '(?s)physical restore-and-boot result is operator-reported;.*did not include an exact build identity'
        $readme | Should -Match '(?s)1\.0 source/configuration version does.*not relabel the previously tested r3 ISO'
    }

    It 'uses src as the only runtime implementation tree' {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')

        Test-Path (Join-Path $root 'modules') | Should -BeFalse
        Test-Path (Join-Path $root 'src/Bootstrap/Prime.Bootstrap.psd1') |
            Should -BeTrue
        Test-Path (Join-Path $root 'src/Imaging/Engine/Prime.Imaging.psd1') |
            Should -BeTrue
    }

    It 'rejects proprietary and generated binary extensions in tracked files' {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $tracked = & git -C $root ls-files
        @($tracked | Where-Object {
                [System.IO.Path]::GetExtension($_) -in @(
                    '.wim', '.swm', '.esd', '.iso', '.vhd', '.vhdx', '.cab', '.mrimg'
                )
            }).Count | Should -Be 0
    }

    It 'retains PlatformContext in the launcher handoff' {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $launcher = Get-Content `
            -LiteralPath (Join-Path $root 'launcher/Start-Recovery.ps1') `
            -Raw

        $launcher | Should -Match '\$global:PlatformContext\s*='
        $launcher | Should -Not -Match '\$null\s*=\s*\$platformContext'
    }

    It 'keeps the initialized startup PowerShell process interactive' {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $builder = Get-Content `
            -LiteralPath (Join-Path $root 'build/Scout.ImageBuild.psm1') `
            -Raw

        $builder | Should -Match '-NoExit'
        $builder | Should -Match 'WindowsPowerShell\\v1\.0\\powershell\.exe'
        $builder | Should -Match 'PATHEXT'
    }

    It 'keeps build planning out of runtime ImageManagement' {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $runtimeModule = Get-Content `
            -LiteralPath (Join-Path $root `
                'src/ImageManagement/Prime.ImageManagement.psm1') `
            -Raw
        $buildManifest = Join-Path $root 'build/Scout.BuildPlanning.psd1'

        $runtimeModule | Should -Not -Match 'function\s+New-ScoutImageBuildPlan'
        $runtimeModule | Should -Not -Match 'function\s+Import-ScoutWinPEBuildProfile'
        Test-Path -LiteralPath $buildManifest | Should -BeTrue
    }

    It 'enforces monorepo runtime and plugin dependency direction' {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        foreach ($tree in @('src', 'plugins')) {
            $scripts = @(Get-ChildItem `
                    -LiteralPath (Join-Path $root $tree) `
                    -File `
                    -Recurse `
                    -ErrorAction Stop | Where-Object {
                        $_.Extension -in @('.ps1', '.psm1', '.psd1')
                    })
            foreach ($script in $scripts) {
                $content = Get-Content -LiteralPath $script.FullName -Raw
                $content = $content.Replace('\', '/')
                $content | Should -Not -Match '(?i)(?:^|[/''"`])build/'
            }
        }
    }

    It 'tracks independent repository and Image Set schema contracts' {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $contracts = @{
            'repository.schema.json' = 'evac.repository'
            'image-set-manifest.schema.json' =
                'evac.image-set-manifest'
            'image-set-metadata.schema.json' =
                'evac.image-set-metadata'
            'image-set-checksums.schema.json' =
                'evac.image-set-checksums'
            'image-set-layout.schema.json' =
                'evac.image-set-layout'
            'image-catalog.schema.json' = 'evac.image-catalog'
            'build-provenance.schema.json' =
                'evac.build-provenance'
            'log-event.schema.json' = 'evac.log-event'
            'runtime-qualification.schema.json' =
                'evac.runtime-qualification'
            'preflight-report.schema.json' =
                'evac.preflight-report'
        }

        foreach ($name in $contracts.Keys) {
            $schemaPath = Join-Path (Join-Path $root 'schemas') $name
            $schema = Get-Content -LiteralPath $schemaPath -Raw |
                ConvertFrom-Json

            $schema.'$schema' | Should -Be `
                'https://json-schema.org/draft/2020-12/schema'
            $schema.properties.SchemaId.enum[0] | Should -Be $contracts[$name]
            $schema.properties.SchemaId.enum | Should -Contain ($contracts[$name] -replace '^evac\.', 'winpe-recovery.')
            $expectedVersion = switch ($name) {
                'build-provenance.schema.json' { '1.3' }
                'runtime-qualification.schema.json' { '1.1' }
                default { '1.0' }
            }
            $schema.properties.SchemaVersion.const | Should -Be $expectedVersion
        }
    }
}
