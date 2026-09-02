#Requires -Version 7.2
[CmdletBinding()]
param()

$root = Resolve-Path (Join-Path $PSScriptRoot '..')
$failed = $false
Get-ChildItem -LiteralPath $root -Recurse -File -Include '*.ps1', '*.psm1', '*.psd1' |
    Where-Object { $_.FullName -notmatch '[\\/](dist|out|artifacts|staging|mount|work)[\\/]' } |
    ForEach-Object {
        $tokens = $null
        $errors = $null
        [void] [System.Management.Automation.Language.Parser]::ParseFile(
            $_.FullName,
            [ref] $tokens,
            [ref] $errors
        )
        foreach ($parseError in $errors) {
            Write-Error "$($_.FullName):$($parseError.Extent.StartLineNumber): $($parseError.Message)"
            $failed = $true
        }
    }

if ($failed) {
    exit 1
}

Write-Host 'PowerShell syntax validation passed.'
