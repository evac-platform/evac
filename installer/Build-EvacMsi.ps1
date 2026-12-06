#Requires -Version 5.1
<#
.SYNOPSIS
Builds the EVAC Builder MSI locally with the WiX 3.x command-line tools.

.DESCRIPTION
Stages the tracked Builder, runtime, broker and launcher files from a clean
Git tree plus the already prepared portable browser bundle, generates the file
list, and runs candle/light. The MSI is written under ignored dist/. Nothing is
installed, published or uploaded. The Windows ADK and WinPE add-on are never
included, and neither are WinRE images or wireless packages. Only the fixed-purpose
WinRE source helper code is compiled and bundled.

WiX is not bundled or downloaded by this script: pass -WixRoot to an extracted
WiX 3.14 binaries folder (the default is work/tools/wix314).

.PARAMETER BrowserBundle
Prepared portable browser package (must contain chromium-package.json). It is
shipped under bundles\portable-chromium in the install folder.
#>
[CmdletBinding()]
param (
    [string]$Version,
    [string]$WixRoot,
    [string]$BrowserBundle,
    [string]$OutputDirectory,
    [switch]$AllowDirtyTree
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$repositoryRoot = Split-Path -Parent $PSScriptRoot
if (-not $WixRoot) { $WixRoot = Join-Path $repositoryRoot 'work\tools\wix314' }
if (-not $BrowserBundle) { $BrowserBundle = Join-Path $repositoryRoot 'work\portable-chromium\evac-software-bundle' }
if (-not $OutputDirectory) { $OutputDirectory = Join-Path $repositoryRoot 'dist' }
if (-not $Version) {
    # The Builder has its own version, independent of Platform.Version (Scout).
    Import-Module (Join-Path $repositoryRoot 'build\Scout.BuilderModel.psm1') -Force
    $Version = Get-ScoutBuilderVersion -PlatformRoot $repositoryRoot
}
if ($Version -notmatch '^\d+\.\d+\.\d+$') { throw "Version must look like 1.2.0 (got '$Version')." }
# Fixed for the life of the product so newer MSIs upgrade older ones.
$upgradeCode = '{8D5C1E42-7A3B-4F0E-9C61-2B84D7E5A901}'

foreach ($tool in 'candle.exe', 'light.exe') {
    if (-not (Test-Path -LiteralPath (Join-Path $WixRoot $tool))) {
        throw "WiX tool not found: $(Join-Path $WixRoot $tool). Extract the WiX 3.14 binaries and pass -WixRoot."
    }
}
if (-not (Test-Path -LiteralPath (Join-Path $BrowserBundle 'chromium-package.json'))) {
    throw "No prepared portable browser at $BrowserBundle (chromium-package.json missing)."
}

$git = (Get-Command git -ErrorAction Stop).Source
$dirty = @(& $git -C $repositoryRoot status --porcelain --untracked-files=no)
if ($dirty.Count -gt 0 -and -not $AllowDirtyTree) {
    throw "The working tree has uncommitted tracked changes; commit them first (or pass -AllowDirtyTree for a test build):`n$($dirty -join "`n")"
}
$commit = (& $git -C $repositoryRoot rev-parse HEAD).Trim()

# Embed trusted controller source in a bootstrap EXE carried by the MSI Binary
# table. A deferred SYSTEM action must not execute a user-writable installed
# path, or apply LockPermissions through legacy ProgramData junctions.
$initializerBuild = Join-Path $repositoryRoot 'work\data-root-initializer'
[void](New-Item -ItemType Directory -Path $initializerBuild -Force)
$initializerExe = Join-Path $initializerBuild 'Evac.DataRootInitializer.exe'
$framework = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319'
$csc = Join-Path $framework 'csc.exe'
$automation = Join-Path $env:SystemRoot 'Microsoft.NET\assembly\GAC_MSIL\System.Management.Automation\v4.0_3.0.0.0__31bf3856ad364e35\System.Management.Automation.dll'
foreach ($dependency in @($csc, $automation)) {
    if (-not (Test-Path -LiteralPath $dependency)) { throw "Windows PowerShell 5.1/.NET Framework dependency missing: $dependency" }
}
& $csc /nologo /target:exe /platform:x64 ("/out:$initializerExe") ("/reference:$automation") `
    ("/resource:$(Join-Path $repositoryRoot 'build\Scout.ScriptSetUpdate.psm1'),Evac.ScriptStore.Source") `
    (Join-Path $PSScriptRoot 'DataRootInitializer.cs')
if ($LASTEXITCODE -ne 0) { throw 'Could not compile the MSI data-root initializer.' }

# Compile only project helper code; never include a recovery image or host files.
$winreHelper = Join-Path $initializerBuild 'EVAC-WinreSource.exe'
& $csc /nologo /target:exe /platform:x64 ("/out:$winreHelper") `
    ("/win32manifest:$(Join-Path $PSScriptRoot 'WinreSourceBroker.manifest')") `
    (Join-Path $PSScriptRoot 'WinreSourceBroker.cs')
if ($LASTEXITCODE -ne 0) { throw 'Could not compile the WinRE source helper.' }

# --- Stage ---------------------------------------------------------------
$stage = Join-Path $repositoryRoot ("work\msi-staging\$Version")
if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
[void](New-Item -ItemType Directory -Path $stage -Force)

$tracked = @(& $git -C $repositoryRoot ls-files -- build src launcher schemas broker 'tools/Prepare-ScoutWlan.ps1' 'docs/wlan-support.md' LICENSE README.md CHANGELOG.md) |
    Where-Object { $_ -notmatch '^broker/VM/' }
foreach ($relative in $tracked) {
    $target = Join-Path $stage ($relative -replace '/', '\')
    [void](New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force)
    Copy-Item -LiteralPath (Join-Path $repositoryRoot ($relative -replace '/', '\')) -Destination $target
}
Copy-Item -LiteralPath $winreHelper -Destination (Join-Path $stage 'EVAC-WinreSource.exe')
# Bind the already existing, admin-enrolled servicing worker to exactly this
# packaged executable. Checkout installers leave the opt-in action disabled.
$stagedBroker = Join-Path $stage 'broker/Invoke-EvacScoutElevationBroker.ps1'
$brokerSource = [IO.File]::ReadAllText($stagedBroker)
$token = 'EVAC_MSI_WINRE_HELPER_SHA256'
if ([regex]::Matches($brokerSource,$token).Count -ne 1) { throw 'Wi-Fi broker helper pin slot missing or ambiguous.' }
$helperHash = (Get-FileHash -LiteralPath $winreHelper -Algorithm SHA256).Hash.ToLowerInvariant()
[IO.File]::WriteAllText($stagedBroker,$brokerSource.Replace($token,$helperHash),[Text.UTF8Encoding]::new($true))
$bundleTarget = Join-Path $stage 'bundles\portable-chromium'
[void](New-Item -ItemType Directory -Path $bundleTarget -Force)
Copy-Item -Path (Join-Path $BrowserBundle '*') -Destination $bundleTarget -Recurse -Force
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'BUNDLED-BROWSER-NOTICE.txt') -Destination (Join-Path $stage 'bundles\BUNDLED-BROWSER-NOTICE.txt')
& (Join-Path $PSScriptRoot 'Build-EvacBuilderLauncher.ps1') -OutputDirectory $stage -Version $Version | Out-Null
foreach ($forbidden in '*.wim', '*.iso', '*.vhd', '*.vhdx', '*.mrimg') {
    if (Get-ChildItem -LiteralPath $stage -Recurse -File -Filter $forbidden) { throw "Staging contains a forbidden file type: $forbidden" }
}

# --- Generate the file list ---------------------------------------------
function Get-StableId([string]$Prefix, [string]$Text) {
    $md5 = [System.Security.Cryptography.MD5]::Create()
    $bytes = $md5.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text.ToLowerInvariant()))
    $Prefix + '_' + ([BitConverter]::ToString($bytes) -replace '-', '').Substring(0, 24)
}
function Get-StableGuid([string]$Text) {
    $md5 = [System.Security.Cryptography.MD5]::Create()
    $bytes = $md5.ComputeHash([System.Text.Encoding]::UTF8.GetBytes('EVAC-Builder|' + $Text.ToLowerInvariant()))
    '{' + ([Guid]::new($bytes)).ToString().ToUpperInvariant() + '}'
}
function ConvertTo-XmlText([string]$Text) { [System.Security.SecurityElement]::Escape($Text) }

$stageFull = (Resolve-Path -LiteralPath $stage).Path.TrimEnd('\')
$directoryXml = New-Object System.Text.StringBuilder
$componentIds = New-Object System.Collections.Generic.List[string]
function Write-Directory([string]$Path, [int]$Depth) {
    $indent = '  ' * $Depth
    foreach ($file in @(Get-ChildItem -LiteralPath $Path -File | Sort-Object Name)) {
        $relative = $file.FullName.Substring($stageFull.Length + 1)
        $componentId = Get-StableId 'c' $relative
        $componentIds.Add($componentId)
        [void]$directoryXml.AppendLine(('{0}<Component Id="{1}" Guid="{2}" Win64="yes"><File Id="{3}" Name="{4}" Source="{5}" KeyPath="yes" /></Component>' -f `
                    $indent, $componentId, (Get-StableGuid $relative), (Get-StableId 'f' $relative), (ConvertTo-XmlText $file.Name), (ConvertTo-XmlText $file.FullName)))
    }
    foreach ($directory in @(Get-ChildItem -LiteralPath $Path -Directory | Sort-Object Name)) {
        $relative = $directory.FullName.Substring($stageFull.Length + 1)
        [void]$directoryXml.AppendLine(('{0}<Directory Id="{1}" Name="{2}">' -f $indent, (Get-StableId 'd' $relative), (ConvertTo-XmlText $directory.Name)))
        Write-Directory -Path $directory.FullName -Depth ($Depth + 1)
        [void]$directoryXml.AppendLine("$indent</Directory>")
    }
}
Write-Directory -Path $stageFull -Depth 2

$build = Join-Path $repositoryRoot 'work\msi-build'
if (Test-Path -LiteralPath $build) { Remove-Item -LiteralPath $build -Recurse -Force }
[void](New-Item -ItemType Directory -Path $build -Force)
$filesWxs = Join-Path $build 'Files.wxs'
$groupRefs = ($componentIds | ForEach-Object { "      <ComponentRef Id=`"$_`" />" }) -join "`r`n"
$xml = @"
<?xml version="1.0" encoding="UTF-8"?>
<Wix xmlns="http://schemas.microsoft.com/wix/2006/wi">
  <Fragment>
    <DirectoryRef Id="INSTALLFOLDER">
$($directoryXml.ToString())    </DirectoryRef>
  </Fragment>
  <Fragment>
    <ComponentGroup Id="EvacFiles">
$groupRefs
    </ComponentGroup>
  </Fragment>
</Wix>
"@
[System.IO.File]::WriteAllText($filesWxs, $xml, (New-Object System.Text.UTF8Encoding($false)))

# --- License text for the setup dialog ----------------------------------
$licenseText = [System.IO.File]::ReadAllText((Join-Path $repositoryRoot 'LICENSE'))
$rtfBody = ($licenseText -replace '\\', '\\' -replace '\{', '\{' -replace '\}', '\}') -replace "`r?`n", "\par`r`n"
$licenseRtf = Join-Path $build 'License.rtf'
[System.IO.File]::WriteAllText($licenseRtf, '{\rtf1\ansi\deff0{\fonttbl{\f0 Consolas;}}\f0\fs18 ' + $rtfBody + '}', [System.Text.Encoding]::ASCII)

# --- Compile and link ----------------------------------------------------
$output = Join-Path $OutputDirectory ("EVAC-Builder-$Version-x64.msi")
[void](New-Item -ItemType Directory -Path $OutputDirectory -Force)
$candle = Join-Path $WixRoot 'candle.exe'
$light = Join-Path $WixRoot 'light.exe'
& $candle -nologo -arch x64 -ext (Join-Path $WixRoot 'WixUIExtension.dll') `
    "-dProductVersion=$Version" "-dUpgradeCode=$upgradeCode" "-dLicenseRtf=$licenseRtf" "-dDataInitializerExe=$initializerExe" `
    -out ($build + '\') (Join-Path $PSScriptRoot 'EvacBuilder.wxs') $filesWxs
if ($LASTEXITCODE -ne 0) { throw "candle failed ($LASTEXITCODE)." }
& $light -nologo -ext (Join-Path $WixRoot 'WixUIExtension.dll') -cultures:en-us `
    -out $output (Join-Path $build 'EvacBuilder.wixobj') (Join-Path $build 'Files.wixobj')
if ($LASTEXITCODE -ne 0) { throw "light failed ($LASTEXITCODE)." }

$hash = (Get-FileHash -LiteralPath $output -Algorithm SHA256).Hash.ToLowerInvariant()
[pscustomobject][ordered]@{
    Msi = $output
    Version = $Version
    SourceCommit = $commit
    Files = $componentIds.Count
    SizeBytes = (Get-Item -LiteralPath $output).Length
    Sha256 = $hash
}
