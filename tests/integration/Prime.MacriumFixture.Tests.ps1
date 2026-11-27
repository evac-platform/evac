#Requires -Version 5.1
# Local-only regression check for the Macrium Reflect 8 .mrimg mode.
#
# It reads one real, user-supplied .mrimg to confirm the mode still parses and
# verifies genuine files, not just the synthetic images built by the unit tests.
# The file is never copied, modified or committed. CI does not run this file
# (CI runs tests/unit only) and every test is skipped unless a fixture is named:
#
#   $env:EVAC_MRIMG_FIXTURE = 'D:\backups\sample-00-00.mrimg'
#   Invoke-Pester -Path tests/integration/Prime.MacriumFixture.Tests.ps1
#
# Use a small image of non-sensitive data. Reading and verifying are read-only;
# nothing here restores to or writes any disk.
BeforeDiscovery {
    # Pester runs file-level code only during discovery, so -Skip needs this.
    $script:haveFixture = -not [string]::IsNullOrWhiteSpace($env:EVAC_MRIMG_FIXTURE) -and
        (Test-Path -LiteralPath $env:EVAC_MRIMG_FIXTURE -PathType Leaf)
}

Describe 'Prime.MacriumRestore against a real .mrimg fixture' {
    BeforeAll {
        $script:fixturePath = $env:EVAC_MRIMG_FIXTURE
        if (-not [string]::IsNullOrWhiteSpace($script:fixturePath) -and
            (Test-Path -LiteralPath $script:fixturePath -PathType Leaf)) {
            $root = Resolve-Path (Join-Path $PSScriptRoot '../..')
            Import-Module (Join-Path $root 'src/Restore/Prime.MacriumRestore.psd1') -Force
            & (Get-Module Prime.MacriumRestore) { Initialize-PrimeMacriumEngine }
            $script:before = Get-Item -LiteralPath $script:fixturePath
            $script:beforeHash = (Get-FileHash -LiteralPath $script:fixturePath -Algorithm SHA256).Hash
        }
    }

    It 'reads the image summary and its index checksum' -Skip:(-not $script:haveFixture) {
        $summary = Get-PrimeMacriumImage -ImagePath $script:fixturePath

        $summary.SchemaId | Should -Be 'evac.macrium-image'
        $summary.IndexChecksumVerified | Should -BeTrue
        $summary.PartitionStyle | Should -BeIn @('GPT', 'MBR')
        $summary.Partitions.Count | Should -BeGreaterThan 0
        $summary.FileBytes | Should -Be ([UInt64]$script:before.Length)
    }

    It 'verifies every stored block when the image is supported' -Skip:(-not $script:haveFixture) {
        $summary = Get-PrimeMacriumImage -ImagePath $script:fixturePath
        if (-not $summary.IsSupported) {
            Set-ItResult -Skipped -Because ('fixture is outside the supported scope: ' + ($summary.UnsupportedReasons -join ' '))
            return
        }

        $verified = Test-PrimeMacriumImage -ImagePath $script:fixturePath -Quiet

        $verified.FullVerification | Should -Be 'Passed'
        $verified.VerifiedBlocks | Should -Be $summary.StoredBlocks
    }

    It 'leaves the fixture file byte-for-byte unchanged' -Skip:(-not $script:haveFixture) {
        $null = Get-PrimeMacriumImage -ImagePath $script:fixturePath

        (Get-FileHash -LiteralPath $script:fixturePath -Algorithm SHA256).Hash |
            Should -Be $script:beforeHash
        (Get-Item -LiteralPath $script:fixturePath).LastWriteTimeUtc |
            Should -Be $script:before.LastWriteTimeUtc
    }
}
