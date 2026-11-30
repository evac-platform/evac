#Requires -Version 5.1
Set-StrictMode -Version Latest

$script:releaseApi = 'https://api.github.com/repos/evac-platform/evac/releases'
$script:releasePage = 'https://github.com/evac-platform/evac/releases'

function Invoke-ScoutBuilderReleaseRequest {
    param([Parameter(Mandatory)][string]$Uri)
    $previousProtocol = [Net.ServicePointManager]::SecurityProtocol
    try {
        [Net.ServicePointManager]::SecurityProtocol = $previousProtocol -bor [Net.SecurityProtocolType]::Tls12
        $response = Invoke-RestMethod -Uri $Uri -Headers @{ 'User-Agent' = 'EVAC-Builder'; Accept = 'application/vnd.github+json' } -TimeoutSec 20 -ErrorAction Stop
        return $response
    }
    finally { [Net.ServicePointManager]::SecurityProtocol = $previousProtocol }
}

function ConvertTo-ScoutBuilderRelease {
    param([Parameter(Mandatory)]$Release)
    if ($Release.draft -or $Release.prerelease -or $Release.tag_name -notmatch '^builder-v(\d+\.\d+\.\d+)$') { return }
    $version = [version]$Matches[1]
    $name = "EVAC-Builder-$version-x64.msi"
    $setupName = "EVAC-Builder-Setup-$version-x64.exe"
    if (@($Release.assets | Where-Object { $_.name -ceq $setupName }).Count -gt 0) { $name = $setupName }
    $url = "$script:releasePage/download/builder-v$version/$name"
    $assets = @($Release.assets | Where-Object { $_.name -ceq $name })
    if ($assets.Count -ne 1 -or $assets[0].browser_download_url -cne $url) {
        throw "Builder $version does not have the expected official x64 MSI."
    }
    $asset = $assets[0]
    if (-not $asset.PSObject.Properties['digest'] -or [string]$asset.digest -notmatch '^sha256:([a-fA-F0-9]{64})$') {
        throw "Builder $version has no GitHub SHA-256 digest; the update cannot be verified."
    }
    [pscustomobject]@{
        Version = $version.ToString()
        DownloadUrl = $url
        ReleaseUrl = "$script:releasePage/tag/builder-v$version"
        FileName = $name
        Sha256 = $Matches[1].ToLowerInvariant()
    }
}

function Get-ScoutBuilderUpdate {
    [CmdletBinding()]
    param([Parameter(Mandatory)][version]$CurrentVersion)
    # Do not use /latest: the repository also publishes non-Builder releases.
    $releases = @(Invoke-ScoutBuilderReleaseRequest -Uri ($script:releaseApi + '?per_page=100'))
    $latest = $null
    foreach ($release in $releases) {
        if ($release.draft -or $release.prerelease -or $release.tag_name -notmatch '^builder-v(\d+\.\d+\.\d+)$') { continue }
        $candidateVersion = [version]$Matches[1]
        if ($null -eq $latest -or $candidateVersion -gt [version]$latest.Version) {
            $latest = [pscustomobject]@{ Version = $candidateVersion; Release = $release }
        }
    }
    if ($null -eq $latest) { throw 'No stable EVAC Builder release was found on GitHub.' }
    $available = $latest.Version -gt $CurrentVersion
    $update = if ($available) { ConvertTo-ScoutBuilderRelease -Release $latest.Release } else { $null }
    [pscustomobject]@{ UpdateAvailable = $available; CurrentVersion = $CurrentVersion.ToString(); LatestVersion = $latest.Version.ToString(); Update = $update }
}

function Save-ScoutBuilderUpdate {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][version]$CurrentVersion,
        [Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+$')][string]$Version,
        [Parameter(Mandatory)][string]$DownloadRoot
    )
    if ([version]$Version -le $CurrentVersion) { throw 'Only a newer Builder version may be installed.' }
    # Re-fetch this exact release rather than trusting a saved check result.
    $release = Invoke-ScoutBuilderReleaseRequest -Uri "$script:releaseApi/tags/builder-v$Version"
    $update = ConvertTo-ScoutBuilderRelease -Release $release
    if ($null -eq $update -or $update.Version -cne $Version) { throw 'The requested stable Builder release is no longer available.' }
    $folder = Join-Path $DownloadRoot ([guid]::NewGuid().ToString('N'))
    [void](New-Item -ItemType Directory -Path $folder -Force -ErrorAction Stop)
    $path = Join-Path $folder $update.FileName
    $partial = $path + '.partial'
    $previousProtocol = [Net.ServicePointManager]::SecurityProtocol
    try {
        [Net.ServicePointManager]::SecurityProtocol = $previousProtocol -bor [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $update.DownloadUrl -OutFile $partial -UseBasicParsing -TimeoutSec 180 -ErrorAction Stop
        $hash = (Get-FileHash -LiteralPath $partial -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
        if ($hash -cne $update.Sha256) { throw 'The downloaded MSI failed SHA-256 verification. Nothing will be installed.' }
        Move-Item -LiteralPath $partial -Destination $path -ErrorAction Stop
        [pscustomobject]@{ Version = $update.Version; Path = [IO.Path]::GetFullPath($path); Sha256 = $hash }
    }
    catch {
        if (Test-Path -LiteralPath $partial) { Remove-Item -LiteralPath $partial -Force }
        throw
    }
    finally { [Net.ServicePointManager]::SecurityProtocol = $previousProtocol }
}

function Start-ScoutBuilderUpdateInstaller {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][ValidatePattern('^[a-fA-F0-9]{64}$')][string]$Sha256
    )
    if ([IO.Path]::GetFileName($Path) -notmatch '^EVAC-Builder-(?:Setup-\d+\.\d+\.\d+-x64\.exe|\d+\.\d+\.\d+-x64\.msi)$') { throw 'Unexpected Builder installer filename.' }
    if ((Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash -ine $Sha256) {
        throw 'The downloaded MSI changed after verification. Nothing will be installed.'
    }
    $installer = Join-Path $env:SystemRoot 'System32\msiexec.exe'
    if ([IO.Path]::GetExtension($Path) -ieq '.exe') { return Start-Process -FilePath $Path -PassThru -ErrorAction Stop }
    # Use the normal interactive MSI upgrade UI, including Windows UAC consent.
    Start-Process -FilePath $installer -ArgumentList @('/i', ('"' + [IO.Path]::GetFullPath($Path) + '"')) -PassThru -ErrorAction Stop
}

Export-ModuleMember -Function Get-ScoutBuilderUpdate, Save-ScoutBuilderUpdate, Start-ScoutBuilderUpdateInstaller
