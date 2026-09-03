#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repositoryRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $repositoryRoot `
        'src/ImageManagement/Recovery.ImageManagement.psd1') -ErrorAction Stop
Import-Module (Join-Path $PSScriptRoot 'Recovery.BuildPlanning.psd1') `
    -ErrorAction Stop


function New-RecoveryBuildValidationCheck {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter(Mandatory)]
        [bool]$Passed,

        [Parameter(Mandatory)]
        [bool]$Required,

        [Parameter(Mandatory)]
        [string]$Detail
    )

    return [pscustomobject]@{
        Name = $Name
        Passed = $Passed
        Required = $Required
        Detail = $Detail
    }
}


function Resolve-RecoveryBuildValidationPath {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Path
    )

    $expandedPath = [Environment]::ExpandEnvironmentVariables($Path)
    if (-not [System.IO.Path]::IsPathRooted($expandedPath)) {
        $expandedPath = Join-Path (Get-Location).ProviderPath $expandedPath
    }

    return [System.IO.Path]::GetFullPath($expandedPath)
}


function Get-RecoveryBuildValidationHash {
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


function Test-RecoveryBuildValidationWindows {
    [CmdletBinding()]
    param()

    return $env:OS -eq 'Windows_NT'
}


function Test-RecoveryBuildValidationAdministrator {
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


function Test-RecoveryBuildValidationCommand {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Name
    )

    return $null -ne (Get-Command -Name $Name -ErrorAction SilentlyContinue)
}


function Get-RecoveryBuildValidationSourceMetadata {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$ImagePath
    )

    $command = Get-Command -Name Get-RecoveryWimMetadata -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        throw 'The ImageManagement WIM inspection contract is unavailable.'
    }

    return & $command -ImagePath $ImagePath
}


function Get-RecoveryBuildValidationProperty {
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


function Get-RecoveryBuildValidationPackageMetadata {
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


function Test-RecoveryBuildProfilePackages {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [object]$BuildProfile
    )

    $neutralVersions = @{}
    foreach ($component in @($BuildProfile.OptionalComponents)) {
        $metadata = @(Get-RecoveryBuildValidationPackageMetadata `
                -PackagePath $component.Path)
        if ($metadata.Count -ne 1) {
            throw "Expected one package identity for '$($component.Name)'; found $($metadata.Count)."
        }
        $packageName = [string](Get-RecoveryBuildValidationProperty `
            -InputObject $metadata[0] `
            -Name 'PackageName')
        $identity = @($packageName -split '~')
        if ($identity.Count -lt 5 -or
                $packageName -notlike $component.PackageNamePattern) {
            throw "Package identity does not match '$($component.Name)': $packageName"
        }
        $actualArchitecture = $identity[2].ToLowerInvariant()
        if ($actualArchitecture -eq 'x64') {
            $actualArchitecture = 'amd64'
        }
        if ($actualArchitecture -ne $BuildProfile.Architecture) {
            throw "Package '$($component.Name)' architecture '$actualArchitecture' does not match '$($BuildProfile.Architecture)'."
        }
        if (-not ([string]$identity[3]).Equals(
                [string]$component.Language,
                [StringComparison]::OrdinalIgnoreCase
            )) {
            throw "Package '$($component.Name)' language '$($identity[3])' does not match '$($component.Language)'."
        }
        $actualVersion = [string]$identity[4]
        if (-not $actualVersion.StartsWith(
                $BuildProfile.ImageVersionPrefix,
                [StringComparison]::OrdinalIgnoreCase
            )) {
            throw "Package '$($component.Name)' version '$actualVersion' is incompatible with profile '$($BuildProfile.Id)'."
        }
        $versionKey = [string]$component.PackageNamePattern
        if ([string]::IsNullOrWhiteSpace([string]$component.Language)) {
            $neutralVersions[$versionKey] = $actualVersion
        }
        elseif (-not $neutralVersions.ContainsKey($versionKey) -or
                $neutralVersions[$versionKey] -ne $actualVersion) {
            throw "Language package '$($component.Name)' does not match its neutral package version."
        }
    }
}


function Test-RecoveryBuildPrerequisite {
    <#
    .SYNOPSIS
    Performs read-only preflight checks for a user-supplied source WIM.

    .DESCRIPTION
    Accepts any explicit local WIM path. It hashes and inspects the source,
    validates the requested image index, and checks the Windows, elevation, and
    DISM command prerequisites used by the guarded executor. When supplied, a
    resolved build profile adds WIM compatibility and required-CAB checks. The
    function never mounts, copies, or modifies the source WIM.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$SourceWim,

        [Parameter(Mandatory)]
        [ValidateRange(1, [int]::MaxValue)]
        [int]$ImageIndex,

        [object]$BuildProfile,

        [string[]]$OptionalComponentPath = @()
    )

    $checks = New-Object System.Collections.Generic.List[object]
    $sourceMetadata = $null
    $resolvedSource = Resolve-RecoveryBuildValidationPath -Path $SourceWim
    $sourceExists = [System.IO.File]::Exists($resolvedSource)
    $sourceExtensionValid = [System.IO.Path]::GetExtension($resolvedSource) -ieq '.wim'

    $checks.Add((New-RecoveryBuildValidationCheck `
                -Name 'SourceWimExists' `
                -Passed $sourceExists `
                -Required $true `
                -Detail $(if ($sourceExists) {
                        "User-supplied source found: $resolvedSource"
                    }
                    else {
                        "User-supplied source was not found: $resolvedSource"
                    })))
    $checks.Add((New-RecoveryBuildValidationCheck `
                -Name 'SourceWimExtension' `
                -Passed $sourceExtensionValid `
                -Required $true `
                -Detail 'The source path must end in .wim.'))

    if ($sourceExists -and $sourceExtensionValid) {
        try {
            $sourceMetadata = Get-RecoveryBuildValidationSourceMetadata `
                -ImagePath $resolvedSource
            $checks.Add((New-RecoveryBuildValidationCheck `
                        -Name 'SourceWimReadable' `
                        -Passed $true `
                        -Required $true `
                        -Detail "SHA-256: $($sourceMetadata.Sha256)"))
        }
        catch {
            $checks.Add((New-RecoveryBuildValidationCheck `
                        -Name 'SourceWimReadable' `
                        -Passed $false `
                        -Required $true `
                        -Detail $_.Exception.Message))
        }
    }
    else {
        $checks.Add((New-RecoveryBuildValidationCheck `
                    -Name 'SourceWimReadable' `
                    -Passed $false `
                    -Required $true `
                    -Detail 'Source metadata was not read because the path is invalid.'))
    }

    $metadataAvailable = $null -ne $sourceMetadata -and
        [bool]$sourceMetadata.MetadataAvailable
    $indexFound = $false
    if ($metadataAvailable) {
        $indexFound = @(
            $sourceMetadata.Images |
                Where-Object { $_.ImageIndex -eq $ImageIndex }
        ).Count -gt 0
    }
    $checks.Add((New-RecoveryBuildValidationCheck `
                -Name 'ImageMetadataAvailable' `
                -Passed $metadataAvailable `
                -Required $true `
                -Detail $(if ($metadataAvailable) {
                        'Get-WindowsImage returned source image metadata.'
                    }
                    else {
                        'Get-WindowsImage metadata is required before execution.'
                    })))
    $checks.Add((New-RecoveryBuildValidationCheck `
                -Name 'ImageIndexExists' `
                -Passed $indexFound `
                -Required $true `
                -Detail $(if ($indexFound) {
                        "Image index $ImageIndex is present."
                    }
                    else {
                        "Image index $ImageIndex was not validated."
                    })))

    if ($null -ne $BuildProfile) {
        $profileImageCompatible = $false
        $profileImageDetail = 'Source image metadata is required for profile validation.'
        if ($indexFound) {
            try {
                $profileValidator = Get-Command `
                    -Name 'Assert-RecoveryBuildProfileImage' `
                    -ErrorAction SilentlyContinue
                if ($null -eq $profileValidator) {
                    throw 'The build-profile validation contract is unavailable.'
                }
                $selectedImage = @(
                    $sourceMetadata.Images |
                        Where-Object { $_.ImageIndex -eq $ImageIndex }
                )[0]
                & $profileValidator `
                    -BuildProfile $BuildProfile `
                    -Image $selectedImage
                $profileImageCompatible = $true
                $profileImageDetail = "Image matches build profile '$($BuildProfile.Id)'."
            }
            catch {
                $profileImageDetail = $_.Exception.Message
            }
        }
        $checks.Add((New-RecoveryBuildValidationCheck `
                    -Name 'BuildProfileImageCompatibility' `
                    -Passed $profileImageCompatible `
                    -Required $true `
                    -Detail $profileImageDetail))
    }

    $isWindows = Test-RecoveryBuildValidationWindows
    $isAdministrator = $isWindows -and
        (Test-RecoveryBuildValidationAdministrator)
    $checks.Add((New-RecoveryBuildValidationCheck `
                -Name 'WindowsHost' `
                -Passed $isWindows `
                -Required $true `
                -Detail 'Image execution requires Windows.'))
    $checks.Add((New-RecoveryBuildValidationCheck `
                -Name 'ElevatedAdministrator' `
                -Passed $isAdministrator `
                -Required $true `
                -Detail 'Image execution requires an elevated administrator session.'))

    $requiredCommands = @(
        'Get-WindowsImage'
        'Mount-WindowsImage'
        'Dismount-WindowsImage'
    )
    if ($null -ne $BuildProfile -or
            @($OptionalComponentPath).Count -gt 0) {
        $requiredCommands += 'Add-WindowsPackage'
    }
    if ($null -ne $BuildProfile) {
        $requiredCommands += 'Get-WindowsPackage'
    }
    foreach ($commandName in $requiredCommands) {
        $available = Test-RecoveryBuildValidationCommand -Name $commandName
        $checks.Add((New-RecoveryBuildValidationCheck `
                    -Name "Command:$commandName" `
                    -Passed $available `
                    -Required $true `
                    -Detail $(if ($available) {
                            "$commandName is available."
                        }
                        else {
                            "$commandName is unavailable."
                        })))
    }

    if ($null -ne $BuildProfile) {
        $packageMetadataValid = $false
        $packageMetadataDetail = 'Package metadata inspection requires Windows and Get-WindowsPackage.'
        if ($isWindows -and
                (Test-RecoveryBuildValidationCommand -Name 'Get-WindowsPackage')) {
            try {
                Test-RecoveryBuildProfilePackages -BuildProfile $BuildProfile
                $packageMetadataValid = $true
                $packageMetadataDetail = 'Every required CAB identity, architecture, language, and version matches the selected profile.'
            }
            catch {
                $packageMetadataDetail = $_.Exception.Message
            }
        }
        $checks.Add((New-RecoveryBuildValidationCheck `
                    -Name 'RequiredPackageCompatibility' `
                    -Passed $packageMetadataValid `
                    -Required $true `
                    -Detail $packageMetadataDetail))
    }

    $components = New-Object System.Collections.Generic.List[object]
    $componentPaths = @()
    if ($null -ne $BuildProfile) {
        $componentPaths += @($BuildProfile.OptionalComponents | ForEach-Object {
                $_.Path
            })
    }
    $componentPaths += @($OptionalComponentPath)
    foreach ($componentPath in $componentPaths) {
        $resolvedComponent = Resolve-RecoveryBuildValidationPath -Path $componentPath
        $componentExists = [System.IO.File]::Exists($resolvedComponent)
        $componentExtensionValid = [System.IO.Path]::GetExtension($resolvedComponent) -ieq '.cab'
        $componentValid = $componentExists -and $componentExtensionValid
        $componentHash = $null
        if ($componentValid) {
            $componentHash = Get-RecoveryBuildValidationHash `
                -LiteralPath $resolvedComponent
        }
        $components.Add([pscustomobject]@{
                Path = $resolvedComponent
                Sha256 = $componentHash
                Valid = $componentValid
            })
        $checks.Add((New-RecoveryBuildValidationCheck `
                    -Name "OptionalComponent:$resolvedComponent" `
                    -Passed $componentValid `
                    -Required $true `
                    -Detail 'Optional components must be existing .cab files supplied by the operator.'))
    }

    $failedRequiredChecks = @(
        $checks | Where-Object { $_.Required -and -not $_.Passed }
    )
    return [pscustomobject]@{
        CheckedAtUtc = [DateTime]::UtcNow.ToString('o')
        SourceWim = $resolvedSource
        SourceMetadata = $sourceMetadata
        ImageIndex = $ImageIndex
        BuildProfile = $BuildProfile
        OptionalComponents = $components.ToArray()
        Checks = $checks.ToArray()
        Ready = $failedRequiredChecks.Count -eq 0
        IsReadOnly = $true
    }
}


function Get-RecoveryBuildAvailableBytes {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Path
    )

    $resolved = [System.IO.Path]::GetFullPath($Path)
    $existing = $resolved
    while (-not [System.IO.Directory]::Exists($existing)) {
        $parent = [System.IO.Directory]::GetParent($existing)
        if ($null -eq $parent) {
            throw "Unable to resolve a filesystem for build path '$resolved'."
        }
        $existing = $parent.FullName
    }
    $root = [System.IO.Path]::GetPathRoot($existing)
    return [UInt64](New-Object System.IO.DriveInfo($root)).AvailableFreeSpace
}


function Test-RecoveryBuildFreeSpace {
    <#
    .SYNOPSIS
    Validates conservative free space for an isolated build workspace.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$WorkRoot,

        [Parameter(Mandatory)]
        [UInt64]$SourceWimBytes,

        [UInt64]$PayloadBytes = 0,

        [UInt64]$ReserveBytes = 536870912
    )

    $required = [UInt64]($SourceWimBytes * 2 + $PayloadBytes + $ReserveBytes)
    $available = Get-RecoveryBuildAvailableBytes -Path $WorkRoot
    return [pscustomobject][ordered]@{
        WorkRoot = [System.IO.Path]::GetFullPath($WorkRoot)
        RequiredBytes = $required
        AvailableBytes = $available
        ReserveBytes = $ReserveBytes
        Passed = $available -ge $required
        IsReadOnly = $true
    }
}


function Get-RecoveryMountedWindowsImage {
    [CmdletBinding()]
    param()

    $command = Get-Command -Name Get-WindowsImage -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        return
    }
    & $command -Mounted -ErrorAction Stop
}


function Test-RecoveryBuildMountState {
    <#
    .SYNOPSIS
    Detects but never cleans an abandoned mount at the planned path.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$MountPath
    )

    $resolvedMount = [System.IO.Path]::GetFullPath($MountPath)
    $providerAvailable = $null -ne (
        Get-Command -Name Get-WindowsImage -ErrorAction SilentlyContinue
    )
    $matching = @()
    if ($providerAvailable) {
        $matching = @(Get-RecoveryMountedWindowsImage | Where-Object {
                $candidate = Get-RecoveryBuildValidationProperty `
                    -InputObject $_ `
                    -Name 'Path'
                $candidate -and
                    [System.IO.Path]::GetFullPath([string]$candidate).Equals(
                        $resolvedMount,
                        [StringComparison]::OrdinalIgnoreCase
                    )
            })
    }

    return [pscustomobject][ordered]@{
        MountPath = $resolvedMount
        InspectionAvailable = $providerAvailable
        HasAbandonedMount = $matching.Count -gt 0
        Passed = $matching.Count -eq 0
        Guidance = if ($matching.Count -gt 0) {
            "Inspect the mounted image and, only if safe, run Dismount-WindowsImage -Path '$resolvedMount' -Discard from an elevated Windows session."
        }
        else {
            $null
        }
        IsReadOnly = $true
    }
}


function Test-RecoveryBuildArtifact {
    <#
    .SYNOPSIS
    Verifies a generated WIM against its provenance manifest.

    .DESCRIPTION
    Performs read-only schema and SHA-256 checks. When Get-WindowsImage is
    available, it also confirms that the recorded image index can be inspected.
    An optional explicit source WIM can be supplied to verify source provenance.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$OutputWim,

        [string]$ProvenancePath,

        [string]$SourceWim,

        [string]$BuildProfilePath,

        [string]$ChecksumPath
    )

    $checks = New-Object System.Collections.Generic.List[object]
    $resolvedOutput = Resolve-RecoveryBuildValidationPath -Path $OutputWim
    if ([string]::IsNullOrWhiteSpace($ProvenancePath)) {
        $ProvenancePath = "$resolvedOutput.provenance.json"
    }
    $resolvedProvenance = Resolve-RecoveryBuildValidationPath -Path $ProvenancePath
    if ([string]::IsNullOrWhiteSpace($ChecksumPath)) {
        $ChecksumPath = "$resolvedOutput.sha256"
    }
    $resolvedChecksum = Resolve-RecoveryBuildValidationPath -Path $ChecksumPath
    $manifest = $null
    $outputHash = $null

    $outputExists = [System.IO.File]::Exists($resolvedOutput)
    $outputExtensionValid = [System.IO.Path]::GetExtension($resolvedOutput) -ieq '.wim'
    $checks.Add((New-RecoveryBuildValidationCheck `
                -Name 'OutputWimExists' `
                -Passed $outputExists `
                -Required $true `
                -Detail $resolvedOutput))
    $checks.Add((New-RecoveryBuildValidationCheck `
                -Name 'OutputWimExtension' `
                -Passed $outputExtensionValid `
                -Required $true `
                -Detail 'The output path must end in .wim.'))
    if ($outputExists -and $outputExtensionValid) {
        $outputHash = Get-RecoveryBuildValidationHash -LiteralPath $resolvedOutput
    }

    $provenanceExists = [System.IO.File]::Exists($resolvedProvenance)
    $checks.Add((New-RecoveryBuildValidationCheck `
                -Name 'ProvenanceExists' `
                -Passed $provenanceExists `
                -Required $true `
                -Detail $resolvedProvenance))
    if ($provenanceExists) {
        try {
            $manifest = [System.IO.File]::ReadAllText($resolvedProvenance) |
                ConvertFrom-Json -ErrorAction Stop
            $checks.Add((New-RecoveryBuildValidationCheck `
                        -Name 'ProvenanceJson' `
                        -Passed $true `
                        -Required $true `
                        -Detail 'The provenance manifest contains valid JSON.'))
        }
        catch {
            $checks.Add((New-RecoveryBuildValidationCheck `
                        -Name 'ProvenanceJson' `
                        -Passed $false `
                        -Required $true `
                        -Detail $_.Exception.Message))
        }
    }
    else {
        $checks.Add((New-RecoveryBuildValidationCheck `
                    -Name 'ProvenanceJson' `
                    -Passed $false `
                    -Required $true `
                    -Detail 'The provenance manifest was not found.'))
    }

    if ($null -ne $manifest) {
        $schemaVersion = [string](Get-RecoveryBuildValidationProperty `
            -InputObject $manifest `
            -Name 'SchemaVersion')
        $schemaValid = $schemaVersion -in @('1.0', '1.1', '1.2', '1.3')
        $checks.Add((New-RecoveryBuildValidationCheck `
                    -Name 'SchemaVersion' `
                    -Passed $schemaValid `
                    -Required $true `
                    -Detail "Expected 1.0, 1.1, 1.2, or 1.3; found '$schemaVersion'."))

        $manifestProfile = Get-RecoveryBuildValidationProperty `
            -InputObject $manifest `
            -Name 'BuildProfile'
        if ($schemaVersion -eq '1.1' -or
                ($schemaVersion -in @('1.2', '1.3') -and
                    $null -ne $manifestProfile)) {
            $profileId = $null
            $profileHash = $null
            $profileArchitecture = $null
            $profileAdkVersion = $null
            $profileImageVersion = $null
            $profileLanguage = $null
            $profileVersion = $null
            $profileSchemaVersion = $null
            if ($null -ne $manifestProfile) {
                $profileId = [string](Get-RecoveryBuildValidationProperty `
                    -InputObject $manifestProfile -Name 'Id')
                $profileHash = [string](Get-RecoveryBuildValidationProperty `
                    -InputObject $manifestProfile -Name 'ProfileSha256')
                $profileArchitecture = [string](Get-RecoveryBuildValidationProperty `
                    -InputObject $manifestProfile -Name 'Architecture')
                $profileAdkVersion = [string](Get-RecoveryBuildValidationProperty `
                    -InputObject $manifestProfile -Name 'AdkVersion')
                $profileImageVersion = [string](Get-RecoveryBuildValidationProperty `
                    -InputObject $manifestProfile -Name 'ImageVersionPrefix')
                $profileLanguage = [string](Get-RecoveryBuildValidationProperty `
                    -InputObject $manifestProfile -Name 'Language')
                $profileVersion = [string](Get-RecoveryBuildValidationProperty `
                    -InputObject $manifestProfile -Name 'Version')
                $profileSchemaVersion = [string](Get-RecoveryBuildValidationProperty `
                    -InputObject $manifestProfile -Name 'SchemaVersion')
            }
            $profileRecordValid = `
                $profileId -match '^[a-z0-9][a-z0-9.-]+$' -and `
                $profileHash -match '^[a-fA-F0-9]{64}$' -and `
                $profileArchitecture -in @('amd64', 'arm64') -and `
                $profileAdkVersion -match '^\d+\.\d+\.\d+\.\d+$' -and `
                $profileImageVersion -match '^\d+\.\d+\.\d+\.$' -and `
                $profileLanguage -match '^[a-z]{2}-[A-Z]{2}$'
            if ($schemaVersion -eq '1.3') {
                $profileRecordValid = $profileRecordValid -and
                    $profileVersion -match '^\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.-]+)?$' -and
                    $profileSchemaVersion -eq '1.1'
            }
            $checks.Add((New-RecoveryBuildValidationCheck `
                        -Name 'BuildProfileRecord' `
                        -Passed $profileRecordValid `
                        -Required $true `
                        -Detail 'Schema 1.1 provenance must contain a complete build-profile record.'))

            if ($PSBoundParameters.ContainsKey('BuildProfilePath')) {
                $resolvedProfilePath = Resolve-RecoveryBuildValidationPath `
                    -Path $BuildProfilePath
                $profileFileExists = [System.IO.File]::Exists($resolvedProfilePath)
                $actualProfileHash = $null
                if ($profileFileExists) {
                    $actualProfileHash = Get-RecoveryBuildValidationHash `
                        -LiteralPath $resolvedProfilePath
                }
                $profileHashMatches = $profileFileExists -and
                    $profileRecordValid -and
                    $actualProfileHash -eq $profileHash
                $checks.Add((New-RecoveryBuildValidationCheck `
                            -Name 'BuildProfileSha256' `
                            -Passed $profileHashMatches `
                            -Required $true `
                            -Detail $(if ($profileHashMatches) {
                                    "Build-profile SHA-256 verified: $actualProfileHash"
                                }
                                else {
                                    'Explicit build profile does not match provenance.'
                                })))
            }
        }

        if ($schemaVersion -in @('1.2', '1.3')) {
            $platformVersion = [string](Get-RecoveryBuildValidationProperty `
                -InputObject $manifest -Name 'PlatformVersion')
            $gitCommit = [string](Get-RecoveryBuildValidationProperty `
                -InputObject $manifest -Name 'GitCommit')
            $runtimePayload = @(Get-RecoveryBuildValidationProperty `
                -InputObject $manifest -Name 'RuntimePayload')
            $payloadValid = $runtimePayload.Count -gt 0
            foreach ($payloadFile in $runtimePayload) {
                $relativePath = [string](Get-RecoveryBuildValidationProperty `
                    -InputObject $payloadFile -Name 'RelativePath')
                $payloadHash = [string](Get-RecoveryBuildValidationProperty `
                    -InputObject $payloadFile -Name 'Sha256')
                if ([string]::IsNullOrWhiteSpace($relativePath) -or
                        $relativePath -match '(^|/)\.\.(/|$)' -or
                        $payloadHash -notmatch '^[a-fA-F0-9]{64}$') {
                    $payloadValid = $false
                }
            }
            $identityValid = $platformVersion -match '^\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.-]+)?$' -and
                ([string]::IsNullOrWhiteSpace($gitCommit) -or
                    $gitCommit -match '^[a-fA-F0-9]{40}$')
            $checks.Add((New-RecoveryBuildValidationCheck `
                        -Name 'BuildIdentity' `
                        -Passed $identityValid `
                        -Required $true `
                        -Detail 'Schema 1.2 requires SemVer platform identity and an optional full Git commit ID.'))
            $checks.Add((New-RecoveryBuildValidationCheck `
                        -Name 'RuntimePayloadHashes' `
                        -Passed $payloadValid `
                        -Required $true `
                        -Detail 'Schema 1.2 requires a non-empty runtime payload hash manifest.'))

            $checksumExists = [System.IO.File]::Exists($resolvedChecksum)
            $checksumValid = $false
            if ($checksumExists -and $outputHash) {
                $checksumContent = [System.IO.File]::ReadAllText(
                    $resolvedChecksum
                ).Trim()
                $expectedChecksum = '{0}  {1}' -f `
                    $outputHash, `
                    [System.IO.Path]::GetFileName($resolvedOutput)
                $checksumValid = $checksumContent.Equals(
                    $expectedChecksum,
                    [StringComparison]::OrdinalIgnoreCase
                )
            }
            $checks.Add((New-RecoveryBuildValidationCheck `
                        -Name 'ChecksumSidecar' `
                        -Passed $checksumValid `
                        -Required $true `
                        -Detail $(if ($checksumValid) {
                                "Checksum sidecar verified: $resolvedChecksum"
                            }
                            else {
                                "Checksum sidecar is missing or invalid: $resolvedChecksum"
                            })))
        }
        if ($schemaVersion -eq '1.3') {
            $schemaId = [string](Get-RecoveryBuildValidationProperty `
                -InputObject $manifest -Name 'SchemaId')
            $baselineLanguage = $null
            if ($null -ne $manifestProfile) {
                $baselineLanguage = [string](Get-RecoveryBuildValidationProperty `
                    -InputObject $manifestProfile -Name 'Language')
            }
            $requiredComponents = @(Get-RecoveryBuildValidationProperty `
                -InputObject $manifest -Name 'RequiredComponents')
            $requiredNames = @($requiredComponents | ForEach-Object {
                    [string](Get-RecoveryBuildValidationProperty `
                        -InputObject $_ -Name 'Name')
                })
            $baselineNames = New-Object System.Collections.Generic.List[string]
            foreach ($baseName in @(
                    'WinPE-WMI'
                    'WinPE-NetFX'
                    'WinPE-Scripting'
                    'WinPE-PowerShell'
                    'WinPE-DismCmdlets'
                    'WinPE-StorageWMI'
                )) {
                $baselineNames.Add($baseName)
                $baselineNames.Add(('{0}-{1}' -f $baseName, $baselineLanguage))
            }
            $baselineValid = $schemaId -eq 'winpe-recovery.build-provenance' -and
                $requiredNames.Count -eq $baselineNames.Count
            for ($index = 0;
                    $baselineValid -and $index -lt $baselineNames.Count;
                    $index++) {
                $record = $requiredComponents[$index]
                $identity = [string](Get-RecoveryBuildValidationProperty `
                    -InputObject $record -Name 'PackageIdentity')
                $hash = [string](Get-RecoveryBuildValidationProperty `
                    -InputObject $record -Name 'Sha256')
                $baselineValid = $requiredNames[$index] -eq $baselineNames[$index] -and
                    $identity -match '^.+~.+~(?:amd64|arm64|x86)~.*~\d+\.\d+\.\d+\.\d+$' -and
                    $hash -match '^[a-fA-F0-9]{64}$'
            }
            $checks.Add((New-RecoveryBuildValidationCheck `
                        -Name 'RequiredPowerShellBaseline' `
                        -Passed $baselineValid `
                        -Required $true `
                        -Detail 'Schema 1.3 requires the complete resolved PowerShell package baseline in deterministic order.'))
        }
        if ($PSBoundParameters.ContainsKey('BuildProfilePath') -and
                -not ($schemaVersion -eq '1.1' -or
                    ($schemaVersion -in @('1.2', '1.3') -and
                        $null -ne $manifestProfile))) {
            $checks.Add((New-RecoveryBuildValidationCheck `
                        -Name 'BuildProfileSha256' `
                        -Passed $false `
                        -Required $true `
                        -Detail 'The provenance schema does not record a supported build profile.'))
        }

        $planIdValue = [string](Get-RecoveryBuildValidationProperty `
            -InputObject $manifest `
            -Name 'PlanId')
        $parsedPlanId = [Guid]::Empty
        $planIdValid = [Guid]::TryParse($planIdValue, [ref]$parsedPlanId) -and
            $parsedPlanId -ne [Guid]::Empty
        $checks.Add((New-RecoveryBuildValidationCheck `
                    -Name 'PlanId' `
                    -Passed $planIdValid `
                    -Required $true `
                    -Detail 'Provenance must identify a non-empty build plan GUID.'))

        $builtAtValue = [string](Get-RecoveryBuildValidationProperty `
            -InputObject $manifest `
            -Name 'BuiltAtUtc')
        $parsedBuiltAt = [DateTimeOffset]::MinValue
        $builtAtValid = [DateTimeOffset]::TryParse(
            $builtAtValue,
            [ref]$parsedBuiltAt
        ) -and $parsedBuiltAt.Offset -eq [TimeSpan]::Zero
        $checks.Add((New-RecoveryBuildValidationCheck `
                    -Name 'BuiltAtUtc' `
                    -Passed $builtAtValid `
                    -Required $true `
                    -Detail 'Provenance must contain a parseable UTC build timestamp.'))

        $imageIndexValue = Get-RecoveryBuildValidationProperty `
            -InputObject $manifest `
            -Name 'ImageIndex'
        $parsedImageIndex = 0
        $imageIndexValid = [int]::TryParse(
            [string]$imageIndexValue,
            [ref]$parsedImageIndex
        ) -and $parsedImageIndex -ge 1
        $checks.Add((New-RecoveryBuildValidationCheck `
                    -Name 'ImageIndex' `
                    -Passed $imageIndexValid `
                    -Required $true `
                    -Detail 'Provenance must contain a positive image index.'))

        $manifestSource = Get-RecoveryBuildValidationProperty `
            -InputObject $manifest `
            -Name 'SourceWim'
        $expectedSourceHash = $null
        if ($null -ne $manifestSource) {
            $expectedSourceHash = [string](Get-RecoveryBuildValidationProperty `
                -InputObject $manifestSource `
                -Name 'Sha256')
        }
        $sourceHashRecorded = $expectedSourceHash -match '^[a-fA-F0-9]{64}$'
        $checks.Add((New-RecoveryBuildValidationCheck `
                    -Name 'RecordedSourceSha256' `
                    -Passed $sourceHashRecorded `
                    -Required $true `
                    -Detail 'Provenance must contain a complete source SHA-256.'))

        $manifestOutput = Get-RecoveryBuildValidationProperty `
            -InputObject $manifest `
            -Name 'OutputWim'
        $expectedOutputHash = $null
        if ($null -ne $manifestOutput) {
            $expectedOutputHash = [string](Get-RecoveryBuildValidationProperty `
                -InputObject $manifestOutput `
                -Name 'Sha256')
        }
        $outputHashMatches = -not [string]::IsNullOrWhiteSpace($outputHash) -and
            $outputHash -eq $expectedOutputHash
        $checks.Add((New-RecoveryBuildValidationCheck `
                    -Name 'OutputSha256' `
                    -Passed $outputHashMatches `
                    -Required $true `
                    -Detail $(if ($outputHashMatches) {
                            "Output SHA-256 verified: $outputHash"
                        }
                        else {
                            'Output SHA-256 does not match provenance.'
                        })))

        if ($PSBoundParameters.ContainsKey('SourceWim')) {
            $resolvedSource = Resolve-RecoveryBuildValidationPath -Path $SourceWim
            $sourceExists = [System.IO.File]::Exists($resolvedSource)
            $sourceHash = $null
            if ($sourceExists) {
                $sourceHash = Get-RecoveryBuildValidationHash -LiteralPath $resolvedSource
            }
            $sourceHashMatches = $sourceExists -and
                -not [string]::IsNullOrWhiteSpace($expectedSourceHash) -and
                $sourceHash -eq $expectedSourceHash
            $checks.Add((New-RecoveryBuildValidationCheck `
                        -Name 'SourceSha256' `
                        -Passed $sourceHashMatches `
                        -Required $true `
                        -Detail $(if ($sourceHashMatches) {
                                "Source SHA-256 verified: $sourceHash"
                            }
                            else {
                                'Explicit source WIM does not match provenance.'
                            })))
        }

        $metadataCommandAvailable = Test-RecoveryBuildValidationCommand `
            -Name 'Get-WindowsImage'
        $imageIndexFound = $false
        $metadataDetail = 'Get-WindowsImage is unavailable; cryptographic checks remain valid.'
        if ($metadataCommandAvailable -and $outputExists) {
            try {
                $outputMetadata = Get-RecoveryBuildValidationSourceMetadata `
                    -ImagePath $resolvedOutput
                $imageIndexFound = @(
                    $outputMetadata.Images |
                        Where-Object { $_.ImageIndex -eq $parsedImageIndex }
                ).Count -gt 0
                $metadataDetail = $(if ($imageIndexFound) {
                        "Image index $parsedImageIndex was found in the generated WIM."
                    }
                    else {
                        "Image index $parsedImageIndex was not found in the generated WIM."
                    })
            }
            catch {
                $metadataDetail = $_.Exception.Message
            }
        }
        $checks.Add((New-RecoveryBuildValidationCheck `
                    -Name 'OutputImageIndex' `
                    -Passed $(if ($metadataCommandAvailable) { $imageIndexFound } else { $true }) `
                    -Required $metadataCommandAvailable `
                    -Detail $metadataDetail))
    }

    $failedRequiredChecks = @(
        $checks | Where-Object { $_.Required -and -not $_.Passed }
    )
    return [pscustomobject]@{
        CheckedAtUtc = [DateTime]::UtcNow.ToString('o')
        OutputWim = $resolvedOutput
        OutputSha256 = $outputHash
        ProvenancePath = $resolvedProvenance
        ChecksumPath = $resolvedChecksum
        BuildProfilePath = $(if ($PSBoundParameters.ContainsKey('BuildProfilePath')) {
                Resolve-RecoveryBuildValidationPath -Path $BuildProfilePath
            }
            else {
                $null
            })
        Checks = $checks.ToArray()
        IsValid = $failedRequiredChecks.Count -eq 0
        IsReadOnly = $true
    }
}


Export-ModuleMember -Function @(
    'Test-RecoveryBuildArtifact'
    'Test-RecoveryBuildFreeSpace'
    'Test-RecoveryBuildMountState'
    'Test-RecoveryBuildPrerequisite'
)
