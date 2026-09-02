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
}
