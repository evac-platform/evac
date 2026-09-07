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
}
