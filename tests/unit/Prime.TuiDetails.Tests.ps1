#Requires -Version 5.1
Describe 'Readable full TUI failure details' {
    BeforeAll { Import-Module (Join-Path $PSScriptRoot '../../src/Tui/Prime.Tui.psd1') -Force }
    BeforeEach {
        InModuleScope Prime.Tui {
            $script:state=New-PrimeTuiState -PlatformContext ([pscustomobject]@{ContextVersion='1.0';SessionId=[Guid]::NewGuid()})
            $script:state.CurrentViewModel=[pscustomobject]@{
                PageId='restore';Title='Restore Windows Volume';Status='Failed'
                Lines=@('The image did not pass verification, so nothing was erased: '+('X'*150)+' FINAL-CAUSE')
            }
            $script:printed=New-Object 'System.Collections.Generic.List[string]'
            Mock Write-Host { $script:printed.Add([string]$Object) }
            Mock Clear-Host {}
            Mock Read-Host { '' }
            Mock Invoke-PrimeCommand { throw 'Viewing details must not execute a command.' }
        }
    }
    It 'wraps long text losslessly including paths and spaces' {
        InModuleScope Prime.Tui {
            $text='Error details:   C:\'+('verylongpath'*15)+'\image.wim   END'
            $rows=@(Split-PrimeTuiText -Text $text -Width 40)
            ($rows -join '') | Should -BeExactly $text
            @($rows | Where-Object Length -gt 40).Count | Should -Be 0
        }
    }
    It 'preserves blank lines and handles both newline styles and tabs' {
        InModuleScope Prime.Tui {
            $rows=@(Split-PrimeTuiText -Text "first`r`n`r`nsecond`n`tlast" -Width 40)
            $rows.Count | Should -Be 4
            $rows[1] | Should -Be ''
            $rows[3] | Should -Be '    last'
        }
    }
    It 'wraps inline output and advertises full details when the viewport overflows' {
        InModuleScope Prime.Tui {
            $screen=@(Format-PrimeTuiScreen -State $script:state -Width 40 -Height 16)
            $screen.Count | Should -Be 16
            @($screen | Where-Object Length -gt 40).Count | Should -Be 0
            $screen -join ' ' | Should -Match 'D: full details|D details'
            $script:state.CurrentViewModel.Lines[0] | Should -Match 'FINAL-CAUSE$'
        }
    }
    It 'shows every page including the final cause without re-running the failed operation' {
        InModuleScope Prime.Tui {
            $script:state.CurrentViewModel.Lines+=@(1..35 | ForEach-Object { 'ERROR-LINE-'+$_ })
            $original=$script:state.CurrentViewModel
            Show-PrimeTuiDetails -State $script:state -Width 40 -Height 16
            $output=$script:printed -join "`n"
            $output | Should -Match 'FINAL-CAUSE'
            $output | Should -Match 'ERROR-LINE-35'
            $output | Should -Match 'Full details - page 4/4'
            $script:state.CurrentViewModel | Should -Be $original
            $script:state.RenderInitialized | Should -BeFalse
            Should -Invoke Invoke-PrimeCommand -Times 0
        }
    }
    It 'supports previous page and closing without advancing workflows' {
        InModuleScope Prime.Tui {
            $script:state.CurrentViewModel.Lines=@(1..20 | ForEach-Object { "row $_" })
            $script:answers=@('','p','q')
            Mock Read-Host {
                $next=$script:answers[0]
                $script:answers=@($script:answers | Select-Object -Skip 1)
                return $next
            }
            Show-PrimeTuiDetails -State $script:state -Width 40 -Height 16
            @($script:printed | Where-Object { $_ -eq 'Full details - page 1/2' }).Count | Should -Be 2
            $script:state.IsRunning | Should -BeTrue
            Should -Invoke Invoke-PrimeCommand -Times 0
        }
    }
    It 'includes full footer messages and latest operation detail' {
        InModuleScope Prime.Tui {
            $script:state.LastMessage='FOOTER-CAUSE-'+('z'*140)+'-END'
            $script:state.LastOperationResult=[pscustomobject]@{Name='Restore';Status='Failed';Detail='NATIVE-CAUSE'}
            Show-PrimeTuiDetails -State $script:state -Width 40 -Height 16
            $output=(@($script:printed | Where-Object { $_ -notmatch '^Full details|^-{40}$' }) -join '').Replace("`n",'')
            $output | Should -Match 'NATIVE-CAUSE'
            $output | Should -Match 'FOOTER-CAUSE-z+-END'
        }
    }
    It 'maps D through console and raw host key representations' {
        InModuleScope Prime.Tui {
            ConvertFrom-PrimeTuiKey ([pscustomobject]@{Key='D'}) | Should -Be 'Details'
            ConvertFrom-PrimeTuiKey ([pscustomobject]@{VirtualKeyCode=68}) | Should -Be 'Details'
            ConvertFrom-PrimeTuiKey ([pscustomobject]@{Character='d'}) | Should -Be 'Details'
        }
    }
    It 'opens details through navigation without executing or refreshing any operation' {
        InModuleScope Prime.Tui {
            Mock Show-PrimeTuiDetails {}
            [void](Invoke-PrimeTuiAction -State $script:state -Action Details)
            Should -Invoke Show-PrimeTuiDetails -Times 1 -Exactly
            Should -Invoke Invoke-PrimeCommand -Times 0
        }
    }
}
