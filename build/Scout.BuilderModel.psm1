#Requires -Version 5.1
# Logic behind the EVAC Builder window (build/Start-EvacBuilder.ps1).
#
# Everything testable lives here so the window itself stays thin: option
# validation, the exact Invoke-ScoutBuild.ps1 argument list, and the optional
# copy of a finished ISO to a USB stick. The window never builds an image by
# itself; it always runs build/Invoke-ScoutBuild.ps1.

Set-StrictMode -Version Latest

function Get-ScoutBuilderRoots {
    <# Baseline only. Keep shell and payload identities explicit even when colocated. #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$BuilderRoot)
    $root = [IO.Path]::GetFullPath($BuilderRoot)
    [pscustomobject]@{ BuilderRoot = $root; ScriptSetRoot = $root; Source = 'InstalledBaseline' }
}

function Invoke-ScoutBuilderInspection {
    <# Start without RunAs: inspection inherits the ordinary Builder user's token. #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$BuilderRoot,
        [Parameter(Mandatory)][string]$ScriptSetRoot,
        [string]$AdkRoot
    )
    $arguments = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
        (Join-Path $BuilderRoot 'build/Invoke-ScoutBuilderInspection.ps1'),
        '-BuilderRoot', $BuilderRoot, '-ScriptSetRoot', $ScriptSetRoot)
    if ($AdkRoot) { $arguments += @('-AdkRoot', $AdkRoot) }
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
    $info.Arguments = ConvertTo-ScoutProcessArgumentString -Argument $arguments
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = New-Object Text.UTF8Encoding($false)
    $info.StandardErrorEncoding = New-Object Text.UTF8Encoding($false)
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $info
    try {
        [void]$process.Start()
        # Drain both streams concurrently so a failing worker cannot deadlock.
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit(30000)) {
            $process.Kill()
            throw 'Script inspection timed out. Check the local script set and try again.'
        }
        $output = $stdout.GetAwaiter().GetResult()
        $errorText = $stderr.GetAwaiter().GetResult()
        if ($process.ExitCode -ne 0) { throw "Script inspection failed: $errorText" }
        $output | ConvertFrom-Json -ErrorAction Stop
    }
    finally { $process.Dispose() }
}

function Get-ScoutBuilderDefaultBaseName {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$PlatformRoot)
    $config=Import-PowerShellDataFile -LiteralPath (Join-Path $PlatformRoot 'launcher/config.psd1')
    $version=[string]$config.Platform.Version
    if ($version -notmatch '^\d+\.\d+\.\d+(?:\.\d+)?$') {
        throw 'Platform.Version must have three or four numeric components before building media.'
    }
    return 'EVAC-Scout-'+$version
}

function Get-ScoutBuilderVersion {
    <#
    .SYNOPSIS
    Returns the EVAC Builder release version from build/BuilderVersion.psd1.
    .DESCRIPTION
    The Builder (window, MSI, setup EXE and update checks) is versioned on its
    own, separately from launcher/config.psd1 Platform.Version, which names
    Scout media and the runtime. Windows Installer compares only the first three
    parts, so exactly three numeric parts are required.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$PlatformRoot)
    $path=Join-Path $PlatformRoot 'build/BuilderVersion.psd1'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Builder version file not found: $path"
    }
    $version=[string](Import-PowerShellDataFile -LiteralPath $path).Version
    if ($version -notmatch '^\d+\.\d+\.\d+$') {
        throw "build/BuilderVersion.psd1 Version must look like 1.2.0 (got '$version')."
    }
    return $version
}

function Test-ScoutBuilderRequest {
    <#
    .SYNOPSIS
    Validates the options chosen in the Builder window before any build starts.
    Returns an object with IsValid and a list of plain-language Problems.
    #>
    [CmdletBinding()]
    param (
        [string]$SourceWim,
        [string]$OutputFolder,
        [string]$BaseName,
        [bool]$CreateIso = $true,
        [string]$ChromiumRoot,
        [string]$WlanRoot
    )

    $problems = New-Object System.Collections.Generic.List[string]

    if ([string]::IsNullOrWhiteSpace($SourceWim)) {
        $problems.Add('Choose the WinPE base image (winpe.wim) from the installed ADK.')
    }
    elseif (-not (Test-Path -LiteralPath $SourceWim -PathType Leaf)) {
        $problems.Add("The WinPE base image was not found: $SourceWim")
    }
    elseif ([System.IO.Path]::GetExtension($SourceWim) -ne '.wim') {
        $problems.Add('The WinPE base image must be a .wim file.')
    }

    if ([string]::IsNullOrWhiteSpace($OutputFolder)) {
        $problems.Add('Choose a folder for the finished files.')
    }
    elseif (Test-Path -LiteralPath $OutputFolder -PathType Leaf) {
        $problems.Add('The output location is a file; choose a folder.')
    }

    if ([string]::IsNullOrWhiteSpace($BaseName)) {
        $problems.Add('Enter a name for the output files.')
    }
    elseif ($BaseName -notmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$') {
        $problems.Add('The file name may use only letters, numbers, dot, dash and underscore (up to 64 characters).')
    }

    foreach ($optional in @(
            @{ Label = 'portable browser folder'; Value = $ChromiumRoot },
            @{ Label = 'wireless folder'; Value = $WlanRoot }
        )) {
        if (-not [string]::IsNullOrWhiteSpace($optional.Value) -and
            -not (Test-Path -LiteralPath $optional.Value -PathType Container)) {
            $problems.Add(("The {0} was not found: {1}" -f $optional.Label, $optional.Value))
        }
    }

    [pscustomobject][ordered]@{
        IsValid = ($problems.Count -eq 0)
        Problems = @($problems)
        CreateIso = $CreateIso
    }
}

function Get-ScoutBuilderOutputPath {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][string]$OutputFolder,
        [Parameter(Mandatory)][string]$BaseName
    )

    [pscustomobject][ordered]@{
        Wim = [System.IO.Path]::Combine($OutputFolder, ($BaseName + '.wim'))
        Iso = [System.IO.Path]::Combine($OutputFolder, ($BaseName + '.iso'))
    }
}

function ConvertTo-ScoutBuildArgumentList {
    <#
    .SYNOPSIS
    Builds the argument list for powershell.exe -File build/Invoke-ScoutBuild.ps1.
    -Review leaves out -ConfirmBuild (plan only); otherwise -ConfirmBuild is added.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][string]$BuildScriptPath,
        [string]$PlatformRoot,
        [Parameter(Mandatory)][string]$SourceWim,
        [int]$ImageIndex = 1,
        [Parameter(Mandatory)][string]$OutputFolder,
        [Parameter(Mandatory)][string]$BaseName,
        [bool]$CreateIso = $true,
        [string]$ChromiumRoot,
        [string]$WlanRoot,
        [switch]$IncludeWifi,
        [string]$AdkRoot,
        [string]$WorkRoot,
        [switch]$ReplaceExisting,
        [switch]$Review
    )

    $paths = Get-ScoutBuilderOutputPath -OutputFolder $OutputFolder -BaseName $BaseName
    $list = New-Object System.Collections.Generic.List[string]
    foreach ($item in @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $BuildScriptPath)) {
        $list.Add($item)
    }
    $list.Add('-SourceWim'); $list.Add($SourceWim)
    if ($PlatformRoot) { $list.Add('-PlatformRoot'); $list.Add($PlatformRoot) }
    $list.Add('-ImageIndex'); $list.Add([string]$ImageIndex)
    $list.Add('-OutputWim'); $list.Add($paths.Wim)
    if ($CreateIso) {
        $list.Add('-IncludeIso')
        $list.Add('-OutputIso'); $list.Add($paths.Iso)
    }
    if (-not [string]::IsNullOrWhiteSpace($ChromiumRoot)) {
        $list.Add('-ChromiumRoot'); $list.Add($ChromiumRoot)
    }
    if ($IncludeWifi) { $list.Add('-IncludeWifi') }
    if (-not [string]::IsNullOrWhiteSpace($WlanRoot)) {
        $list.Add('-WlanRoot'); $list.Add($WlanRoot)
    }
    if (-not [string]::IsNullOrWhiteSpace($AdkRoot)) {
        $list.Add('-AdkRoot'); $list.Add($AdkRoot)
    }
    if (-not [string]::IsNullOrWhiteSpace($WorkRoot)) {
        $list.Add('-WorkRoot'); $list.Add($WorkRoot)
    }
    if ($ReplaceExisting) { $list.Add('-AllowOutputReplacement') }
    # Without -ConfirmBuild the build script prints its plan and stops (exit 1),
    # which is the Review mode. (-WhatIf is avoided: it breaks package reads.)
    if (-not $Review) { $list.Add('-ConfirmBuild') }
    , @($list)
}

function ConvertTo-ScoutProcessArgumentString {
    <# Joins arguments into one Windows command-line string, quoting as needed. #>
    [CmdletBinding()]
    param ([Parameter(Mandatory)][string[]]$Argument)

    (@($Argument | ForEach-Object {
                if ($_ -match '[\s"]' -or $_ -eq '') {
                    '"' + ($_ -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
                }
                else { $_ }
            })) -join ' '
}

function Test-ScoutBuilderUsbTarget {
    <#
    .SYNOPSIS
    Decides whether a volume may receive a copy of the finished ISO. Pure
    function over a candidate record so it can be tested without hardware.
    #>
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$Candidate)

    $reasons = New-Object System.Collections.Generic.List[string]
    if (-not $Candidate.IsRemovableUsb) { $reasons.Add('Not a removable USB drive.') }
    if ($Candidate.IsSystemOrBoot) { $reasons.Add('Holds the running system.') }
    if ($Candidate.FileSystem -ne 'FAT32') {
        $reasons.Add('Must be formatted FAT32 so UEFI firmware can boot it.')
    }
    if ([string]::IsNullOrWhiteSpace([string]$Candidate.DriveLetter)) {
        $reasons.Add('Has no drive letter.')
    }
    [pscustomobject][ordered]@{
        Allowed = ($reasons.Count -eq 0)
        Reasons = @($reasons)
    }
}

function Get-ScoutBuilderUsbCandidate {
    <# Lists volumes that might be USB sticks, with the data the window shows. #>
    [CmdletBinding()]
    param ()

    $results = New-Object System.Collections.Generic.List[object]
    foreach ($disk in @(Get-Disk -ErrorAction SilentlyContinue)) {
        if ($disk.BusType -ne 'USB') { continue }
        foreach ($partition in @(Get-Partition -DiskNumber $disk.Number -ErrorAction SilentlyContinue)) {
            $volume = $partition | Get-Volume -ErrorAction SilentlyContinue
            if (-not $volume) { continue }
            $letter = if ($partition.DriveLetter) { [string]$partition.DriveLetter } else { '' }
            $results.Add([pscustomobject][ordered]@{
                    DiskNumber = [int]$disk.Number
                    Model = [string]$disk.FriendlyName
                    SizeBytes = [UInt64]$disk.Size
                    DriveLetter = $letter
                    Label = [string]$volume.FileSystemLabel
                    FileSystem = [string]$volume.FileSystem
                    IsRemovableUsb = $true
                    IsSystemOrBoot = [bool]($disk.IsSystem -or $disk.IsBoot)
                    Display = ('{0}: {1} ({2:N1} GB, {3}, disk {4})' -f $letter, $disk.FriendlyName, ($disk.Size / 1GB), $volume.FileSystem, $disk.Number)
                })
        }
    }
    # Materialize the generic list and emit each candidate. Windows PowerShell
    # can fail to bind @($results), and callers already collect pipeline output.
    $results.ToArray()
}

function Copy-ScoutIsoToUsb {
    <#
    .SYNOPSIS
    Copies the contents of a finished EVAC Scout ISO onto an already formatted
    FAT32 USB volume. It never formats, partitions or deletes anything; files
    on the stick with the same names are overwritten.
    #>
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
    param (
        [Parameter(Mandatory)][string]$IsoPath,
        [Parameter(Mandatory)][object]$Candidate
    )

    $decision = Test-ScoutBuilderUsbTarget -Candidate $Candidate
    if (-not $decision.Allowed) {
        throw ('USB target refused: ' + ($decision.Reasons -join ' '))
    }
    if (-not (Test-Path -LiteralPath $IsoPath -PathType Leaf)) {
        throw "ISO not found: $IsoPath"
    }
    $destination = '{0}:\' -f $Candidate.DriveLetter
    if (-not $PSCmdlet.ShouldProcess($destination, "Copy EVAC Scout ISO contents")) { return }

    $mounted = $false
    try {
        $null = Mount-DiskImage -ImagePath $IsoPath -StorageType ISO -ErrorAction Stop
        $mounted = $true
        $volume = Get-DiskImage -ImagePath $IsoPath | Get-Volume
        $source = '{0}:\' -f $volume.DriveLetter
        $null = & robocopy.exe $source $destination /E /R:1 /W:1 /NFL /NDL /NJH /NJS /NP
        # robocopy exit codes below 8 mean success (files copied or none needed).
        if ($LASTEXITCODE -ge 8) { throw "Copy to $destination failed (robocopy exit code $LASTEXITCODE)." }
        foreach ($required in @('EFI\BOOT\bootx64.efi', 'sources\boot.wim')) {
            if (-not (Test-Path -LiteralPath (Join-Path $destination $required))) {
                throw "The USB stick is missing $required after copying."
            }
        }
    }
    finally {
        if ($mounted) { $null = Dismount-DiskImage -ImagePath $IsoPath -ErrorAction SilentlyContinue }
    }
    [pscustomobject][ordered]@{ Destination = $destination; Copied = $true }
}

function Get-ScoutBuilderDataRoot {
    <#
    .SYNOPSIS
    Where the Builder keeps its work files. In a source checkout this is the
    checkout itself (the ignored work folder); in an installed copy under
    Program Files it is the dedicated C:\ProgramData\EVAC folder, the one
    extra root the elevation broker allows.
    #>
    [CmdletBinding()]
    param ([Parameter(Mandatory)][string]$PlatformRoot)

    $full = [System.IO.Path]::GetFullPath($PlatformRoot).TrimEnd('\') + '\'
    $installed = $false
    foreach ($name in @('ProgramFiles', 'ProgramFiles(x86)')) {
        $pf = [Environment]::GetEnvironmentVariable($name)
        if ($pf -and $full.StartsWith(($pf.TrimEnd('\') + '\'), [StringComparison]::OrdinalIgnoreCase)) { $installed = $true }
    }
    $programData = [Environment]::GetEnvironmentVariable('ProgramData')
    if ([string]::IsNullOrWhiteSpace($programData)) { $programData = 'C:\ProgramData' }
    $dataRoot = [System.IO.Path]::Combine($programData, 'EVAC')
    [pscustomobject][ordered]@{
        IsInstalled = $installed
        DataRoot = $(if ($installed) { $dataRoot } else { $PlatformRoot })
        WorkRoot = $(if ($installed) { [System.IO.Path]::Combine($dataRoot, 'work\EVAC-Scout') } else { $null })
        WlanDestination = $(if ($installed) { [System.IO.Path]::Combine($dataRoot, 'wlan-package\bundle') } else { $null })
    }
}

function Get-ScoutOptionalBundle {
    <#
    .SYNOPSIS
    Finds the already prepared optional package (portable browser or wireless
    support) inside the repository's ignored work folder. Nothing is downloaded
    or created here.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][ValidateSet('Browser', 'Wireless')][string]$Kind,
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [string]$DataRoot
    )

    if ($Kind -eq 'Browser') {
        $manifest = 'chromium-package.json'
        $candidates = @('work\portable-chromium\evac-software-bundle', 'work\portable-chromium\bundle', 'bundles\portable-chromium')
    }
    else {
        $manifest = 'wlan-package.json'
        $candidates = @('work\wlan-package\bundle')
        if ($DataRoot) { $candidates += (Join-Path $DataRoot 'wlan-package\bundle') }
    }
    $found = $null
    foreach ($relative in $candidates) {
        $path = if ([System.IO.Path]::IsPathRooted($relative)) { $relative } else { Join-Path $RepositoryRoot $relative }
        if (Test-Path -LiteralPath (Join-Path $path $manifest) -PathType Leaf) { $found = $path; break }
    }
    [pscustomobject][ordered]@{
        Kind = $Kind
        Found = [bool]$found
        Path = $found
        DefaultPath = Join-Path $RepositoryRoot $candidates[0]
        Manifest = $manifest
    }
}

function Get-ScoutAdkCandidateRoot {
    <#
    .SYNOPSIS
    Lists where an ADK might be installed: the default Program Files location
    and wherever Windows recorded the install (the Windows Kits registry root
    and the ADK uninstall entry), which covers a custom install folder.
    #>
    [CmdletBinding()]
    param ()

    $roots = New-Object System.Collections.Generic.List[string]
    $programFiles = [Environment]::GetEnvironmentVariable('ProgramFiles(x86)')
    if ([string]::IsNullOrWhiteSpace($programFiles)) { $programFiles = 'C:\Program Files (x86)' }
    $roots.Add(([System.IO.Path]::Combine($programFiles, 'Windows Kits\10\Assessment and Deployment Kit')))

    foreach ($key in @(
            'HKLM:\SOFTWARE\Microsoft\Windows Kits\Installed Roots',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows Kits\Installed Roots')) {
        try {
            $kits = (Get-ItemProperty -LiteralPath $key -ErrorAction Stop).KitsRoot10
            if ($kits) { $roots.Add(([System.IO.Path]::Combine([string]$kits, 'Assessment and Deployment Kit'))) }
        }
        catch { $null = $_ }
    }
    foreach ($key in @(
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*')) {
        try {
            foreach ($entry in @(Get-ItemProperty -Path $key -ErrorAction Stop)) {
                $name = [string]$entry.DisplayName
                if ($name -like 'Windows Assessment and Deployment Kit*' -and $entry.InstallLocation) {
                    $roots.Add(([string]$entry.InstallLocation).TrimEnd('\'))
                }
            }
        }
        catch { $null = $_ }
    }
    , @($roots | Select-Object -Unique)
}

function Get-ScoutAdkPrerequisiteStatus {
    <#
    .SYNOPSIS
    Reports whether the two separate Microsoft downloads the build needs are
    present: the Windows ADK (Deployment Tools) and the WinPE add-on.
    An explicit -AdkRoot is checked alone; otherwise every candidate location
    is checked and the first complete one (else the first with the ADK) wins.
    #>
    [CmdletBinding()]
    param (
        [string]$AdkRoot,
        [string]$Architecture = 'amd64'
    )

    $candidates = if (-not [string]::IsNullOrWhiteSpace($AdkRoot)) { @($AdkRoot) }
    else { @(Get-ScoutAdkCandidateRoot) }

    $results = foreach ($root in $candidates) {
        $tools = Test-Path -LiteralPath ([System.IO.Path]::Combine($root, 'Deployment Tools')) -PathType Container
        $wim = [System.IO.Path]::Combine($root, "Windows Preinstallation Environment\$Architecture\en-us\winpe.wim")
        [pscustomobject]@{
            Root = $root; Tools = [bool]$tools
            Addon = [bool](Test-Path -LiteralPath $wim -PathType Leaf); BaseWim = $wim
        }
    }
    $best = @($results | Where-Object { $_.Tools -and $_.Addon }) | Select-Object -First 1
    if (-not $best) { $best = @($results | Where-Object { $_.Tools }) | Select-Object -First 1 }
    if (-not $best) { $best = @($results | Where-Object { $_.Addon }) | Select-Object -First 1 }
    if (-not $best) { $best = @($results)[0] }

    $missing = New-Object System.Collections.Generic.List[string]
    if (-not $best.Tools) { $missing.Add('Windows Assessment and Deployment Kit (ADK) - Deployment Tools') }
    if (-not $best.Addon) { $missing.Add('Windows PE add-on for the ADK (a separate download)') }
    [pscustomobject][ordered]@{
        AdkRoot = $best.Root
        BaseWim = $best.BaseWim
        CheckedLocations = @($candidates)
        DeploymentToolsFound = $best.Tools
        WinPeAddonFound = $best.Addon
        Ready = ($best.Tools -and $best.Addon)
        Missing = @($missing)
    }
}

function Get-ScoutInstallerFact {
    <# Reads the signature and version of a downloaded installer (no execution). #>
    [CmdletBinding()]
    param ([Parameter(Mandatory)][string]$Path)

    $signature = Get-AuthenticodeSignature -LiteralPath $Path
    $subject = if ($signature.SignerCertificate) { [string]$signature.SignerCertificate.Subject } else { '' }
    [pscustomobject][ordered]@{
        FileName = [System.IO.Path]::GetFileName($Path)
        SignatureStatus = [string]$signature.Status
        SignerSubject = $subject
        FileVersion = [string][System.Diagnostics.FileVersionInfo]::GetVersionInfo($Path).FileVersion
    }
}

function Test-ScoutAdkInstallerFact {
    <#
    .SYNOPSIS
    Decides whether a downloaded installer may be launched. It must be one of
    the two known Microsoft installers, carry a valid Microsoft signature and,
    for the WinPE add-on, match the installed ADK version (first three parts).
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$Fact,
        [string]$InstalledAdkVersion
    )

    $reasons = New-Object System.Collections.Generic.List[string]
    $kind = switch -Regex ($Fact.FileName) {
        '^adkwinpesetup(\s*\(\d+\))?\.exe$' { 'WinPEAddon'; break }
        '^adksetup(\s*\(\d+\))?\.exe$' { 'Adk'; break }
        default { $null }
    }
    if (-not $kind) {
        $reasons.Add('Expected adksetup.exe (ADK) or adkwinpesetup.exe (WinPE add-on) from Microsoft.')
    }
    if ($Fact.SignatureStatus -ne 'Valid') {
        $reasons.Add("The file's digital signature is not valid ($($Fact.SignatureStatus)).")
    }
    elseif ($Fact.SignerSubject -notmatch '(^|,\s*)(CN|O)=Microsoft Corporation(,|$)') {
        $reasons.Add('The file is not signed by Microsoft Corporation.')
    }
    if ($kind -eq 'WinPEAddon') {
        if ([string]::IsNullOrWhiteSpace($InstalledAdkVersion)) {
            $reasons.Add('Install the Windows ADK first; the WinPE add-on must match its version.')
        }
        else {
            $want = ([string]$InstalledAdkVersion).Split('.') | Select-Object -First 3
            $have = ([string]$Fact.FileVersion -replace '\s.*$', '').Split('.') | Select-Object -First 3
            if (($want -join '.') -ne ($have -join '.')) {
                $reasons.Add("This add-on is version $($Fact.FileVersion) but the installed ADK is $InstalledAdkVersion. Download the matching add-on from Microsoft.")
            }
        }
    }
    [pscustomobject][ordered]@{
        Allowed = ($reasons.Count -eq 0)
        Kind = $kind
        Reasons = @($reasons)
    }
}

function Start-ScoutAdkInstaller {
    <# Launches a verified installer interactively: no arguments, no silent switches. #>
    [CmdletBinding(SupportsShouldProcess = $true)]
    param (
        [Parameter(Mandatory)][string]$Path,
        [string]$InstalledAdkVersion
    )

    $fact = Get-ScoutInstallerFact -Path $Path
    $decision = Test-ScoutAdkInstallerFact -Fact $fact -InstalledAdkVersion $InstalledAdkVersion
    if (-not $decision.Allowed) { throw ('Installer refused: ' + ($decision.Reasons -join ' ')) }
    if ($PSCmdlet.ShouldProcess($Path, 'Start Microsoft installer')) {
        Start-Process -FilePath $Path
    }
    $decision
}

Export-ModuleMember -Function @(
    'Get-ScoutBuilderRoots'
    'Invoke-ScoutBuilderInspection'
    'Get-ScoutBuilderDefaultBaseName'
    'Get-ScoutBuilderVersion'
    'Test-ScoutBuilderRequest'
    'Get-ScoutBuilderOutputPath'
    'ConvertTo-ScoutBuildArgumentList'
    'ConvertTo-ScoutProcessArgumentString'
    'Test-ScoutBuilderUsbTarget'
    'Get-ScoutBuilderUsbCandidate'
    'Copy-ScoutIsoToUsb'
    'Get-ScoutBuilderDataRoot'
    'Get-ScoutOptionalBundle'
    'Get-ScoutAdkCandidateRoot'
    'Get-ScoutAdkPrerequisiteStatus'
    'Get-ScoutInstallerFact'
    'Test-ScoutAdkInstallerFact'
    'Start-ScoutAdkInstaller'
)
