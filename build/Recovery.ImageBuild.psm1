#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$imageManagementModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'src/ImageManagement/Recovery.ImageManagement.psd1'
Import-Module $imageManagementModule -ErrorAction Stop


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


function Test-RecoveryImageBuildAdministrator {
    [CmdletBinding()]
    param()

    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        return $principal.IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator
        )
    }
    catch {
        return $false
    }
}


function Test-RecoveryImageBuildCommand {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Name
    )

    return $null -ne (Get-Command -Name $Name -ErrorAction SilentlyContinue)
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
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$ImagePath
    )

    $command = Get-Command `
        -Name 'Get-RecoveryWimMetadata' `
        -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        throw 'The ImageManagement WIM inspection contract is unavailable.'
    }

    return & $command -ImagePath $ImagePath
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

    Write-Host 'Pre-mount diagnostics' -ForegroundColor DarkGray
    $stagedFile = Get-Item -LiteralPath $Plan.StagedWim -Force -ErrorAction Stop
    Write-Host "StagedWim = [$($stagedFile.FullName)]" -ForegroundColor DarkGray
    Write-Host "SHA256 = $((Get-FileHash -LiteralPath $stagedFile.FullName -Algorithm SHA256).Hash)" -ForegroundColor DarkGray
    Write-Host "Length = $($stagedFile.Length); Attributes = $($stagedFile.Attributes); LastWriteTimeUtc = $($stagedFile.LastWriteTimeUtc.ToString('o'))" -ForegroundColor DarkGray
    Write-Host "MountPath = [$($Plan.MountPath)]" -ForegroundColor DarkGray
    $mountEntries = @(Get-ChildItem -LiteralPath $Plan.MountPath -Force -ErrorAction Stop)
    Write-Host "Mount directory empty = $($mountEntries.Count -eq 0)" -ForegroundColor DarkGray
    Write-Host 'Current mounted-image state:' -ForegroundColor DarkGray
    try { @(Get-WindowsImage -Mounted) | Format-List * | Out-Host }
    catch { Write-Host "Mounted image enumeration failed: $($_.Exception.Message)" -ForegroundColor DarkGray }

    $mountTimer = [Diagnostics.Stopwatch]::StartNew()
    $mountResult = Mount-WindowsImage `
        -ImagePath $Plan.StagedWim `
        -Index $Plan.ImageIndex `
        -Path $Plan.MountPath `
        -CheckIntegrity `
        -ErrorAction Stop
    $mountTimer.Stop()
    Write-Host "Mount elapsed = $($mountTimer.Elapsed)" -ForegroundColor DarkGray
    try {
        $mountedAfter = @(Get-WindowsImage -Mounted)
        $mountedAfter | Format-List * | Out-Host
        Write-Host "Exact matching mount record for [$($Plan.MountPath)]:" -ForegroundColor DarkGray
        @($mountedAfter | Where-Object {
                [string]$_.Path -eq [string]$Plan.MountPath -or
                [string]$_.MountPath -eq [string]$Plan.MountPath
            }) | Select-Object MountStatus, MountMode, ImagePath, ImageIndex, Path, MountPath |
            Format-List | Out-Host
    }
    catch { Write-Host "Mounted image enumeration failed: $($_.Exception.Message)" -ForegroundColor DarkGray }
    Write-Host "Windows exists = $(Test-Path -LiteralPath (Join-Path $Plan.MountPath 'Windows') -PathType Container)" -ForegroundColor DarkGray
    Write-Host "Windows\System32 exists = $(Test-Path -LiteralPath (Join-Path $Plan.MountPath 'Windows\System32') -PathType Container)" -ForegroundColor DarkGray
    Write-Host "Staged WIM SHA256 after mount = $((Get-FileHash -LiteralPath $stagedFile.FullName -Algorithm SHA256).Hash)" -ForegroundColor DarkGray

    Write-Host 'Mount-WindowsImage returned:' -ForegroundColor DarkGray
    $mountResult | Format-List * | Out-Host
    return $mountResult
}


function Invoke-RecoveryDismountStagedImage {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$MountPath,

        [switch]$Save
    )

    if ($Save) {
        Dismount-WindowsImage `
            -Path $MountPath `
            -Save `
            -CheckIntegrity `
            -ErrorAction Stop | Out-Null
    }
    else {
        Dismount-WindowsImage `
            -Path $MountPath `
            -Discard `
            -ErrorAction Stop | Out-Null
    }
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

    function Write-MountedImageState {
        param([string]$Context)

        Write-Host "[$Context] Get-WindowsImage -Mounted:" -ForegroundColor DarkGray
        try {
            $mounted = @(Get-WindowsImage -Mounted)
            if ($mounted.Count -eq 0) {
                Write-Host '  [no mounted-image records]' -ForegroundColor DarkGray
            }
            else {
                $mounted | Format-List * | Out-Host
                $matching = @($mounted | Where-Object {
                        [string]$_.Path -eq $MountPath -or
                        [string]$_.MountPath -eq $MountPath
                    })
                Write-Host "[$Context] Matching mount record for [$MountPath]:" -ForegroundColor DarkGray
                if ($matching.Count -eq 0) {
                    Write-Host '  [no matching record]' -ForegroundColor DarkGray
                }
                else {
                    $matching | Select-Object MountStatus, MountMode, ImagePath, ImageIndex, Path, MountPath |
                        Format-List | Out-Host
                }
            }
        }
        catch {
            Write-Host "  enumeration failed: $($_.Exception.Message)" -ForegroundColor DarkGray
        }
    }

    function Write-WimState {
        param([string]$Context)

        Write-Host "[$Context] Staged WIM: [$StagedWim]" -ForegroundColor DarkGray
        if ([string]::IsNullOrWhiteSpace($StagedWim)) { return }
        try {
            $file = Get-Item -LiteralPath $StagedWim -Force -ErrorAction Stop
            Write-Host "  Length=$($file.Length); Attributes=$($file.Attributes); LastWriteTimeUtc=$($file.LastWriteTimeUtc.ToString('o'))" -ForegroundColor DarkGray
            Write-Host "  SHA256=$((Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash)" -ForegroundColor DarkGray
        }
        catch {
            Write-Host "  file diagnostics failed: $($_.Exception.Message)" -ForegroundColor DarkGray
        }
    }

    $lastError = $null
    Write-Host 'DISM servicing diagnostics' -ForegroundColor DarkGray
    Write-Host "Path = [$MountPath]" -ForegroundColor DarkGray
    Write-Host "Type = $($MountPath.GetType().FullName)" -ForegroundColor DarkGray
    Write-Host "Exists = $(Test-Path -LiteralPath $MountPath)" -ForegroundColor DarkGray
    Write-Host "WindowsExists = $(Test-Path -LiteralPath (Join-Path $MountPath 'Windows'))" -ForegroundColor DarkGray
    Write-Host "System32Exists = $(Test-Path -LiteralPath (Join-Path $MountPath 'Windows\System32'))" -ForegroundColor DarkGray
    if (-not (Test-Path -LiteralPath (Join-Path $MountPath 'Windows') -PathType Container) -or
        -not (Test-Path -LiteralPath (Join-Path $MountPath 'Windows\System32') -PathType Container)) {
        throw "Mounted image path is invalid for DISM servicing: [$MountPath]. Expected Windows and Windows\System32 directories."
    }
    try {
        $normalizedPath = [System.IO.Path]::GetFullPath([string]$MountPath)
        Write-Host "NormalizedPath = [$normalizedPath]" -ForegroundColor DarkGray
    }
    catch {
        Write-Host "NormalizedPath = [unavailable: $($_.Exception.Message)]" -ForegroundColor DarkGray
    }
    Write-MountedImageState -Context 'Initial'
    for ($attempt = 1; $attempt -le $MaximumAttempts; $attempt++) {
        Write-Host "DISM readiness attempt $attempt of $MaximumAttempts" -ForegroundColor DarkGray
        Write-MountedImageState -Context "Attempt $attempt"
        try {
            [void]@(Get-WindowsPackage -Path $MountPath -ErrorAction Stop)
            return
        }
        catch {
            $lastError = $_
            Write-Host "Readiness attempt $attempt failed:" -ForegroundColor DarkGray
            Write-Host "  ExceptionType=$($_.Exception.GetType().FullName)" -ForegroundColor DarkGray
            Write-Host "  Message=$($_.Exception.Message)" -ForegroundColor DarkGray
            Write-Host "  HRESULT=$($_.Exception.HResult)" -ForegroundColor DarkGray
            Write-Host "  FullyQualifiedErrorId=$($_.FullyQualifiedErrorId)" -ForegroundColor DarkGray
            Write-Host "  CategoryInfo=$($_.CategoryInfo)" -ForegroundColor DarkGray
            Write-Host "  TargetObject=$($_.TargetObject)" -ForegroundColor DarkGray
            Write-Host "  ErrorDetails=$($_.ErrorDetails)" -ForegroundColor DarkGray
            Write-Host "  InvocationInfo=$($_.InvocationInfo.PositionMessage)" -ForegroundColor DarkGray
            Write-Host "  ScriptStackTrace=$($_.ScriptStackTrace)" -ForegroundColor DarkGray
            Write-WimState -Context "Attempt $attempt failure"
            if ($attempt -lt $MaximumAttempts -and $RetryDelaySeconds -gt 0) {
                Start-Sleep -Seconds $RetryDelaySeconds
            }
        }
    }

    Write-MountedImageState -Context 'Final failure before cleanup'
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
        Add-WindowsPackage `
            -Path $MountPath `
            -PackagePath $PackagePath `
            -NoRestart `
            -ErrorAction Stop | Out-Null
    }
    catch {
        $addError = $_
        if ([string]::IsNullOrWhiteSpace($ExpectedPackageIdentity) -or
                -not (Get-Command Get-WindowsPackage -ErrorAction SilentlyContinue)) {
            throw $addError
        }
        try {
            $installed = @(Get-WindowsPackage -Path $MountPath -ErrorAction Stop |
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

    return Get-WindowsPackage `
        -Online `
        -PackagePath $PackagePath `
        -ErrorAction Stop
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

    return Get-WindowsPackage -Path $MountPath -ErrorAction Stop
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
    if ($Plan.OutputIso) {
        throw 'ISO execution is not implemented. Build the primary WIM first.'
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
    if ($profileComponents.Count -ne $expectedNames.Count) {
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
    Executes a confirmed Windows-only recovery WIM build plan.

    .DESCRIPTION
    Revalidates the source hash and image index, creates a marked isolated
    workspace, copies and mounts only the staged WIM, injects explicitly listed
    payload and optional components, configures startup without a fixed drive
    letter, commits the staged image, writes the output and provenance manifest,
    and removes only its own marked workspace.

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
    if (-not (Test-RecoveryImageBuildAdministrator)) {
        throw 'Recovery image execution requires an elevated administrator session.'
    }
    $requiredCommands = @(
        'Dismount-WindowsImage'
        'Mount-WindowsImage'
    )
    if (@($Plan.OptionalComponents).Count -gt 0) {
        $requiredCommands += 'Add-WindowsPackage'
    }
    if ($null -ne $Plan.BuildProfile) {
        $requiredCommands += 'Get-WindowsPackage'
    }
    foreach ($commandName in $requiredCommands) {
        if (-not (Test-RecoveryImageBuildCommand -Name $commandName)) {
            throw "Required DISM command is unavailable: $commandName"
        }
    }
    if (-not $Plan.ImageIndexValidated) {
        throw 'The image index must be validated by Get-WindowsImage before execution.'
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

    $workspaceCreated = $false
    $imageMounted = $false
    $buildTimestampUtc = [DateTime]::UtcNow.ToString('o')
    $buildTimer = [Diagnostics.Stopwatch]::StartNew()
    $buildStep = 0
    $buildStepCount = 8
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

        $startnet = New-RecoveryStartnetContent `
            -PayloadRelativePath $Plan.PayloadRelativePath
        Write-RecoveryBuildTextFile `
            -LiteralPath $Plan.StartnetPath `
            -Content $startnet `
            -Encoding ([Text.Encoding]::ASCII)
        Write-RecoveryRuntimeBuildIdentity `
            -Plan $Plan `
            -BuildTimestampUtc $buildTimestampUtc

        Assert-RecoveryMountedImageContent `
            -Plan $Plan `
            -ExpectedStartnetContent $startnet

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

        $buildStep++
        Write-Host "[STEP $buildStep/$buildStepCount] Publishing WIM, provenance, and checksum."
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
