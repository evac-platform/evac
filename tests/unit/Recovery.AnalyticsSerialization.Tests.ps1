Describe 'Recovery.AnalyticsSerialization' {
    BeforeAll {
        Import-Module "$PSScriptRoot/../../src/Qualification/Recovery.AnalyticsSerialization.psm1" -Force
    }
    It 'round trips repeated evidence with materially smaller serialized output' {
        $shared = [pscustomobject]@{ Detail=('evidence ' * 200); Values=@(1,2,3); Empty=@(); Null=$null }
        $original = [pscustomobject]@{ Time=$shared; Discovery=@{ Time=$shared }; Commands=@($shared,$shared) }
        $before = $original | ConvertTo-Json -Depth 80 -Compress
        $packed = Compress-RecoveryAnalyticsEvidence $original
        $json = $packed | ConvertTo-Json -Depth 80 -Compress
        $expanded = Expand-RecoveryAnalyticsEvidence ($json | ConvertFrom-Json)
        ($expanded | ConvertTo-Json -Depth 80 -Compress) | Should -Be $before
        $json.Length | Should -BeLessThan ($before.Length * 0.7)
        $packed.SchemaVersion | Should -Be '2.0'
    }
    It 'rejects cyclic references' {
        $inputEvidence = '{"SchemaVersion":"2.0","SharedObjects":{"a":{"$ref":"a"}},"Document":{"$ref":"a"}}' | ConvertFrom-Json
        { Expand-RecoveryAnalyticsEvidence $inputEvidence } | Should -Throw '*Invalid analytics reference*'
    }

    It 'preserves readable UTC and explicit offset timestamps without modifying input' {
        $utc = [DateTime]::SpecifyKind([DateTime]'2026-09-08T00:03:21', [DateTimeKind]::Utc)
        $offset = [DateTimeOffset]'2026-09-07T20:03:21-04:00'
        $original = [pscustomobject]@{ Utc=$utc; Offset=$offset; Nested=@(@{ Time=$offset }); Empty=@(); Missing=$null }
        $normalized = ConvertTo-RecoveryEvidenceValue $original
        $normalized.Utc | Should -Be '2026-09-08T00:03:21.0000000Z'
        $normalized.Offset | Should -Be '2026-09-07T20:03:21.0000000-04:00'
        $normalized.Nested[0].Time | Should -Be $normalized.Offset
        $normalized.Empty.Count | Should -Be 0
        $normalized.Missing | Should -BeNullOrEmpty
        $json = Compress-RecoveryAnalyticsEvidence $original | ConvertTo-Json -Depth 80
        $json | Should -Not -Match '/Date\('
        $json | Should -Match '2026-09-07T20:03:21.0000000-04:00'
        $original.Utc | Should -BeOfType DateTime
        $original.Offset | Should -BeOfType DateTimeOffset
    }
}
