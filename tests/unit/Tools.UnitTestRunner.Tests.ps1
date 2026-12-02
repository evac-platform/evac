#Requires -Version 5.1
Describe 'Unit test runner process failures' -Skip:(-not (Get-Command pwsh -ErrorAction SilentlyContinue)) {
    BeforeAll {
        $root = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
        $fixture = Join-Path $TestDrive 'runner'
        $tools = Join-Path $fixture 'tools'
        $tests = Join-Path $fixture 'tests/unit'
        $modules = Join-Path $fixture 'modules'
        $pester = Join-Path $modules 'Pester/99.0.0'
        foreach ($folder in @($tools, $tests, $pester)) {
            [void][IO.Directory]::CreateDirectory($folder)
        }
        Copy-Item (Join-Path $root 'tools/Invoke-UnitTests.ps1') $tools
        # Windows PowerShell can reset PSModulePath when it launches pwsh.
        # Set the search path inside the child so it resolves this fixture.
        Set-Content (Join-Path $fixture 'tests/CiShims.ps1') '$env:PSModulePath = (Join-Path $PSScriptRoot "../modules") + [IO.Path]::PathSeparator + $env:PSModulePath'
        Set-Content (Join-Path $tests 'Fixture.Tests.ps1') '# Discovered by the real runner.'
        Set-Content (Join-Path $pester 'Pester.psd1') "@{RootModule='Pester.psm1';ModuleVersion='99.0.0';GUID='cb355022-b55e-4304-984e-c4068834de40';FunctionsToExport=@('New-PesterConfiguration','Invoke-Pester')}"
        $runner = Join-Path $tools 'Invoke-UnitTests.ps1'
        $moduleFile = Join-Path $pester 'Pester.psm1'
        $modulePrefix = @'
function New-PesterConfiguration {
    @{ Run = @{ Path = @(); PassThru = $false; Exit = $false }; Output = @{ Verbosity = '' } }
}
function Invoke-Pester {
    param($Configuration)
'@
        $passingResult = "[pscustomobject]@{TotalCount=1;PassedCount=1;FailedCount=0;FailedContainersCount=0;Result='Passed';Failed=@()}"
    }

    It 'accepts a successful child process' {
        Set-Content $moduleFile ($modulePrefix + "`n" + $passingResult + "`n}")
        $prior = $env:PSModulePath
        try {
            $env:PSModulePath = $modules + [IO.Path]::PathSeparator + $prior
            $output = & pwsh -NoProfile -NonInteractive -File $runner -Shards 1 2>&1
            $LASTEXITCODE | Should -Be 0
            ($output | Out-String) | Should -Match '1 tests, 1 passed, 0 failed'
        } finally { $env:PSModulePath = $prior }
    }

    It 'rejects a nonzero child exit even after a passing summary' {
        $body = @'
'{"Total":1,"Passed":1,"Failed":0,"Containers":0,"Result":"Passed","FailedTests":[]}'
exit 7
'@
        Set-Content $moduleFile ($modulePrefix + "`n" + $body + "`n}")
        $prior = $env:PSModulePath
        try {
            $env:PSModulePath = $modules + [IO.Path]::PathSeparator + $prior
            $output = & pwsh -NoProfile -NonInteractive -File $runner -Shards 1 2>&1
            $LASTEXITCODE | Should -Be 1
            ($output | Out-String) | Should -Match 'Shard process exited with code 7'
        } finally { $env:PSModulePath = $prior }
    }

    It 'rejects a child that terminates without a summary' {
        Set-Content $moduleFile ($modulePrefix + "`nexit 9`n}")
        $prior = $env:PSModulePath
        try {
            $env:PSModulePath = $modules + [IO.Path]::PathSeparator + $prior
            $output = & pwsh -NoProfile -NonInteractive -File $runner -Shards 1 2>&1
            $LASTEXITCODE | Should -Be 1
            ($output | Out-String) | Should -Match 'Shard process exited with code 9'
        } finally { $env:PSModulePath = $prior }
    }
}
