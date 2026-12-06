#Requires -Version 5.1

[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param (
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$SourceWim,

    [Parameter(Mandatory)]
    [ValidateRange(1, [int]::MaxValue)]
    [int]$ImageIndex,

    [string]$PlatformRoot,

    [string]$WorkRoot,

    [string]$OutputWim,

    [switch]$IncludeIso,

    [string]$OutputIso,

    [string]$ChromiumRoot,

    [string]$WlanRoot,

    [switch]$IncludeWifi,

    [string]$AdkRoot,

    [ValidateNotNullOrEmpty()]
    [string]$PayloadRelativePath = 'EVAC',

    [string]$OptionalComponentRoot,

    [string]$BuildProfilePath,

    [string[]]$OptionalComponentPath = @(),

    [switch]$AllowOutputReplacement,

    [switch]$ConfirmBuild
)

$ErrorActionPreference = 'Stop'
$repositoryRoot = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($PlatformRoot)) {
    $PlatformRoot = $repositoryRoot
}
if ([string]::IsNullOrWhiteSpace($BuildProfilePath)) {
    $BuildProfilePath = Join-Path $PSScriptRoot `
        'profiles/EVAC-Scout.amd64.psd1'
}
$buildPlanningPath = Join-Path $PSScriptRoot 'Scout.BuildPlanning.psd1'
$imageBuildPath = Join-Path $PSScriptRoot 'Scout.ImageBuild.psm1'
$validationPath = Join-Path $PSScriptRoot 'Scout.BuildValidation.psm1'

Import-Module $buildPlanningPath -Force -ErrorAction Stop
Import-Module $imageBuildPath -Force -ErrorAction Stop
Import-Module $validationPath -Force -ErrorAction Stop

if ($IncludeWifi) {
    if ($WlanRoot) { throw 'Wi-Fi with native WinRE cannot be combined with a grafted WLAN package.' }
    Import-Module (Join-Path $PSScriptRoot 'Scout.WifiSource.psm1') -Force
    if (-not $ConfirmBuild -or $WhatIfPreference) {
        Write-Host (Invoke-ScoutWifiSourcePreparation -Enabled -Review)
        return
    }
    # Check the servicing broker before prompting for a source copy. Older
    # clients cannot suppress the recovery shell in the disposable mount.
    Import-Module (Join-Path $PSScriptRoot 'Scout.BuildElevationBroker.psm1') -Force
    $brokerClient = Get-Command -Name (Get-ScoutElevationBrokerClientPath) -CommandType ExternalScript -ErrorAction SilentlyContinue
    $sourceAction = $false
    if ($brokerClient -and $brokerClient.Parameters.ContainsKey('Operation')) {
        $sourceAction = @($brokerClient.Parameters['Operation'].Attributes |
            Where-Object { $_ -is [Management.Automation.ValidateSetAttribute] } |
            ForEach-Object ValidValues) -contains 'Prepare-WinreWifiSource'
    }
    if (-not $sourceAction -or -not $brokerClient.Parameters.ContainsKey('SuppressWinreShell')) {
        throw 'Wi-Fi requires the updated Scout servicing broker. Install or update it before building with Wi-Fi. Wi-Fi off is still available.'
    }
    $SourceWim = Invoke-ScoutWifiSourcePreparation -Enabled
    $ImageIndex = 1
}

function Initialize-ScoutExplorerPlusPlus {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$Destination)

    $ErrorActionPreference = 'Stop'
    if (Test-Path -LiteralPath $Destination) { throw 'Choose a new package directory.' }
    $repo = 'derceg/explorerplusplus'
    $headers = @{ 'User-Agent' = 'EVAC-Scout-Builder'; Accept = 'application/vnd.github+json' }
    $release = Invoke-RestMethod -Uri "https://api.github.com/repos/$repo/releases/latest" -Headers $headers -TimeoutSec 45
    $tag = [string]$release.tag_name
    if ($release.draft -or $release.prerelease -or $tag -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,100}$') {
        throw 'Explorer++ did not return a valid stable upstream release.'
    }
    $assets = @($release.assets | Where-Object name -ceq 'explorerpp_x64.zip')
    $url = "https://github.com/$repo/releases/download/$tag/explorerpp_x64.zip"
    if ($assets.Count -ne 1 -or $assets[0].browser_download_url -cne $url -or
            [long]$assets[0].size -lt 1 -or [long]$assets[0].size -gt 64MB) {
        throw "Explorer++ release '$tag' has no expected x64 archive."
    }
    $published = [string]$assets[0].digest
    if ($published -match '^sha256:([a-fA-F0-9]{64})$') { $expected = $Matches[1] }
    elseif (-not $published -and $tag -ceq 'version-1.4.0') {
        # This older official asset predates GitHub's release digests.
        $expected = '81EC54586DFEF888B886D409AFA22E31F22D4F6BA35D52D93074B4EE64B79B0C'
    }
    else { throw "Explorer++ release '$tag' has no verifiable SHA-256 digest." }

    $stage = Split-Path -Parent $Destination
    $zip = Join-Path $stage 'explorerpp_x64.zip'
    try {
        if (Test-Path -LiteralPath $zip) { throw 'Explorer++ download file already exists.' }
        Invoke-WebRequest -UseBasicParsing -TimeoutSec 90 -Uri $url -OutFile $zip
        $archiveHash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
        if ((Get-Item -LiteralPath $zip).Length -ne [long]$assets[0].size -or $archiveHash -ne $expected) {
            throw "Explorer++ release '$tag' does not match its expected size and SHA-256."
        }
        $dest = New-Item -ItemType Directory -Path $Destination
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $archive = [IO.Compression.ZipFile]::OpenRead($zip)
        try {
            $files = [ordered]@{}
            foreach ($name in @('Explorer++.exe','License.txt','Readme.txt')) {
                $matches = @($archive.Entries | Where-Object FullName -ceq $name)
                if ($matches.Count -ne 1 -or $matches[0].Length -lt 1 -or $matches[0].Length -gt 64MB) {
                    throw "Explorer++ archive is missing a valid '$name'."
                }
                $target = Join-Path $dest.FullName $name
                [IO.Compression.ZipFileExtensions]::ExtractToFile($matches[0], $target)
                $files[$name] = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash
            }
        }
        finally { $archive.Dispose() }
        [ordered]@{
            Tag = $tag
            ArchiveUrl = $url
            ArchiveSha256 = $archiveHash
            SourceUrl = "https://github.com/$repo/tree/$tag"
            Files = $files
        } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $dest.FullName 'explorerplusplus-package.json') -Encoding UTF8
        $dest.FullName
    }
    finally {
        if ([IO.File]::Exists($zip)) { [IO.File]::Delete($zip) }
    }
}

function New-ScoutExplorerInputDirectory {
    $localData = [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
    if ([string]::IsNullOrWhiteSpace($localData)) { throw 'Local application data is unavailable for Explorer++ staging.' }
    $root = Join-Path $localData 'EvacScoutBuildInputs'
    [void][IO.Directory]::CreateDirectory($root)
    if ((Get-Item -LiteralPath $root -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'Explorer++ build staging must not use a redirected directory.'
    }
    $path = Join-Path $root ('explorer-' + [Guid]::NewGuid().ToString('N'))
    return (New-Item -ItemType Directory -Path $path -ErrorAction Stop).FullName
}

function Remove-ScoutExplorerInputDirectory {
    param([Parameter(Mandatory)][string]$Path)

    $localData = [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData)
    $root = [IO.Path]::GetFullPath((Join-Path $localData 'EvacScoutBuildInputs'))
    $full = [IO.Path]::GetFullPath($Path)
    if ((Split-Path -Parent $full) -ne $root -or
            (Split-Path -Leaf $full) -cnotmatch '^explorer-[0-9a-f]{32}$' -or
            -not [IO.Directory]::Exists($full)) { return }
    if (((Get-Item -LiteralPath $root -Force).Attributes -bor
            (Get-Item -LiteralPath $full -Force).Attributes) -band [IO.FileAttributes]::ReparsePoint) { return }

    $package = Join-Path $full 'package'
    if ([IO.Directory]::Exists($package)) {
        if ((Get-Item -LiteralPath $package -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { return }
        foreach ($name in @('Explorer++.exe','License.txt','Readme.txt','explorerplusplus-package.json')) {
            [IO.File]::Delete((Join-Path $package $name))
        }
        # Never recursively remove an unexpected entry.
        [IO.Directory]::Delete($package)
    }
    [IO.File]::Delete((Join-Path $full 'explorerpp_x64.zip'))
    [IO.Directory]::Delete($full)
}

$adkParameters = @{}
if ($PSBoundParameters.ContainsKey('AdkRoot')) {
    $adkParameters.AdkRoot = $AdkRoot
}
$adkEnvironment = Resolve-ScoutAdkEnvironment @adkParameters
if ([string]::IsNullOrWhiteSpace($OptionalComponentRoot)) {
    $OptionalComponentRoot = $adkEnvironment.OptionalComponentRoot
}

$buildProfile = Import-ScoutWinPEBuildProfile `
    -ProfilePath $BuildProfilePath `
    -OptionalComponentRoot $OptionalComponentRoot

if (-not $WhatIfPreference) {
    $preflight = Test-ScoutBuildPrerequisite `
        -SourceWim $SourceWim `
        -ImageIndex $ImageIndex `
        -BuildProfile $buildProfile `
        -AdkEnvironment $adkEnvironment `
        -OptionalComponentPath $OptionalComponentPath
    if (-not $preflight.Ready) {
        $failures = @($preflight.Checks | Where-Object {
                $_.Required -and -not $_.Passed
            } | ForEach-Object {
                '[{0}] {1}' -f $_.Name, $_.Detail
            }) -join [Environment]::NewLine
        throw "Build prerequisites failed before staging:$([Environment]::NewLine)$failures"
    }
}

$planParameters = @{
    SourceWim = $SourceWim
    ImageIndex = $ImageIndex
    PlatformRoot = $PlatformRoot
    PayloadRelativePath = $PayloadRelativePath
    OptionalComponentPath = $OptionalComponentPath
    BuildProfile = $buildProfile
    IncludeIso = $IncludeIso
}
if ($PSBoundParameters.ContainsKey('WorkRoot')) {
    $planParameters.WorkRoot = $WorkRoot
}
if ($PSBoundParameters.ContainsKey('OutputWim')) {
    $planParameters.OutputWim = $OutputWim
}
if ($PSBoundParameters.ContainsKey('OutputIso')) {
    $planParameters.OutputIso = $OutputIso
}
if ($PSBoundParameters.ContainsKey('ChromiumRoot')) { $planParameters.ChromiumRoot = $ChromiumRoot }
if ($PSBoundParameters.ContainsKey('WlanRoot')) { $planParameters.WlanRoot = $WlanRoot }
if ($IncludeWifi) { $planParameters.IncludeWifi = $true }

$explorerBuildStage = $null
try {
    if (-not $WhatIfPreference -and $ConfirmBuild) {
        $explorerBuildStage = New-ScoutExplorerInputDirectory
        $planParameters.ExplorerPlusPlusRoot = Initialize-ScoutExplorerPlusPlus -Destination (Join-Path $explorerBuildStage 'package')
    }
    else {
        Write-Host 'Explorer++ will be fetched from the latest stable upstream release only on a confirmed build.'
    }

    $plan = New-ScoutImageBuildPlan @planParameters
    $payloadBytes = [UInt64]0
    foreach ($payloadFile in @($plan.PayloadFiles)) {
        $payloadBytes += [UInt64]$payloadFile.SizeBytes
    }
    foreach ($component in @($plan.OptionalComponents)) {
        $payloadBytes += [UInt64]$component.SizeBytes
    }
    $freeSpace = Test-ScoutBuildFreeSpace `
        -WorkRoot $plan.WorkRoot `
        -SourceWimBytes $plan.SourceWim.SizeBytes `
        -PayloadBytes $payloadBytes
    if (-not $freeSpace.Passed) {
        throw "Insufficient build workspace space. Required $($freeSpace.RequiredBytes) bytes; available $($freeSpace.AvailableBytes) bytes."
    }
    $mountState = Test-ScoutBuildMountState -MountPath $plan.MountPath
    if (-not $mountState.Passed) {
        throw "The planned mount path is already registered as mounted. $($mountState.Guidance)"
    }

    Write-Host ''
    Write-Host 'Recovery WIM build plan' -ForegroundColor Cyan
    Write-Host "Plan ID:       $($plan.PlanId)"
    Write-Host "Source WIM:    $($plan.SourceWim.Path)"
    Write-Host "Source SHA256: $($plan.SourceWim.Sha256)"
    Write-Host "Image index:   $($plan.ImageIndex)"
    Write-Host "Build profile: $($plan.BuildProfile.Id)"
    Write-Host "Architecture:  $($plan.BuildProfile.Architecture)"
    Write-Host "ADK version:   $($plan.BuildProfile.AdkVersion)"
    Write-Host "Working root:  $($plan.WorkRoot)"
    Write-Host "Output WIM:    $($plan.OutputWim)"
    if ($plan.OutputIso) {
        Write-Host "Output ISO:    $($plan.OutputIso)"
    }
    Write-Host "Free space:    $($freeSpace.AvailableBytes) bytes available"
    if (-not $mountState.InspectionAvailable) {
        Write-Warning 'Mounted-image state cannot be inspected on this host; execution will require Windows DISM.'
    }
    Write-Host ''
    Write-Host 'Planned mutations:' -ForegroundColor Yellow
    foreach ($mutation in $plan.PlannedMutations) {
        Write-Host (
            '  {0}. {1}: {2} -> {3}' -f `
                $mutation.Sequence,
                $mutation.Action,
                $(if ($mutation.Source) { $mutation.Source } else { '[none]' }),
                $mutation.Target
        )
    }
    foreach ($warning in $plan.Warnings) {
        Write-Warning $warning
    }
    Write-Host ''

    if (-not $WhatIfPreference -and -not $ConfirmBuild) {
        throw "No changes were made. Review plan '$($plan.PlanId)', then rerun with -ConfirmBuild."
    }

    $invokeParameters = @{
        Plan = $plan
        AdkEnvironment = $adkEnvironment
        AllowOutputReplacement = $AllowOutputReplacement
        Confirm = $false
    }
    if ($WhatIfPreference) {
        $invokeParameters.WhatIf = $true
    }
    else {
        $invokeParameters.ConfirmedPlanId = $plan.PlanId
    }

    Invoke-ScoutImageBuild @invokeParameters
}
finally {
    if ($explorerBuildStage) {
        try { Remove-ScoutExplorerInputDirectory -Path $explorerBuildStage }
        catch { Write-Warning "Could not clean this build's Explorer++ inputs at '$explorerBuildStage': $($_.Exception.Message)" }
    }
}
