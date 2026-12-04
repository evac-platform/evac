function Format-PrimeStartupStep {
    param([int]$Completed, [int]$Total, [string]$Label, [int]$Width)
    $barWidth = [Math]::Min(32, $Width - 13)
    $done = [int][Math]::Floor($barWidth * $Completed / [double]$Total)
    $bar = '[{0}{1}] {2}/{3}' -f ('#' * $done), ('-' * ($barWidth - $done)), $Completed, $Total
    if ($Label.Length -gt $Width) { $Label = $Label.Substring(0, $Width) }
    return @($bar.PadRight($Width), $Label.PadRight($Width))
}

function Show-PrimeStartupStep {
    param([object]$Display, [int]$Completed, [string]$Label)
    try {
        $rows = [string[]]@(Format-PrimeStartupStep -Completed $Completed -Total 9 -Label $Label -Width $Display.Width)
        $raw = $Display.RawUI
        $cells = $raw.NewBufferCellArray($rows, [ConsoleColor]::Yellow, $raw.BackgroundColor)
        $raw.SetBufferContents([System.Management.Automation.Host.Coordinates]::new(0, $Display.Row), $cells)
        return $true
    }
    catch {
        # Cosmetic failures must never block startup. Keep a readable status
        # when a host cannot repaint the bar, and let recovery continue.
        Write-Host "Scout startup ($Completed/9): $Label"
        return $false
    }
}

function Get-PrimeStartupLogo {
    param([int]$Width, [int]$Height)

    if ($Width -lt 40 -or $Height -lt 24) { return }
    foreach ($name in @('StartupLogo.Large.txt', 'StartupLogo.txt')) {
        # A missing optional asset must not prevent the other size from rendering.
        try { $lines = [IO.File]::ReadAllLines((Join-Path $PSScriptRoot $name)) }
        catch { continue }
        if ($lines.Count -eq 0 -or $Height -lt ($lines.Count + 4)) { continue }
        $logoWidth = ($lines | Measure-Object -Property Length -Maximum).Maximum
        if ($logoWidth -gt 0 -and $Width -ge $logoWidth) {
            return [pscustomobject]@{ Lines = $lines; Width = $logoWidth }
        }
    }
}

function New-PrimeStartupDisplay {
    param([object]$RawUI)
    $display = $null
    try {
        if ([Console]::IsOutputRedirected -or $null -eq $RawUI) { return }
        $windowSize = $RawUI.WindowSize
        $width = [Math]::Min(78, [int]$windowSize.Width - 1)
        $selectedLogo = Get-PrimeStartupLogo -Width $width -Height $windowSize.Height
        if ($null -eq $selectedLogo) { return }
        $logo = $selectedLogo.Lines
        $logoWidth = $selectedLogo.Width

        $display = [pscustomobject]@{
            RawUI = $RawUI; Width = $width; Row = $logo.Count + 1
            Native = ('Prime.ConsoleNativeMethods' -as [type])
            PreviousYellow = [uint32]0; PaletteChanged = $false
        }
        if ($null -ne $display.Native) {
            [uint32]$previous = 0
            try {
                $native = $display.Native
                $display.PaletteChanged = $native::TrySetYellow(0x0000C7FF, [ref]$previous)
                $display.PreviousYellow = $previous
            }
            catch {}
        }

        Clear-Host
        $offset = ' ' * [int][Math]::Floor(($width - $logoWidth) / 2)
        Write-Host ([string]::Join([Environment]::NewLine, [string[]]@($logo | ForEach-Object { $offset + $_ }))) -ForegroundColor Yellow
        Write-Host 'EVAC Scout' -ForegroundColor Yellow
        if (-not (Show-PrimeStartupStep -Display $display -Completed 0 -Label 'Preparing recovery environment')) {
            Close-PrimeStartupDisplay -Display $display
            return
        }
        $RawUI.CursorPosition = [System.Management.Automation.Host.Coordinates]::new(0, $display.Row + 2)
        return $display
    }
    catch { Close-PrimeStartupDisplay -Display $display }
}

function Close-PrimeStartupDisplay {
    param([AllowNull()][object]$Display)
    if ($null -ne $Display -and $Display.PaletteChanged) {
        try {
            $native = $Display.Native
            [uint32]$ignored = 0
            [void]$native::TrySetYellow($Display.PreviousYellow, [ref]$ignored)
        }
        catch {}
        $Display.PaletteChanged = $false
    }
}
