#Requires -Version 7.2
[CmdletBinding()]
param()

$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path

# Ask git for tracked plus untracked-but-not-ignored files so large ignored
# trees (work/, dist/, mount/ ...) are never walked. Fall back to a filtered
# directory walk when git is unavailable (for example an exported archive).
$files = $null
if (Get-Command git -ErrorAction SilentlyContinue) {
    $listed = & git -C $root ls-files -z --cached --others --exclude-standard 2>$null
    if ($LASTEXITCODE -eq 0 -and $listed) {
        $files = ($listed -join '') -split "`0" |
            Where-Object { $_ -match '\.(ps1|psm1|psd1)$' } |
            ForEach-Object { Join-Path $root $_ } |
            Where-Object { Test-Path -LiteralPath $_ -PathType Leaf }
    }
}
if ($null -eq $files) {
    $files = Get-ChildItem -LiteralPath $root -Recurse -File -Include '*.ps1', '*.psm1', '*.psd1' |
        Where-Object { $_.FullName -notmatch '[\/](dist|out|artifacts|staging|mount|work)[\/]' } |
        ForEach-Object FullName
}

# Parsing is CPU-bound and independent per file; parse in parallel.
$errorsFound = $files | ForEach-Object -ThrottleLimit ([Math]::Max(2, [Environment]::ProcessorCount)) -Parallel {
    $tokens = $null
    $errors = $null
    [void] [System.Management.Automation.Language.Parser]::ParseFile(
        $_, [ref] $tokens, [ref] $errors
    )
    foreach ($parseError in $errors) {
        "$($_):$($parseError.Extent.StartLineNumber): $($parseError.Message)"
    }
}

if ($errorsFound) {
    $errorsFound | ForEach-Object { Write-Error $_ }
    exit 1
}

Write-Host 'PowerShell syntax validation passed.'
