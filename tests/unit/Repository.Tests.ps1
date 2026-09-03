#Requires -Version 5.1

Describe 'Repository safety conventions' {
    It 'ignores generated WIM and ISO artifacts' {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $gitIgnore = Get-Content -LiteralPath (Join-Path $root '.gitignore') -Raw

        $gitIgnore | Should -Match '(?m)^\*\.wim$'
        $gitIgnore | Should -Match '(?m)^\*\.iso$'
    }

    It 'does not claim an unqualified image is working or bootable' {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $readme = Get-Content -LiteralPath (Join-Path $root 'README.md') -Raw

        $readme | Should -Match 'does not yet claim that output is working or bootable'
    }

    It 'uses src as the only runtime implementation tree' {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')

        Test-Path (Join-Path $root 'modules') | Should -BeFalse
        Test-Path (Join-Path $root 'src/Bootstrap/Recovery.Bootstrap.psd1') |
            Should -BeTrue
        Test-Path (Join-Path $root 'src/Imaging/Engine/Recovery.Imaging.psd1') |
            Should -BeTrue
    }

    It 'rejects proprietary and generated binary extensions in tracked files' {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $tracked = & git -C $root ls-files
        @($tracked | Where-Object {
                [System.IO.Path]::GetExtension($_) -in @(
                    '.wim', '.swm', '.esd', '.iso', '.vhd', '.vhdx', '.cab'
                )
            }).Count | Should -Be 0
    }

    It 'retains PlatformContext in the launcher handoff' {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $launcher = Get-Content `
            -LiteralPath (Join-Path $root 'launcher/Start-Recovery.ps1') `
            -Raw

        $launcher | Should -Match '\$script:PlatformContext\s*='
        $launcher | Should -Not -Match '\$null\s*=\s*\$platformContext'
    }

    It 'keeps build planning out of runtime ImageManagement' {
        $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
        $runtimeModule = Get-Content `
            -LiteralPath (Join-Path $root `
                'src/ImageManagement/Recovery.ImageManagement.psm1') `
            -Raw
        $buildManifest = Join-Path $root 'build/Recovery.BuildPlanning.psd1'

        $runtimeModule | Should -Not -Match 'function\s+New-RecoveryImageBuildPlan'
        $runtimeModule | Should -Not -Match 'function\s+Import-RecoveryWinPEBuildProfile'
        Test-Path -LiteralPath $buildManifest | Should -BeTrue
    }
}
