#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$imageManagementModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'src/ImageManagement/Recovery.ImageManagement.psd1'
Import-Module $imageManagementModule -ErrorAction Stop
Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'src/Browser/Recovery.Browser.psd1') -ErrorAction Stop
Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) 'src/Wlan/Recovery.Wlan.psd1') -ErrorAction Stop
Import-Module (Join-Path $PSScriptRoot 'Recovery.BuildElevationBroker.psm1') -Force -ErrorAction Stop


function Get-RecoveryBuildProperty {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$InputObject,

        [Parameter(Mandatory)]
        [string]$Name
    )

    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) {
        return $null
    }

    return $property.Value
}


function Test-RecoveryBuildPathWithin {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Path,

        [Parameter(Mandatory)]
        [string]$Directory
    )

    $resolvedPath = [System.IO.Path]::GetFullPath($Path)
    $resolvedDirectory = [System.IO.Path]::GetFullPath($Directory).TrimEnd(
        [System.IO.Path]::DirectorySeparatorChar,
        [System.IO.Path]::AltDirectorySeparatorChar
    )

    return $resolvedPath.StartsWith(
        $resolvedDirectory + [System.IO.Path]::DirectorySeparatorChar,
        [StringComparison]::OrdinalIgnoreCase
    )
}


function Test-RecoveryImageBuildWindows {
    [CmdletBinding()]
    param()

    return $env:OS -eq 'Windows_NT'
}


function Get-RecoveryBuildFileHash {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$LiteralPath
    )

    $stream = $null
    $algorithm = $null
    try {
        $stream = [System.IO.File]::OpenRead($LiteralPath)
        $algorithm = [Security.Cryptography.SHA256]::Create()
        $bytes = $algorithm.ComputeHash($stream)
        return ([BitConverter]::ToString($bytes)).Replace('-', '').ToLowerInvariant()
    }
    finally {
        if ($algorithm) {
            $algorithm.Dispose()
        }
        if ($stream) {
            $stream.Dispose()
        }
    }
}


function Get-RecoveryBuildSourceMetadata {
    <#
    .SYNOPSIS
    Reads WIM index metadata through the WinPE elevation broker.

    .DESCRIPTION
    Plain Get-WindowsImage requires an elevated session on Windows, which is
    exactly what the broker exists to avoid. See broker/README.md.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$ImagePath
    )

    return Get-RecoveryBrokerWimMetadata -ImagePath $ImagePath
}


function New-RecoveryStartnetContent {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$PayloadRelativePath
    )

    $runtimePath = $PayloadRelativePath.TrimStart('\', '/') -replace '/', '\'
    $launcher = '%SystemDrive%\{0}\launcher\Start-Recovery.ps1' -f $runtimePath

    return @(
        '@echo off'
        'wpeinit'
        'set "PATH=%SystemRoot%\System32\WindowsPowerShell\v1.0;%SystemRoot%\System32;%PATH%"'
        'set "PATHEXT=.COM;.EXE;.BAT;.CMD"'
        '"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoExit -NoLogo -NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $launcher
        ''
    ) -join "`r`n"
}


function Set-RecoveryMountedStartnet {
    <#
    .SYNOPSIS
    Writes the mounted image's startnet.cmd through the WinPE elevation broker.

    .DESCRIPTION
    The mounted startnet.cmd is a pre-existing WIM-projected file, so writing
    it (unlike the brand-new payload directories copied earlier) needs the
    broker's dedicated Set-RecoveryStartnet operation and its ACL repair
    fallback; see broker/README.md. Its content is fixed to the
    'RecoveryPlatform' payload path, so this refuses any other planned path
    rather than silently writing mismatched content.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$Plan,

        [Parameter(Mandatory)]
        [string]$ExpectedContent
    )

    if ($Plan.PayloadRelativePath -ne 'RecoveryPlatform') {
        throw "The WinPE elevation broker can only write the fixed startnet.cmd for PayloadRelativePath 'RecoveryPlatform'; the plan specifies '$($Plan.PayloadRelativePath)'."
    }

    [void] (Invoke-RecoveryElevationBrokerOperation `
            -Operation 'Set-RecoveryStartnet' `
            -MountPath $Plan.MountPath `
            -TimeoutSeconds 300)

    $actualContent = [System.IO.File]::ReadAllText($Plan.StartnetPath, [Text.Encoding]::ASCII)
    if ($actualContent -cne $ExpectedContent) {
        throw "Mounted image startup script does not match the planned content after the broker write: $($Plan.StartnetPath)"
    }
}


function New-RecoveryBuildWorkspace {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$Plan
    )

    $markerPath = Join-Path $Plan.WorkRoot '.recovery-build.marker'
    [void] [System.IO.Directory]::CreateDirectory($Plan.WorkRoot)
    try {
        [System.IO.File]::WriteAllText(
            $markerPath,
            ([string]$Plan.PlanId),
            (New-Object System.Text.UTF8Encoding($false))
        )
        [void] [System.IO.Directory]::CreateDirectory(
            [System.IO.Path]::GetDirectoryName($Plan.StagedWim)
        )
        [void] [System.IO.Directory]::CreateDirectory($Plan.MountPath)
    }
    catch {
        if ([System.IO.File]::Exists($markerPath)) {
            [System.IO.Directory]::Delete($Plan.WorkRoot, $true)
        }
        throw
    }
}


function Remove-RecoveryBuildWorkspace {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$Plan
    )

    $markerPath = Join-Path $Plan.WorkRoot '.recovery-build.marker'
    if (-not [System.IO.File]::Exists($markerPath)) {
        throw "Refusing to remove unmarked build workspace: $($Plan.WorkRoot)"
    }

    $marker = [System.IO.File]::ReadAllText($markerPath).Trim()
    if ($marker -ne [string]$Plan.PlanId) {
        throw "Refusing to remove a workspace owned by another plan: $($Plan.WorkRoot)"
    }

    [System.IO.Directory]::Delete($Plan.WorkRoot, $true)
}


function Copy-RecoveryBuildFile {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Source,

        [Parameter(Mandatory)]
        [string]$Destination,

        [switch]$Overwrite
    )

    $parent = [System.IO.Path]::GetDirectoryName($Destination)
    if (-not [System.IO.Directory]::Exists($parent)) {
        [void] [System.IO.Directory]::CreateDirectory($parent)
    }

    [System.IO.File]::Copy($Source, $Destination, [bool]$Overwrite)
}


function Copy-RecoveryBuildDirectory {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Source,

        [Parameter(Mandatory)]
        [string]$Destination
    )

    if ([System.IO.Directory]::Exists($Destination)) {
        throw "Payload destination already exists in the staged image: $Destination"
    }

    [void] [System.IO.Directory]::CreateDirectory($Destination)
    Get-ChildItem -LiteralPath $Source -Force -ErrorAction Stop |
        Copy-Item -Destination $Destination -Recurse -Force -ErrorAction Stop
}


function New-RecoveryIsoStaging {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$Plan,

        [Parameter(Mandatory)]
        [object]$AdkEnvironment
    )

    foreach ($name in @(
            'AdkRoot',
            'Architecture',
            'ArchitectureRoot',
            'MakeWinPEMediaPath'
        )) {
        $value = [string](Get-RecoveryBuildProperty `
                -InputObject $AdkEnvironment `
                -Name $name)
        if ([string]::IsNullOrWhiteSpace($value)) {
            throw "ISO generation requires ADK environment property '$name'."
        }
    }

    $mediaTemplate = Join-Path $AdkEnvironment.ArchitectureRoot 'Media'
    $oscdImgRoot = Join-Path `
        (Join-Path `
            (Join-Path $AdkEnvironment.AdkRoot 'Deployment Tools') `
            $AdkEnvironment.Architecture) `
        'Oscdimg'
    foreach ($requiredPath in @(
            $mediaTemplate,
            $oscdImgRoot,
            $AdkEnvironment.MakeWinPEMediaPath
        )) {
        if (-not (Test-Path -LiteralPath $requiredPath)) {
            throw "ISO generation prerequisite was not found: $requiredPath"
        }
    }

    $isoRoot = Join-Path $Plan.WorkRoot 'iso'
    $mediaRoot = Join-Path $isoRoot 'media'
    $bootBinsRoot = Join-Path $isoRoot 'bootbins'
    $candidateIso = Join-Path $isoRoot 'candidate.iso'
    Copy-RecoveryBuildDirectory `
        -Source $mediaTemplate `
        -Destination $mediaRoot
    [void][IO.Directory]::CreateDirectory((Join-Path $mediaRoot 'sources'))
    [void][IO.Directory]::CreateDirectory($bootBinsRoot)

    $bootFiles = @(
        [pscustomobject]@{
            Source = Join-Path $Plan.MountPath 'Windows\Boot\EFI\bootmgfw.efi'
            Name = 'bootmgfw.efi'
        }
        [pscustomobject]@{
            Source = Join-Path $Plan.MountPath 'Windows\Boot\EFI_EX\bootmgfw_EX.efi'
            Name = 'bootmgfw_EX.efi'
        }
    )
    foreach ($name in @(
            'efisys.bin',
            'efisys_noprompt.bin',
            'efisys_EX.bin',
            'efisys_noprompt_EX.bin',
            'etfsboot.com'
        )) {
        $bootFiles += [pscustomobject]@{
            Source = Join-Path $oscdImgRoot $name
            Name = $name
        }
    }
    foreach ($file in $bootFiles) {
        if (-not (Test-Path -LiteralPath $file.Source -PathType Leaf)) {
            throw "ISO boot prerequisite was not found: $($file.Source)"
        }
        Copy-RecoveryBuildFile `
            -Source $file.Source `
            -Destination (Join-Path $bootBinsRoot $file.Name)
    }

    return [pscustomobject]@{
        Root = $isoRoot
        MediaRoot = $mediaRoot
        BootBinsRoot = $bootBinsRoot
        CandidateIso = $candidateIso
        MakeWinPEMediaPath = [string]$AdkEnvironment.MakeWinPEMediaPath
        OscdImgRoot = $oscdImgRoot
    }
}


function Invoke-RecoveryMakeWinPEMedia {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$IsoStaging
    )

    $previousOscdImgRoot = $env:OSCDImgRoot
    $previousPath = $env:Path
    $previousErrorPreference = $ErrorActionPreference
    try {
        $env:OSCDImgRoot = $IsoStaging.OscdImgRoot
        $env:Path = $IsoStaging.OscdImgRoot + `
            [IO.Path]::PathSeparator + $previousPath
        # Oscdimg writes ordinary percentage progress to stderr. Windows
        # PowerShell converts redirected stderr to ErrorRecords; use the
        # native exit code to distinguish progress from a failed ISO build.
        $ErrorActionPreference = 'Continue'
        & $IsoStaging.MakeWinPEMediaPath `
            /ISO `
            $IsoStaging.Root `
            $IsoStaging.CandidateIso 2>&1 | ForEach-Object { Write-Host ([string]$_) }
        $nativeExitCode = $LASTEXITCODE
        $ErrorActionPreference = $previousErrorPreference
        if ($nativeExitCode -ne 0) {
            throw "MakeWinPEMedia failed with exit code $nativeExitCode."
        }
    }
    finally {
        $ErrorActionPreference = $previousErrorPreference
        $env:OSCDImgRoot = $previousOscdImgRoot
        $env:Path = $previousPath
    }

    if (-not (Test-Path -LiteralPath $IsoStaging.CandidateIso -PathType Leaf)) {
        throw 'MakeWinPEMedia did not create the planned candidate ISO.'
    }
    if ((Get-Item -LiteralPath $IsoStaging.CandidateIso).Length -le 0) {
        throw 'MakeWinPEMedia created an empty candidate ISO.'
    }
}


function Write-RecoveryBuildTextFile {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$LiteralPath,

        [Parameter(Mandatory)]
        [string]$Content,

        [Parameter(Mandatory)]
        [System.Text.Encoding]$Encoding
    )

    $parent = [System.IO.Path]::GetDirectoryName($LiteralPath)
    if (-not [System.IO.Directory]::Exists($parent)) {
        [void] [System.IO.Directory]::CreateDirectory($parent)
    }

    [System.IO.File]::WriteAllText($LiteralPath, $Content, $Encoding)
}


function Assert-RecoveryMountedImageContent {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$Plan,

        [Parameter(Mandatory)]
        [string]$ExpectedStartnetContent
    )

    $launcherPath = Join-Path `
        (Join-Path $Plan.MountedPayloadPath 'launcher') `
        'Start-Recovery.ps1'
    if (-not (Test-Path -LiteralPath $launcherPath -PathType Leaf)) {
        throw "Mounted image is missing the recovery launcher: $launcherPath"
    }

    foreach ($modulePath in @($Plan.ModulePayloads)) {
        $moduleName = [System.IO.Path]::GetFileName($modulePath)
        $mountedModulePath = Join-Path `
            (Join-Path $Plan.MountedPayloadPath 'src') `
            $moduleName
        if (-not (Test-Path -LiteralPath $mountedModulePath -PathType Container)) {
            throw "Mounted image is missing a planned module: $mountedModulePath"
        }
    }

    foreach ($payloadFile in @($Plan.PayloadFiles)) {
        $nativeRelativePath = $payloadFile.RelativePath -replace '/', `
            [System.IO.Path]::DirectorySeparatorChar
        $mountedFile = Join-Path $Plan.MountedPayloadPath $nativeRelativePath
        if (-not (Test-Path -LiteralPath $mountedFile -PathType Leaf)) {
            throw "Mounted image is missing a planned payload file: $mountedFile"
        }
        if ((Get-RecoveryBuildFileHash -LiteralPath $mountedFile) -ne
                $payloadFile.Sha256) {
            throw "Mounted payload SHA-256 mismatch: $mountedFile"
        }
    }

    if (-not (Test-Path `
            -LiteralPath $Plan.RuntimeBuildIdentityPath `
            -PathType Leaf)) {
        throw "Mounted image is missing runtime build provenance: $($Plan.RuntimeBuildIdentityPath)"
    }

    if (-not (Test-Path -LiteralPath $Plan.StartnetPath -PathType Leaf)) {
        throw "Mounted image is missing its startup script: $($Plan.StartnetPath)"
    }

    $actualStartnetContent = [System.IO.File]::ReadAllText(
        $Plan.StartnetPath,
        [Text.Encoding]::ASCII
    )
    if ($actualStartnetContent -cne $ExpectedStartnetContent) {
        throw "Mounted image startup script does not match the planned content: $($Plan.StartnetPath)"
    }

    if ($null -ne $Plan.BuildProfile) {
        $powerShellRoot = Join-Path `
            (Join-Path (Join-Path $Plan.MountPath 'Windows') 'System32') `
            'WindowsPowerShell\v1.0'
        $requiredRuntimeFiles = @(
            (Join-Path $powerShellRoot 'powershell.exe')
            (Join-Path $powerShellRoot 'Modules\Storage\Storage.psd1')
            (Join-Path $powerShellRoot 'Modules\Dism\Dism.psd1')
        )
        foreach ($requiredRuntimeFile in $requiredRuntimeFiles) {
            if (-not (Test-Path -LiteralPath $requiredRuntimeFile -PathType Leaf)) {
                throw "Mounted image is missing mandatory PowerShell runtime content: $requiredRuntimeFile"
            }
        }
    }
}


function Invoke-RecoveryMountStagedImage {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$Plan
    )

    Write-Host "[INFO] Mounting via WinPE elevation broker: $($Plan.StagedWim) (index $($Plan.ImageIndex)) -> $($Plan.MountPath)" -ForegroundColor DarkGray

    $mountTimer = [Diagnostics.Stopwatch]::StartNew()
    $mountResult = Invoke-RecoveryElevationBrokerOperation `
        -Operation 'Mount-Wim' `
        -ImagePath $Plan.StagedWim `
        -MountPath $Plan.MountPath `
        -Index $Plan.ImageIndex `
        -TimeoutSeconds 3600
    $mountTimer.Stop()
    Write-Host "[OK] Mount completed in $($mountTimer.Elapsed)." -ForegroundColor DarkGray
    return $mountResult
}


function Invoke-RecoveryDismountStagedImage {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$MountPath,

        [switch]$Save
    )

    $operation = if ($Save) { 'Dismount-Wim-Save' } else { 'Dismount-Wim-Discard' }
    [void] (Invoke-RecoveryElevationBrokerOperation `
            -Operation $operation `
            -MountPath $MountPath `
            -TimeoutSeconds 3600)
}


function Wait-RecoveryMountedImageServicingReady {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$MountPath,

        [string]$StagedWim,

        [ValidateRange(1, 10)]
        [int]$MaximumAttempts = 5,

        [ValidateRange(0, 10)]
        [int]$RetryDelaySeconds = 2
    )

    if (-not (Test-Path -LiteralPath (Join-Path $MountPath 'Windows') -PathType Container) -or
        -not (Test-Path -LiteralPath (Join-Path $MountPath 'Windows\System32') -PathType Container)) {
        throw "Mounted image path is invalid for DISM servicing: [$MountPath]. Expected Windows and Windows\System32 directories."
    }

    $lastError = $null
    for ($attempt = 1; $attempt -le $MaximumAttempts; $attempt++) {
        Write-Host "[INFO] DISM servicing readiness attempt $attempt of $MaximumAttempts" -ForegroundColor DarkGray
        try {
            [void] (Invoke-RecoveryElevationBrokerOperation `
                    -Operation 'Get-Packages' `
                    -MountPath $MountPath `
                    -TimeoutSeconds 300)
            return
        }
        catch {
            $lastError = $_
            if ($attempt -lt $MaximumAttempts -and $RetryDelaySeconds -gt 0) {
                Start-Sleep -Seconds $RetryDelaySeconds
            }
        }
    }

    throw "The mounted image did not become ready for DISM servicing after $MaximumAttempts attempts. $($lastError.Exception.Message)"
}


function Invoke-RecoveryAddOptionalComponent {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$MountPath,

        [Parameter(Mandatory)]
        [string]$PackagePath,

        [string]$ExpectedPackageIdentity
    )

    try {
        [void] (Invoke-RecoveryElevationBrokerOperation `
                -Operation 'Add-Package' `
                -MountPath $MountPath `
                -PackagePath @($PackagePath) `
                -TimeoutSeconds 1800)
    }
    catch {
        $addError = $_
        if ([string]::IsNullOrWhiteSpace($ExpectedPackageIdentity)) {
            throw $addError
        }
        try {
            $installed = @(Get-RecoveryInstalledOptionalComponents -MountPath $MountPath |
                Where-Object { [string]$_.PackageName -eq $ExpectedPackageIdentity })
        }
        catch {
            throw $addError
        }
        if ($installed.Count -eq 0) { throw $addError }
        Write-Warning "Optional component is already installed; continuing: $ExpectedPackageIdentity"
    }
}


function Move-RecoveryBuildFileAtomic {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Source,

        [Parameter(Mandatory)]
        [string]$Destination,

        [switch]$Replace
    )

    if ($Replace) {
        $destinationDirectory = [System.IO.Path]::GetDirectoryName($Destination)
        $backup = Join-Path $destinationDirectory (
            '.{0}.{1}.replaced' -f `
                [System.IO.Path]::GetFileName($Destination), `
                [Guid]::NewGuid().ToString('N')
        )
        $replaced = $false
        try {
            # Windows PowerShell 5.1 targets .NET Framework, whose File.Replace
            # implementation requires a non-empty backup path.
            [System.IO.File]::Replace($Source, $Destination, $backup)
            $replaced = $true
        }
        finally {
            if ($replaced -and (Test-Path -LiteralPath $backup -PathType Leaf)) {
                Remove-Item -LiteralPath $backup -Force
            }
        }
        return
    }

    [System.IO.File]::Move($Source, $Destination)
}


function Write-RecoveryRuntimeBuildIdentity {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$Plan,

        [Parameter(Mandatory)]
        [string]$BuildTimestampUtc
    )

    $selectedImages = @($Plan.SourceWim.Images | Where-Object {
            $_.ImageIndex -eq $Plan.ImageIndex
        })
    $selectedImage = if ($selectedImages.Count -eq 1) {
        $selectedImages[0]
    }
    else { $null }
    $identity = [ordered]@{
        SchemaId = 'winpe-recovery.runtime-build'
        SchemaVersion = '1.1'
        PlatformVersion = $Plan.BuildIdentity.PlatformVersion
        GitCommit = $Plan.BuildIdentity.GitCommit
        SourceTreeDirty = $Plan.BuildIdentity.SourceTreeDirty
        SourceTreeStatus = $Plan.BuildIdentity.SourceTreeStatus
        BuildTimestampUtc = $BuildTimestampUtc
        BuildProfile = $(if ($null -eq $Plan.BuildProfile) { $null } else {
                [ordered]@{
                    Id = $Plan.BuildProfile.Id
                    Version = $Plan.BuildProfile.ProfileVersion
                    SchemaVersion = $Plan.BuildProfile.SchemaVersion
                }
            })
        Architecture = $(if ($null -eq $Plan.BuildProfile) { $null } else {
                $Plan.BuildProfile.Architecture
            })
        AdkVersion = $(if ($null -eq $Plan.BuildProfile) { $null } else {
                $Plan.BuildProfile.AdkVersion
            })
        WinPEVersion = $(if ($null -eq $selectedImage) { $null } else {
                [string]$selectedImage.Version
            })
        Language = $(if ($null -eq $Plan.BuildProfile) { $null } else {
                $Plan.BuildProfile.Language
            })
        RequiredComponents = @($Plan.OptionalComponents | Where-Object {
                $_.IsProfileComponent
            } | ForEach-Object {
                [ordered]@{
                    Name = $_.ProfileName
                    PackageIdentity = $_.ResolvedPackageIdentity
                    Sha256 = $_.Sha256
                }
            })
        RuntimePayload = @($Plan.PayloadFiles | ForEach-Object {
                [ordered]@{
                    RelativePath = $_.RelativePath
                    Sha256 = $_.Sha256
                }
            })
        Plugins = @()
    }
    Write-RecoveryBuildTextFile `
        -LiteralPath $Plan.RuntimeBuildIdentityPath `
        -Content ($identity | ConvertTo-Json -Depth 4) `
        -Encoding (New-Object System.Text.UTF8Encoding($false))
}


function Publish-RecoveryBuildFile {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Source,

        [Parameter(Mandatory)]
        [string]$Destination,

        [Parameter(Mandatory)]
        [string]$ExpectedSha256,

        [switch]$AllowReplacement
    )

    $destinationExists = Test-Path -LiteralPath $Destination -PathType Leaf
    if ($destinationExists -and -not $AllowReplacement) {
        throw "Publication target already exists: $Destination"
    }
    $directory = [System.IO.Path]::GetDirectoryName($Destination)
    $temporary = Join-Path $directory (
        '.{0}.{1}.publishing' -f `
            [System.IO.Path]::GetFileName($Destination), `
            [Guid]::NewGuid().ToString('N')
    )
    try {
        Copy-RecoveryBuildFile -Source $Source -Destination $temporary
        $actualHash = Get-RecoveryBuildFileHash -LiteralPath $temporary
        if ($actualHash -ne $ExpectedSha256) {
            throw 'Publication copy SHA-256 does not match the staged artifact.'
        }
        Move-RecoveryBuildFileAtomic `
            -Source $temporary `
            -Destination $Destination `
            -Replace:$destinationExists
    }
    finally {
        if (Test-Path -LiteralPath $temporary -PathType Leaf) {
            Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue
        }
    }
}


function Publish-RecoveryBuildTextFile {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$LiteralPath,

        [Parameter(Mandatory)]
        [string]$Content,

        [Parameter(Mandatory)]
        [System.Text.Encoding]$Encoding,

        [switch]$AllowReplacement
    )

    $exists = Test-Path -LiteralPath $LiteralPath -PathType Leaf
    if ($exists -and -not $AllowReplacement) {
        throw "Publication target already exists: $LiteralPath"
    }
    $directory = [System.IO.Path]::GetDirectoryName($LiteralPath)
    $temporary = Join-Path $directory (
        '.{0}.{1}.publishing' -f `
            [System.IO.Path]::GetFileName($LiteralPath), `
            [Guid]::NewGuid().ToString('N')
    )
    try {
        Write-RecoveryBuildTextFile `
            -LiteralPath $temporary `
            -Content $Content `
            -Encoding $Encoding
        Move-RecoveryBuildFileAtomic `
            -Source $temporary `
            -Destination $LiteralPath `
            -Replace:$exists
    }
    finally {
        if (Test-Path -LiteralPath $temporary -PathType Leaf) {
            Remove-Item -LiteralPath $temporary -Force -ErrorAction SilentlyContinue
        }
    }
}


function Get-RecoveryOptionalComponentMetadata {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$PackagePath
    )

    $result = Invoke-RecoveryElevationBrokerOperation `
        -Operation 'Get-PackageInfo' `
        -PackagePath @($PackagePath) `
        -TimeoutSeconds 300
    return ConvertFrom-RecoveryDismPackageInfo -DismOutput @($result.Output)
}


function Assert-RecoveryProfileOptionalComponents {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$Plan
    )

    if ($null -eq $Plan.BuildProfile) {
        return
    }

    $neutralVersions = @{}
    foreach ($component in @($Plan.OptionalComponents | Where-Object {
                $_.IsProfileComponent
            })) {
        $metadata = @(
            Get-RecoveryOptionalComponentMetadata `
                -PackagePath $component.StagedPath
        )
        if ($metadata.Count -ne 1) {
            throw "Expected one DISM package identity for '$($component.ProfileName)'; found $($metadata.Count)."
        }

        $packageName = [string](Get-RecoveryBuildProperty `
            -InputObject $metadata[0] `
            -Name 'PackageName')
        $identity = @($packageName -split '~')
        if ($identity.Count -lt 5) {
            throw "DISM returned an invalid package identity for '$($component.ProfileName)': $packageName"
        }
        if ($packageName -notlike $component.PackageNamePattern) {
            throw "Package identity '$packageName' does not match profile component '$($component.ProfileName)'."
        }

        $actualArchitecture = $identity[2].ToLowerInvariant()
        if ($actualArchitecture -eq 'x64') {
            $actualArchitecture = 'amd64'
        }
        if ($actualArchitecture -ne $component.ExpectedArchitecture) {
            throw "Package '$($component.ProfileName)' architecture '$actualArchitecture' does not match '$($component.ExpectedArchitecture)'."
        }

        $actualLanguage = [string]$identity[3]
        if (-not $actualLanguage.Equals(
                [string]$component.ExpectedLanguage,
                [StringComparison]::OrdinalIgnoreCase
            )) {
            throw "Package '$($component.ProfileName)' language '$actualLanguage' does not match '$($component.ExpectedLanguage)'."
        }

        $actualVersion = [string]$identity[4]
        if (-not $actualVersion.StartsWith(
                $component.ExpectedVersionPrefix,
                [StringComparison]::OrdinalIgnoreCase
            )) {
            throw "Package '$($component.ProfileName)' version '$actualVersion' does not match '$($component.ExpectedVersionPrefix)'."
        }

        $versionKey = [string]$component.PackageNamePattern
        if ([string]::IsNullOrWhiteSpace($component.ExpectedLanguage)) {
            $neutralVersions[$versionKey] = $actualVersion
        }
        elseif (-not $neutralVersions.ContainsKey($versionKey)) {
            throw "Language package '$($component.ProfileName)' precedes its neutral package."
        }
        elseif ($neutralVersions[$versionKey] -ne $actualVersion) {
            throw "Language package '$($component.ProfileName)' does not match its neutral package version."
        }

        $component | Add-Member `
            -NotePropertyName ResolvedPackageIdentity `
            -NotePropertyValue $packageName `
            -Force
        $component | Add-Member `
            -NotePropertyName ResolvedPackageVersion `
            -NotePropertyValue $actualVersion `
            -Force
    }
}


function Get-RecoveryInstalledOptionalComponents {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$MountPath
    )

    $result = Invoke-RecoveryElevationBrokerOperation `
        -Operation 'Get-Packages' `
        -MountPath $MountPath `
        -TimeoutSeconds 300
    return ConvertFrom-RecoveryDismPackageTable -DismOutput @($result.Output)
}


function Assert-RecoveryMountedOptionalComponents {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$Plan
    )

    if ($null -eq $Plan.BuildProfile) {
        return
    }

    $installedPackages = @(Get-RecoveryInstalledOptionalComponents `
            -MountPath $Plan.MountPath)
    foreach ($component in @($Plan.OptionalComponents | Where-Object {
                $_.IsProfileComponent
            })) {
        $expectedIdentity = [string](Get-RecoveryBuildProperty `
            -InputObject $component `
            -Name 'ResolvedPackageIdentity')
        if ([string]::IsNullOrWhiteSpace($expectedIdentity)) {
            throw "Required package '$($component.ProfileName)' was not identity-validated before servicing."
        }
        $matches = @($installedPackages | Where-Object {
                $candidateName = [string](Get-RecoveryBuildProperty `
                    -InputObject $_ `
                    -Name 'PackageName')
                $candidateState = [string](Get-RecoveryBuildProperty `
                    -InputObject $_ `
                    -Name 'PackageState')
                $candidateName.Equals(
                    $expectedIdentity,
                    [StringComparison]::OrdinalIgnoreCase
                ) -and $candidateState -eq 'Installed'
            })
        if ($matches.Count -ne 1) {
            throw "Required package '$($component.ProfileName)' is not installed in the mounted image: $expectedIdentity"
        }
    }
}


function Write-RecoveryBuildProvenance {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$Plan,

        [Parameter(Mandatory)]
        [string]$OutputSha256,

        [switch]$AllowReplacement,

        [Parameter(Mandatory)]
        [string]$BuildTimestampUtc
    )

    $selectedImages = @($Plan.SourceWim.Images | Where-Object {
            $_.ImageIndex -eq $Plan.ImageIndex
        })
    $selectedImage = if ($selectedImages.Count -gt 0) {
        $selectedImages[0]
    }
    else {
        $null
    }
    $manifest = [ordered]@{
        SchemaId = 'winpe-recovery.build-provenance'
        SchemaVersion = '1.3'
        PlanId = [string]$Plan.PlanId
        BuiltAtUtc = $BuildTimestampUtc
        PlatformVersion = $Plan.BuildIdentity.PlatformVersion
        GitCommit = $Plan.BuildIdentity.GitCommit
        SourceTreeDirty = $Plan.BuildIdentity.SourceTreeDirty
        SourceTreeStatus = $Plan.BuildIdentity.SourceTreeStatus
        Architecture = $(if ($null -ne $Plan.BuildProfile) {
                $Plan.BuildProfile.Architecture
            }
            elseif ($null -ne $selectedImage) {
                $selectedImage.Architecture
            }
            else {
                $null
            })
        AdkVersion = $(if ($null -eq $Plan.BuildProfile) {
                $null
            }
            else {
                $Plan.BuildProfile.AdkVersion
            })
        WinPEVersion = $(if ($null -eq $selectedImage) {
                $null
            }
            else {
                [string]$selectedImage.Version
            })
        SourceWim = [ordered]@{
            Path = $Plan.SourceWim.Path
            Sha256 = $Plan.SourceWim.Sha256
        }
        ImageIndex = $Plan.ImageIndex
        PayloadRelativePath = $Plan.PayloadRelativePath
        BuildProfile = $(if ($null -eq $Plan.BuildProfile) {
                $null
            }
            else {
                [ordered]@{
                    Id = $Plan.BuildProfile.Id
                    Version = $Plan.BuildProfile.ProfileVersion
                    SchemaVersion = $Plan.BuildProfile.SchemaVersion
                    ProfileSha256 = $Plan.BuildProfile.ProfileSha256
                    Architecture = $Plan.BuildProfile.Architecture
                    AdkVersion = $Plan.BuildProfile.AdkVersion
                    ImageVersionPrefix = $Plan.BuildProfile.ImageVersionPrefix
                    Language = $Plan.BuildProfile.Language
                }
            })
        Modules = @($Plan.ModulePayloads | ForEach-Object {
                [System.IO.Path]::GetFileName($_)
            })
        RuntimePayload = @($Plan.PayloadFiles | ForEach-Object {
                [ordered]@{
                    RelativePath = $_.RelativePath
                    SizeBytes = $_.SizeBytes
                    Sha256 = $_.Sha256
                }
            })
        OptionalComponents = @($Plan.OptionalComponents)
        RequiredComponents = @($Plan.OptionalComponents | Where-Object {
                $_.IsProfileComponent
            } | ForEach-Object {
                [ordered]@{
                    Name = $_.ProfileName
                    PackageIdentity = $_.ResolvedPackageIdentity
                    Version = $_.ResolvedPackageVersion
                    Sha256 = $_.Sha256
                }
            })
        Plugins = @()
        OutputWim = [ordered]@{
            Path = $Plan.OutputWim
            Sha256 = $OutputSha256
        }
    }

    Publish-RecoveryBuildTextFile `
        -LiteralPath $Plan.ProvenancePath `
        -Content ($manifest | ConvertTo-Json -Depth 8) `
        -Encoding (New-Object System.Text.UTF8Encoding($false)) `
        -AllowReplacement:$AllowReplacement
}


function Assert-RecoveryImageBuildPlan {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$Plan
    )

    $requiredProperties = @(
        'SchemaId'
        'SchemaVersion'
        'PlanId'
        'IsReadOnlyPlan'
        'RequiresConfirmation'
        'SourceWim'
        'SourceMustRemainUnchanged'
        'ImageIndex'
        'ImageIndexValidated'
        'PlatformRoot'
        'LauncherPayload'
        'ModulePayloads'
        'PayloadRelativePath'
        'MountedPayloadPath'
        'StartnetPath'
        'RuntimeBuildIdentityPath'
        'PayloadFiles'
        'BuildIdentity'
        'BuildProfile'
        'OptionalComponents'
        'WorkRoot'
        'StagedWim'
        'MountPath'
        'OutputWim'
        'OutputIso'
        'ProvenancePath'
        'ChecksumPath'
        'PlannedMutations'
    )
    foreach ($name in $requiredProperties) {
        if ($null -eq $Plan.PSObject.Properties[$name]) {
            throw "Build plan is missing required property '$name'."
        }
    }

    if (-not $Plan.IsReadOnlyPlan -or
            -not $Plan.RequiresConfirmation -or
            -not $Plan.SourceMustRemainUnchanged) {
        throw 'Build plan does not contain the required source-safety contract.'
    }
    $sourcePath = [string](Get-RecoveryBuildProperty `
        -InputObject $Plan.SourceWim `
        -Name 'Path')
    $sourceHash = [string](Get-RecoveryBuildProperty `
        -InputObject $Plan.SourceWim `
        -Name 'Sha256')
    if ([string]::IsNullOrWhiteSpace($sourcePath) -or
            [string]::IsNullOrWhiteSpace($sourceHash)) {
        throw 'Build plan source path and SHA-256 are required.'
    }

    $workRoot = [System.IO.Path]::GetFullPath([string]$Plan.WorkRoot)
    if ($workRoot -eq [System.IO.Path]::GetPathRoot($workRoot)) {
        throw "Build working root must not be a filesystem root: $workRoot"
    }
    if (-not (Test-RecoveryBuildPathWithin `
                -Path $Plan.StagedWim `
                -Directory $workRoot)) {
        throw 'Staged WIM must remain beneath the marked working root.'
    }
    if (-not (Test-RecoveryBuildPathWithin `
                -Path $Plan.MountPath `
                -Directory $workRoot)) {
        throw 'Mount path must remain beneath the marked working root.'
    }
    if (-not (Test-RecoveryBuildPathWithin `
                -Path $Plan.MountedPayloadPath `
                -Directory $Plan.MountPath)) {
        throw 'Mounted payload path must remain beneath the image mount.'
    }
    if (-not (Test-RecoveryBuildPathWithin `
                -Path $Plan.StartnetPath `
                -Directory $Plan.MountPath)) {
        throw 'Startup path must remain beneath the image mount.'
    }
    if (Test-RecoveryBuildPathWithin `
            -Path $sourcePath `
            -Directory $workRoot) {
        throw 'Source WIM must remain outside the working root.'
    }
    foreach ($outputPath in @(
            $Plan.OutputWim,
            $Plan.ProvenancePath,
            $Plan.ChecksumPath
        )) {
        if (Test-RecoveryBuildPathWithin `
                -Path $outputPath `
                -Directory $workRoot) {
            throw "Build output must remain outside the removable working root: $outputPath"
        }
    }
    if ($sourcePath.Equals(
            [string]$Plan.OutputWim,
            [StringComparison]::OrdinalIgnoreCase
        )) {
        throw 'Output WIM must not overwrite the source WIM.'
    }
    if ($sourcePath.Equals(
            [string]$Plan.ProvenancePath,
            [StringComparison]::OrdinalIgnoreCase
        )) {
        throw 'Provenance output must not overwrite the source WIM.'
    }
    if ([string]$Plan.StagedWim -eq [string]$Plan.OutputWim) {
        throw 'Staged and output WIM paths must be distinct.'
    }

    if ([string]$Plan.PayloadRelativePath -notmatch `
            '^[A-Za-z0-9._-]+(?:\\[A-Za-z0-9._-]+)*$') {
        throw 'PayloadRelativePath is unsafe for the generated startup command.'
    }

    $moduleRoot = Join-Path $Plan.PlatformRoot 'src'
    if (-not (Test-RecoveryBuildPathWithin `
                -Path $Plan.LauncherPayload `
                -Directory $Plan.PlatformRoot)) {
        throw 'Launcher payload is outside the platform root.'
    }
    foreach ($modulePath in @($Plan.ModulePayloads)) {
        if (-not (Test-RecoveryBuildPathWithin `
                    -Path $modulePath `
                    -Directory $moduleRoot)) {
            throw "Module payload is outside the platform module root: $modulePath"
        }
    }
    foreach ($component in @($Plan.OptionalComponents)) {
        if ($null -eq $component.PSObject.Properties['Path'] -or
                $null -eq $component.PSObject.Properties['StagedPath'] -or
                $null -eq $component.PSObject.Properties['Sha256']) {
            throw 'Optional-component plan data is incomplete.'
        }
        if (-not (Test-RecoveryBuildPathWithin `
                    -Path $component.StagedPath `
                    -Directory $workRoot)) {
            throw "Staged optional component is outside the working root: $($component.StagedPath)"
        }
        if ($component.IsProfileComponent -and
                ($null -eq $component.PSObject.Properties['ProfileName'] -or
                    $null -eq $component.PSObject.Properties['PackageNamePattern'] -or
                    $null -eq $component.PSObject.Properties['ExpectedArchitecture'] -or
                    $null -eq $component.PSObject.Properties['ExpectedLanguage'] -or
                    $null -eq $component.PSObject.Properties['ExpectedVersionPrefix'])) {
            throw 'Profile optional-component plan data is incomplete.'
        }
    }

    if ($Plan.SchemaId -ne 'winpe-recovery.build-plan' -or
            $Plan.SchemaVersion -ne '1.0') {
        throw 'Build plan schema is unsupported.'
    }
    foreach ($payloadFile in @($Plan.PayloadFiles)) {
        if (-not (Test-Path -LiteralPath $payloadFile.SourcePath -PathType Leaf)) {
            throw "Planned runtime payload file is missing: $($payloadFile.SourcePath)"
        }
        if ((Get-RecoveryBuildFileHash -LiteralPath $payloadFile.SourcePath) -ne
                $payloadFile.Sha256) {
            throw "Runtime payload SHA-256 changed: $($payloadFile.SourcePath)"
        }
    }
}


function Assert-RecoveryPowerShellBaselinePlan {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$Plan
    )

    if ($null -eq $Plan.BuildProfile) {
        throw 'A supported build profile with the mandatory PowerShell baseline is required.'
    }
    $requiredBaseNames = @(
        'WinPE-WMI'
        'WinPE-NetFX'
        'WinPE-Scripting'
        'WinPE-PowerShell'
        'WinPE-DismCmdlets'
        'WinPE-StorageWMI'
    )
    $declaredRequired = @($Plan.BuildProfile.RequiredComponents)
    if ($declaredRequired.Count -ne $requiredBaseNames.Count) {
        throw 'The build plan does not contain the complete mandatory PowerShell baseline.'
    }
    $expectedNames = New-Object System.Collections.Generic.List[string]
    for ($index = 0; $index -lt $requiredBaseNames.Count; $index++) {
        if (-not ([string]$declaredRequired[$index]).Equals(
                $requiredBaseNames[$index],
                [StringComparison]::OrdinalIgnoreCase
            )) {
            throw 'The build plan mandatory PowerShell baseline is incomplete or out of order.'
        }
        $expectedNames.Add($requiredBaseNames[$index])
        $expectedNames.Add(('{0}-{1}' -f `
                    $requiredBaseNames[$index], `
                    $Plan.BuildProfile.Language))
    }
    $profileComponents = @($Plan.OptionalComponents | Where-Object {
            $_.IsProfileComponent -and $_.IsRequired
        })
    # Additional declared/profile-validated packages may follow the complete
    # ordered baseline (for example SecureStartup for BitLocker assessment).
    if ($profileComponents.Count -lt $expectedNames.Count) {
        throw 'The build plan does not contain every required neutral and language package.'
    }
    for ($index = 0; $index -lt $expectedNames.Count; $index++) {
        if (-not ([string]$profileComponents[$index].ProfileName).Equals(
                $expectedNames[$index],
                [StringComparison]::OrdinalIgnoreCase
            )) {
            throw 'The build plan required package order does not satisfy the PowerShell baseline.'
        }
    }
}


function Invoke-RecoveryImageBuild {
    <#
    .SYNOPSIS
    Executes a confirmed Windows-only recovery WIM build plan with optional ISO output.

    .DESCRIPTION
    Revalidates the source hash and image index, creates a marked isolated
    workspace, copies and mounts only the staged WIM, injects explicitly listed
    payload and optional components, configures startup without a fixed drive
    letter, commits the staged image, writes the output and provenance manifest,
    optionally wraps the committed WIM in ADK boot media, and removes only its
    own marked workspace.

    .PARAMETER Plan
    Plan returned by New-RecoveryImageBuildPlan.

    .PARAMETER ConfirmedPlanId
    Affirmative confirmation token. It must exactly equal Plan.PlanId and is
    required unless WhatIf is active.

    .PARAMETER AllowOutputReplacement
    Explicitly permits replacement of an existing output WIM or provenance
    manifest. It never permits replacement of the source WIM.
    #>
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
    param (
        [Parameter(Mandatory)]
        [object]$Plan,

        [object]$AdkEnvironment,

        [Guid]$ConfirmedPlanId,

        [switch]$AllowOutputReplacement
    )

    Assert-RecoveryImageBuildPlan -Plan $Plan

    $description = "Build WIM '$($Plan.OutputWim)' from staged copy of '$($Plan.SourceWim.Path)'"
    if (-not $PSCmdlet.ShouldProcess($Plan.OutputWim, $description)) {
        return [pscustomobject]@{
            PlanId = $Plan.PlanId
            Status = 'WhatIf'
            OutputWim = $Plan.OutputWim
            OutputIso = $Plan.OutputIso
            SourceUnchanged = $true
        }
    }

    if (-not $PSBoundParameters.ContainsKey('ConfirmedPlanId') -or
            $ConfirmedPlanId -ne [Guid]$Plan.PlanId) {
        throw 'ConfirmedPlanId must exactly match the displayed build plan.'
    }
    Assert-RecoveryPowerShellBaselinePlan -Plan $Plan
    if (-not (Test-RecoveryImageBuildWindows)) {
        throw 'Recovery image execution requires Windows and a local DISM provider.'
    }
    if (-not (Test-RecoveryElevationBrokerAvailable)) {
        throw 'Recovery image execution requires the WinPE elevation broker client. Install it once with broker/Install-CodexWinPEElevationBroker.ps1 (see broker/README.md).'
    }
    if (-not $Plan.ImageIndexValidated) {
        throw 'The image index must be validated before execution.'
    }

    $currentSource = Get-RecoveryBuildSourceMetadata `
        -ImagePath $Plan.SourceWim.Path
    if ($currentSource.Sha256 -ne $Plan.SourceWim.Sha256) {
        throw 'Source WIM SHA-256 changed after the build plan was created.'
    }
    $matchingImage = @(
        $currentSource.Images |
            Where-Object { $_.ImageIndex -eq $Plan.ImageIndex }
    )
    if (-not $currentSource.MetadataAvailable -or $matchingImage.Count -eq 0) {
        throw 'The planned image index could not be revalidated immediately before execution.'
    }

    foreach ($component in @($Plan.OptionalComponents)) {
        $currentHash = Get-RecoveryBuildFileHash -LiteralPath $component.Path
        if ($currentHash -ne $component.Sha256) {
            throw "Optional-component SHA-256 changed: $($component.Path)"
        }
    }
    if ($null -ne $Plan.BuildProfile) {
        $currentProfileHash = Get-RecoveryBuildFileHash `
            -LiteralPath $Plan.BuildProfile.ProfilePath
        if ($currentProfileHash -ne $Plan.BuildProfile.ProfileSha256) {
            throw 'WinPE build-profile SHA-256 changed after the plan was created.'
        }
    }
    foreach ($payloadFile in @($Plan.PayloadFiles)) {
        if (-not (Test-Path -LiteralPath $payloadFile.SourcePath -PathType Leaf)) {
            throw "Runtime payload file disappeared after planning: $($payloadFile.SourcePath)"
        }
        if ((Get-RecoveryBuildFileHash -LiteralPath $payloadFile.SourcePath) -ne
                $payloadFile.Sha256) {
            throw "Runtime payload SHA-256 changed after planning: $($payloadFile.SourcePath)"
        }
    }

    if (Test-Path -LiteralPath $Plan.WorkRoot) {
        throw "Build workspace already exists; refusing to reuse it: $($Plan.WorkRoot)"
    }
    if ((Test-Path -LiteralPath $Plan.OutputWim) -and
            -not $AllowOutputReplacement) {
        throw 'Output WIM exists. AllowOutputReplacement is required to replace it.'
    }
    if ((Test-Path -LiteralPath $Plan.ProvenancePath) -and
            -not $AllowOutputReplacement) {
        throw 'Provenance manifest exists. AllowOutputReplacement is required to replace it.'
    }
    if ((Test-Path -LiteralPath $Plan.ChecksumPath) -and
            -not $AllowOutputReplacement) {
        throw 'Checksum file exists. AllowOutputReplacement is required to replace it.'
    }
    if ($Plan.OutputIso -and
            (Test-Path -LiteralPath $Plan.OutputIso) -and
            -not $AllowOutputReplacement) {
        throw 'Output ISO exists. AllowOutputReplacement is required to replace it.'
    }
    if ($Plan.OutputIso -and $null -eq $AdkEnvironment) {
        throw 'Optional ISO generation requires the resolved ADK environment.'
    }

    $workspaceCreated = $false
    $imageMounted = $false
    $buildTimestampUtc = [DateTime]::UtcNow.ToString('o')
    $buildTimer = [Diagnostics.Stopwatch]::StartNew()
    $buildStep = 0
    $buildStepCount = if ($Plan.OutputIso) { 9 } else { 8 }
    $isoStaging = $null
    $isoHash = $null
    try {
        $buildStep++
        Write-Host "[STEP $buildStep/$buildStepCount] Creating marked build workspace."
        New-RecoveryBuildWorkspace -Plan $Plan
        $workspaceCreated = $true

        $buildStep++
        Write-Host "[STEP $buildStep/$buildStepCount] Staging and hashing source content."
        Copy-RecoveryBuildFile `
            -Source $Plan.SourceWim.Path `
            -Destination $Plan.StagedWim
        $stagedHash = Get-RecoveryBuildFileHash -LiteralPath $Plan.StagedWim
        if ($stagedHash -ne $Plan.SourceWim.Sha256) {
            throw 'Staged WIM SHA-256 does not match the immutable source.'
        }

        foreach ($component in @($Plan.OptionalComponents)) {
            Copy-RecoveryBuildFile `
                -Source $component.Path `
                -Destination $component.StagedPath
            $stagedComponentHash = Get-RecoveryBuildFileHash `
                -LiteralPath $component.StagedPath
            if ($stagedComponentHash -ne $component.Sha256) {
                throw "Staged optional-component SHA-256 mismatch: $($component.Path)"
            }
        }

        $buildStep++
        Write-Host "[STEP $buildStep/$buildStepCount] Mounting the staged WIM."
        Invoke-RecoveryMountStagedImage -Plan $Plan
        $imageMounted = $true

        if (@($Plan.OptionalComponents).Count -gt 0) {
            Wait-RecoveryMountedImageServicingReady `
                -MountPath $Plan.MountPath `
                -StagedWim $Plan.StagedWim
        }

        Assert-RecoveryProfileOptionalComponents -Plan $Plan

        $buildStep++
        Write-Host "[STEP $buildStep/$buildStepCount] Servicing $(@($Plan.OptionalComponents).Count) optional-component packages."
        foreach ($component in @($Plan.OptionalComponents)) {
            Write-Host "[INFO] Adding optional component: $($component.ProfileName)"
            Invoke-RecoveryAddOptionalComponent `
                -MountPath $Plan.MountPath `
                -PackagePath $component.StagedPath `
                -ExpectedPackageIdentity (Get-RecoveryBuildProperty `
                    -InputObject $component -Name 'ResolvedPackageIdentity')
        }

        Assert-RecoveryMountedOptionalComponents -Plan $Plan

        if (Test-Path -LiteralPath $Plan.MountedPayloadPath) {
            throw "Platform payload already exists in the staged image: $($Plan.MountedPayloadPath)"
        }

        $buildStep++
        Write-Host "[STEP $buildStep/$buildStepCount] Copying and verifying the runtime payload."
        Copy-RecoveryBuildDirectory `
            -Source $Plan.LauncherPayload `
            -Destination (Join-Path $Plan.MountedPayloadPath 'launcher')
        foreach ($modulePath in @($Plan.ModulePayloads)) {
            Copy-RecoveryBuildDirectory `
                -Source $modulePath `
                -Destination (Join-Path `
                    (Join-Path $Plan.MountedPayloadPath 'src') `
                    ([System.IO.Path]::GetFileName($modulePath)))
        }

        $chromiumRoot = [string](Get-RecoveryBuildProperty $Plan 'ChromiumRoot')
        if ($chromiumRoot) {
            [void](Get-RecoveryChromiumPackage -Root $chromiumRoot)
            $mountedBrowser = Join-Path $Plan.MountedPayloadPath 'tools/chromium'
            Copy-RecoveryBuildDirectory -Source $chromiumRoot -Destination $mountedBrowser
            [void](Get-RecoveryChromiumPackage -Root $mountedBrowser)
        }

        $wlanRoot = [string](Get-RecoveryBuildProperty $Plan 'WlanRoot')
        if ($wlanRoot) {
            [void](Get-RecoveryWlanPackage -Root $wlanRoot)
            $mountedWlan = Join-Path $Plan.MountedPayloadPath 'tools/wlan'
            Copy-RecoveryBuildDirectory -Source $wlanRoot -Destination $mountedWlan
            [void](Get-RecoveryWlanPackage -Root $mountedWlan)
        }

        $startnet = New-RecoveryStartnetContent `
            -PayloadRelativePath $Plan.PayloadRelativePath
        Set-RecoveryMountedStartnet `
            -Plan $Plan `
            -ExpectedContent $startnet
        Write-RecoveryRuntimeBuildIdentity `
            -Plan $Plan `
            -BuildTimestampUtc $buildTimestampUtc

        Assert-RecoveryMountedImageContent `
            -Plan $Plan `
            -ExpectedStartnetContent $startnet
        if ($Plan.OutputIso) {
            $isoStaging = New-RecoveryIsoStaging `
                -Plan $Plan `
                -AdkEnvironment $AdkEnvironment
        }

        $buildStep++
        Write-Host "[STEP $buildStep/$buildStepCount] Committing and unmounting the WIM."
        Invoke-RecoveryDismountStagedImage `
            -MountPath $Plan.MountPath `
            -Save
        $imageMounted = $false

        $sourceHashAfterBuild = Get-RecoveryBuildFileHash `
            -LiteralPath $Plan.SourceWim.Path
        if ($sourceHashAfterBuild -ne $Plan.SourceWim.Sha256) {
            throw 'Source WIM changed during staged image execution.'
        }
        $committedStagedHash = Get-RecoveryBuildFileHash `
            -LiteralPath $Plan.StagedWim

        if ($Plan.OutputIso) {
            $buildStep++
            Write-Host "[STEP $buildStep/$buildStepCount] Building optional bootable ISO."
            Copy-RecoveryBuildFile `
                -Source $Plan.StagedWim `
                -Destination (Join-Path $isoStaging.MediaRoot 'sources\boot.wim') `
                -Overwrite
            Invoke-RecoveryMakeWinPEMedia -IsoStaging $isoStaging
            $isoHash = Get-RecoveryBuildFileHash `
                -LiteralPath $isoStaging.CandidateIso
        }

        $buildStep++
        Write-Host "[STEP $buildStep/$buildStepCount] Publishing build artifacts."
        Publish-RecoveryBuildFile `
            -Source $Plan.StagedWim `
            -Destination $Plan.OutputWim `
            -ExpectedSha256 $committedStagedHash `
            -AllowReplacement:$AllowOutputReplacement
        $outputHash = Get-RecoveryBuildFileHash `
            -LiteralPath $Plan.OutputWim
        if ($outputHash -ne $committedStagedHash) {
            throw 'Output WIM SHA-256 does not match the committed staged WIM.'
        }
        Write-RecoveryBuildProvenance `
            -Plan $Plan `
            -OutputSha256 $outputHash `
            -AllowReplacement:$AllowOutputReplacement `
            -BuildTimestampUtc $buildTimestampUtc
        Publish-RecoveryBuildTextFile `
            -LiteralPath $Plan.ChecksumPath `
            -Content ('{0}  {1}' -f `
                $outputHash, `
                [System.IO.Path]::GetFileName($Plan.OutputWim)) `
            -Encoding (New-Object System.Text.UTF8Encoding($false)) `
            -AllowReplacement:$AllowOutputReplacement
        if ($Plan.OutputIso) {
            Publish-RecoveryBuildFile `
                -Source $isoStaging.CandidateIso `
                -Destination $Plan.OutputIso `
                -ExpectedSha256 $isoHash `
                -AllowReplacement:$AllowOutputReplacement
        }

        $buildStep++
        Write-Host "[STEP $buildStep/$buildStepCount] Removing the marked workspace."
        Remove-RecoveryBuildWorkspace -Plan $Plan
        $workspaceCreated = $false

        $buildTimer.Stop()
        Write-Host ('[OK] WIM build completed in {0:N2}s. Output={1}; SHA256={2}' -f `
                $buildTimer.Elapsed.TotalSeconds, $Plan.OutputWim, $outputHash)

        return [pscustomobject]@{
            PlanId = $Plan.PlanId
            Status = 'Completed'
            OutputWim = $Plan.OutputWim
            OutputSha256 = $outputHash
            ProvenancePath = $Plan.ProvenancePath
            ChecksumPath = $Plan.ChecksumPath
            OutputIso = $Plan.OutputIso
            OutputIsoSha256 = $isoHash
            SourceUnchanged = $true
            WorkDirectoryRemoved = $true
        }
    }
    catch {
        $buildTimer.Stop()
        Write-Host ('[FAIL] WIM build failed after {0:N2}s at step {1}/{2}.' -f `
                $buildTimer.Elapsed.TotalSeconds, $buildStep, $buildStepCount) `
            -ForegroundColor Red
        $buildError = $_
        $cleanupError = $null

        if ($imageMounted) {
            try {
                Invoke-RecoveryDismountStagedImage `
                    -MountPath $Plan.MountPath
                $imageMounted = $false
            }
            catch {
                $cleanupError = $_
            }
        }

        if ($workspaceCreated -and -not $imageMounted) {
            try {
                Remove-RecoveryBuildWorkspace -Plan $Plan
                $workspaceCreated = $false
            }
            catch {
                if ($null -eq $cleanupError) {
                    $cleanupError = $_
                }
            }
        }

        if ($cleanupError) {
            throw "Image build failed: $($buildError.Exception.Message) Cleanup also failed; the marked workspace was preserved: $($cleanupError.Exception.Message)"
        }

        throw $buildError
    }
}


Export-ModuleMember -Function @(
    'Invoke-RecoveryImageBuild'
)
