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
    It 'renders measured progress at console width without scrolling or inflating completion' {
        InModuleScope Recovery.Progress {
            $line=Format-RecoveryActivityProgress -Activity 'Verifying image' -Elapsed ([TimeSpan]::FromSeconds(72)) -ProgressState @{CompletedBytes=429;TotalBytes=1000} -Width 60
            $line.Length | Should -Be 60
            $line | Should -Match '\[======          \]\s+42% Verifying image\s+00:01:12'
            $line | Should -Not -Match '[\r\n]'
        }
    }
    It 'shows an animated activity bar without a percentage when no measurement exists' {
        InModuleScope Recovery.Progress {
            $first=Format-RecoveryActivityProgress -Activity 'Applying Windows image' -Elapsed ([TimeSpan]::Zero) -Tick 0 -Width 78
            $next=Format-RecoveryActivityProgress -Activity 'Applying Windows image' -Elapsed ([TimeSpan]::FromSeconds(1)) -Tick 1 -Width 78
            $first | Should -Match 'working Applying Windows image'
            $first | Should -Not -Match '%'
            $first.Substring(0,18) | Should -Not -Be $next.Substring(0,18)
        }
    }
    It 'fits a narrow console and clamps measured progress to valid bounds' {
        InModuleScope Recovery.Progress {
            foreach ($completed in @(-1,5000)) {
                $line=Format-RecoveryActivityProgress -Activity ('Long stage '*20) -Elapsed ([TimeSpan]::Zero) -ProgressState @{CompletedBytes=$completed;TotalBytes=1000} -Width 40
                $line.Length | Should -Be 40
                $line | Should -Not -Match '[\r\n]'
            }
        }
    }
    It 'uses stage summaries without periodic console writes for redirected output' {
        InModuleScope Recovery.Progress {
            Mock Test-RecoveryActivityConsole { $false }
            Start-RecoveryActivityHeartbeat -Activity 'Applying Windows image' | Should -BeNullOrEmpty
        }
    }
    It 'keeps the formatter self-contained for the isolated display runspace' {
        InModuleScope Recovery.Progress {
            $worker=[PowerShell]::Create()
            try {
                [void]$worker.AddScript(${function:Format-RecoveryActivityProgress}.ToString()).AddParameter('Activity','Applying Windows image').AddParameter('Elapsed',[TimeSpan]::Zero).AddParameter('Width',60)
                $rows=@($worker.Invoke())
                $worker.HadErrors | Should -BeFalse
                $rows.Count | Should -Be 1
                $rows[0].Length | Should -Be 60
            }
            finally { $worker.Dispose() }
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
