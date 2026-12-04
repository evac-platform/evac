#Requires -Version 5.1
Describe 'Scout console-buffer rendering' {
    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '../../src/Tui/Prime.Tui.psd1') -Force
    }

    It 'reflows its footer when the viewport changes while waiting for input' {
        InModuleScope Prime.Tui {
            Mock Complete-PrimeTuiDriveScan { $false }
            Mock Complete-PrimeTuiConnectivityRefresh { $false }
            Mock Get-PrimeTuiClockText { '12:30 PM' }
            Mock Write-PrimeTuiFrame {}
            $raw = [pscustomobject]@{
                WindowSize = [pscustomobject]@{ Width = 101; Height = 41 }
                WindowPosition = [System.Management.Automation.Host.Coordinates]::new(0,6)
                KeyAvailable = $true
            }
            $raw | Add-Member ScriptMethod ReadKey { param($Options) return 'key' }
            $raw | Add-Member ScriptMethod NewBufferCellArray {}
            $raw | Add-Member ScriptMethod SetBufferContents {}
            $state = New-PrimeTuiState -PlatformContext ([pscustomobject]@{})
            $state.NextConnectivityRefreshAtUtc = [datetime]::UtcNow.AddMinutes(1)
            $state.LastClockText = '12:30 PM'
            $state.RenderInitialized = $true

            Read-PrimeTuiKeyWithRefresh -State $state -RawUI $raw -Width 100 -Height 45 | Should -Be 'key'
            $raw.WindowPosition.Y | Should -Be 0
            Should -Invoke Write-PrimeTuiFrame -Times 1 -Exactly -ParameterFilter {
                $Width -eq 100 -and -not $State.RenderInitialized -and @($Lines).Count -eq 41 -and $Lines[-1] -match 'Q quit'
            }
        }
    }
    It 'repaints only changed menu rows without clearing or moving the cursor' {
        InModuleScope Prime.Tui {
            Mock Clear-Host {}
            Mock Write-Host {}
            $raw = [pscustomobject]@{
                BufferSize = [pscustomobject]@{ Width = 80; Height = 30 }
                CursorPosition = $null
                ForegroundColor = [ConsoleColor]::Gray
                BackgroundColor = [ConsoleColor]::Black
                Writes = New-Object 'System.Collections.Generic.List[object]'
            }
            $raw | Add-Member ScriptMethod NewBufferCellArray {
                param([string[]]$rows, [ConsoleColor]$fg, [ConsoleColor]$bg)
                $cells = [System.Management.Automation.Host.BufferCell[,]]::new($rows.Length, $rows[0].Length)
                for ($y = 0; $y -lt $rows.Length; $y++) {
                    for ($x = 0; $x -lt $rows[$y].Length; $x++) {
                        $cells[$y,$x] = [System.Management.Automation.Host.BufferCell]::new(
                            $rows[$y][$x], $fg, $bg, [System.Management.Automation.Host.BufferCellType]::Complete)
                    }
                }
                return ,$cells
            }
            $raw | Add-Member ScriptMethod SetBufferContents {
                param($position, $cells)
                $this.Writes.Add([pscustomobject]@{ Y = $position.Y; Cells = $cells })
            }
            $state = New-PrimeTuiState -PlatformContext ([pscustomobject]@{})
            $first = @(Format-PrimeTuiScreen -State $state -Width 70 -Height 20)
            Write-PrimeTuiFrame -State $state -RawUI $raw -Lines $first -Width 70
            $state.FrameUsesBuffer | Should -BeTrue
            $raw.Writes.Count | Should -Be 1

            $firstOption = [array]::FindIndex([string[]]$first, [Predicate[string]]{ param($line) $line -match '^>\s+1\.' })
            $firstOption | Should -BeGreaterThan 0
            $raw.Writes[0].Cells[$firstOption,0].BackgroundColor | Should -Be Yellow
            $raw.CursorPosition.Y | Should -Be 20

            [void](Invoke-PrimeTuiAction -State $state -Action Down)
            $second = @(Format-PrimeTuiScreen -State $state -Width 70 -Height 20)
            # Hold the live clock still so we measure menu movement alone.
            $second[2] = $first[2]
            Write-PrimeTuiFrame -State $state -RawUI $raw -Lines $second -Width 70
            Write-PrimeTuiFrame -State $state -RawUI $raw -Lines $second -Width 70

            $raw.Writes.Count | Should -Be 2
            $raw.Writes[1].Y | Should -Be $firstOption
            $raw.Writes[1].Cells.GetLength(0) | Should -Be 2
            $raw.Writes[1].Cells[0,0].BackgroundColor | Should -Be Black
            $raw.Writes[1].Cells[1,0].BackgroundColor | Should -Be Yellow
            $raw.CursorPosition.Y | Should -Be 20

            # The visible console can be the same height as the buffer.
            # Draw the footer in that final row without moving below it.
            $raw.BufferSize.Height = 20
            $raw | Add-Member NoteProperty WindowSize ([pscustomobject]@{ Width = 80; Height = 20 })
            $state.RenderInitialized = $false
            $raw.Writes.Clear()
            Write-PrimeTuiFrame -State $state -RawUI $raw -Lines $second -Width 70
            $raw.Writes[0].Cells.GetLength(0) | Should -Be 20
            $raw.Writes[0].Cells[19,0].Character | Should -Be 'D'
            $raw.CursorPosition.Y | Should -Be 19
            $raw.CursorPosition.X | Should -Be 70
            (Get-PrimeTuiFrameSize -RawUI $raw -TextOnly).Height | Should -Be 19

            # A small buffer may no longer contain all of the old frame.
            # Erase the visible tail only and park safely below the shorter frame.
            $raw.BufferSize.Height = 18
            $raw.Writes.Clear()
            Write-PrimeTuiFrame -State $state -RawUI $raw -Lines $second[0..11] -Width 70
            $raw.Writes.Count | Should -BeGreaterThan 0
            foreach ($write in $raw.Writes) {
                ($write.Y + $write.Cells.GetLength(0)) | Should -BeLessOrEqual 18
                $write.Cells[0,0].Character | Should -Be ' '
            }
            $raw.CursorPosition.Y | Should -Be 12
            Should -Invoke Clear-Host -Times 2 -Exactly
            Should -Invoke Write-Host -Times 0 -Exactly
        }
    }

    It 'shows several numbered choices and the rescan shortcut at minimum dimensions' {
        InModuleScope Prime.Tui {
            $state = New-PrimeTuiState -PlatformContext ([pscustomobject]@{})
            [void](Move-PrimeTuiSelection -State $state -Direction 1)
            [void](Invoke-PrimeTuiAction -State $state -Action Open)
            $screen = @(Format-PrimeTuiScreen -State $state -Width 40 -Height 16)
            $screen.Count | Should -Be 16
            @($screen | Where-Object { $_ -match '^[ >]\s+\d+\. ' }).Count | Should -Be 5
            $screen[-1] | Should -Match 'S rescan'
            ($screen -join ' ') | Should -Not -Match 'Status: Menu'
        }
    }

    It 'falls back to plain text when a host advertises but rejects console-buffer calls' {
        InModuleScope Prime.Tui {
            Mock Clear-Host {}
            Mock Write-Host {}
            $raw = [pscustomobject]@{
                BufferSize = [pscustomobject]@{ Width = 80; Height = 30 }
                CursorPosition = $null
                ForegroundColor = [ConsoleColor]::Gray
                BackgroundColor = [ConsoleColor]::Black
            }
            $raw | Add-Member ScriptMethod NewBufferCellArray { throw 'Unsupported host' }
            $raw | Add-Member ScriptMethod SetBufferContents { throw 'Unsupported host' }
            $raw | Add-Member NoteProperty WindowSize ([pscustomobject]@{ Width = 41; Height = 20 })
            $state = New-PrimeTuiState -PlatformContext ([pscustomobject]@{})
            $lines = @('Scout') + @(1..18 | ForEach-Object { '' }) + @('Options')
            Write-PrimeTuiFrame -State $state -RawUI $raw -Lines $lines -Width 40
            Write-PrimeTuiFrame -State $state -RawUI $raw -Lines $lines -Width 40
            $state.BufferRenderingUnavailable | Should -BeTrue
            $state.RenderInitialized | Should -BeTrue
            (Get-PrimeTuiFrameSize -RawUI $raw -State $state).Height | Should -Be 19
            Should -Invoke Write-Host -Times 1 -Exactly -ParameterFilter { $NoNewline }
        }
    }
}
