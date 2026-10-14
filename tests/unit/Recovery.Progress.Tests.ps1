#Requires -Version 5.1
Describe 'Recovery operation progress' {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '../../src/Core/Progress/Recovery.Progress.psd1') -Force
    }
    It 'keeps operation results unchanged and disposes the heartbeat on success' {
        InModuleScope Recovery.Progress {
            Mock Write-Host {}
            Mock Start-RecoveryActivityHeartbeat { [pscustomobject]@{Id='test'} }
            Mock Stop-RecoveryActivityHeartbeat {}
            $result=@(Invoke-RecoveryActivity -Activity 'Inspection' -ScriptBlock { param($Value); $Value } -ArgumentList @('exact result'))
            $result.Count | Should -Be 1
            $result[0] | Should -Be 'exact result'
            Should -Invoke Stop-RecoveryActivityHeartbeat -Times 1 -ParameterFilter {$Heartbeat.Id -eq 'test'}
            Should -Invoke Write-Host -Times 1 -ParameterFilter {$Object -like '[[]DONE[]]*'}
        }
    }
    It 'preserves the original error and disposes the heartbeat on failure' {
        InModuleScope Recovery.Progress {
            Mock Write-Host {}
            Mock Start-RecoveryActivityHeartbeat { [pscustomobject]@{Id='test'} }
            Mock Stop-RecoveryActivityHeartbeat {}
            { Invoke-RecoveryActivity -Activity 'Inspection' -ScriptBlock { throw 'native failure' } } | Should -Throw 'native failure'
            Should -Invoke Stop-RecoveryActivityHeartbeat -Times 1
            Should -Invoke Write-Host -Times 1 -ParameterFilter {$Object -like '[[]FAILED[]]*'}
        }
    }
    It 'continues the operation when heartbeat startup is unavailable' {
        InModuleScope Recovery.Progress {
            Mock Write-Host {}
            Mock Start-RecoveryActivityHeartbeat { $null }
            Invoke-RecoveryActivity -Activity 'Inspection' -ScriptBlock { 42 } | Should -Be 42
        }
    }
    It 'matches independent SHA-256 across empty, small and multiblock files' -ForEach @(
        @{Size=0},@{Size=3},@{Size=1048577},@{Size=8388611}
    ) {
        $path=Join-Path $TestDrive ("hash-$Size.bin")
        $bytes=New-Object byte[] $Size
        if ($Size -gt 0) { $bytes[0]=97;$bytes[$Size-1]=122 }
        [IO.File]::WriteAllBytes($path,$bytes)
        $expected=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
        $actual=Get-RecoveryFileSha256 -LiteralPath $path
        $actual | Should -Be $expected
        # File handles must be released on completion.
        $handle=[IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
        $handle.Dispose()
    }
}
