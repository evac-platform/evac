#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repositoryRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $repositoryRoot `
        'src/ImageManagement/Recovery.ImageManagement.psd1') -ErrorAction Stop
Import-Module (Join-Path $PSScriptRoot 'Recovery.BuildPlanning.psd1') `
    -ErrorAction Stop
Import-Module (Join-Path $PSScriptRoot 'Recovery.BuildElevationBroker.psm1') `
    -Force -ErrorAction Stop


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

    $identity = $null
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $principal = New-Object Security.Principal.WindowsPrincipal($identity)
        return $principal.IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator
        )
    }
    catch {
        Write-Verbose "Administrator detection failed: $($_.Exception.GetType().FullName): $($_.Exception.Message)"
        return $false
    }
    finally {
        if ($null -ne $identity) {
            $identity.Dispose()
        }
    }
}


function Get-RecoveryBuildValidationContext {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [bool]$AdministratorRole,

        [Parameter(Mandatory)]
        [string]$SourceWim,

        [string]$BaseWim
    )

    $identityName = $null
    $identityError = $null
    $parentProcessId = $null
    try {
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        try {
            $identityName = $identity.Name
        }
        finally { $identity.Dispose() }
    }
    catch { $identityError = $_.Exception.Message }
    if ($env:OS -eq 'Windows_NT') {
        try {
            $parentProcessId = (Get-CimInstance Win32_Process `
                    -Filter "ProcessId = $PID" -ErrorAction Stop).ParentProcessId
        }
        catch { Write-Verbose "Parent process lookup failed: $($_.Exception.Message)" }
    }
    $imageCommand = Get-Command Get-WindowsImage -ErrorAction SilentlyContinue
    $dismCommand = Get-Command dism.exe -ErrorAction SilentlyContinue
    return [pscustomobject]@{
        ProcessId = $PID
        ParentProcessId = $parentProcessId
        PowerShellEdition = [string]$PSVersionTable.PSEdition
        PowerShellVersion = [string]$PSVersionTable.PSVersion
        Is64BitProcess = [Environment]::Is64BitProcess
        Is64BitOperatingSystem = [Environment]::Is64BitOperatingSystem
        WindowsIdentity = $identityName
        AdministratorRole = $AdministratorRole
        IdentityError = $identityError
        GetWindowsImage = @($imageCommand | Select-Object Name, CommandType, Source, Version)
        ResolvedDismModule = @($imageCommand | ForEach-Object { $_.Module } |
                Select-Object Name, Path, Version)
        AvailableDismModules = @(Get-Module Dism -ListAvailable |
                Select-Object Name, Path, Version)
        DismExecutable = @($dismCommand | Select-Object Name, Path, Version)
        SourceWim = $SourceWim
        BaseWim = $BaseWim
    }
}


function ConvertTo-RecoveryBuildValidationErrorEvidence {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][System.Management.Automation.ErrorRecord]$ErrorRecord)

    $commandName = $null
    if ($null -ne $ErrorRecord.InvocationInfo -and
            $null -ne $ErrorRecord.InvocationInfo.MyCommand) {
        $nameProperty = $ErrorRecord.InvocationInfo.MyCommand.PSObject.Properties['Name']
        if ($null -ne $nameProperty) { $commandName = [string]$nameProperty.Value }
    }
    return [pscustomobject][ordered]@{
        ExceptionType = $ErrorRecord.Exception.GetType().FullName
        Message = $ErrorRecord.Exception.Message
        FullyQualifiedErrorId = [string]$ErrorRecord.FullyQualifiedErrorId
        Command = $commandName
        ScriptStackTrace = [string]$ErrorRecord.ScriptStackTrace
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

    return Get-RecoveryBrokerWimMetadata -ImagePath $ImagePath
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


function Get-RecoveryBuildValidationCommandVersion {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Name
    )

    $command = Get-Command -Name $Name -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        return $null
    }
    if (-not [string]::IsNullOrWhiteSpace([string]$command.Source) -and
            [System.IO.File]::Exists([string]$command.Source)) {
        try {
            $versionInfo = [Diagnostics.FileVersionInfo]::GetVersionInfo(
                [string]$command.Source
            )
            if (-not [string]::IsNullOrWhiteSpace($versionInfo.FileVersion)) {
                return $versionInfo.FileVersion
            }
        }
        catch {
            # Fall back to command metadata below.
        }
    }
    if ($null -ne $command.Version) {
        return [string]$command.Version
    }
    return $null
}


function Test-RecoveryBuildValidationPowerShell51 {
    [CmdletBinding()]
    param()

    return $PSVersionTable.PSEdition -eq 'Desktop' -and
        $PSVersionTable.PSVersion.Major -eq 5 -and
        $PSVersionTable.PSVersion.Minor -eq 1
}


function Get-RecoveryInstalledAdkVersion {
    [CmdletBinding()]
    param (
        [string]$AdkRoot
    )

    if (-not (Test-RecoveryBuildValidationWindows)) {
        return $null
    }

    $uninstallRoots = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($uninstallRoot in $uninstallRoots) {
        try {
            foreach ($entry in @(Get-ItemProperty `
                        -Path $uninstallRoot `
                        -ErrorAction SilentlyContinue)) {
                $displayName = [string](Get-RecoveryBuildValidationProperty `
                    -InputObject $entry `
                    -Name 'DisplayName')
                if ($displayName -notlike
                        'Windows Assessment and Deployment Kit*') {
                    continue
                }
                if ($displayName -like '*Preinstallation Environment*') {
                    continue
                }
                $installLocation = [string](Get-RecoveryBuildValidationProperty `
                    -InputObject $entry `
                    -Name 'InstallLocation')
                if (-not [string]::IsNullOrWhiteSpace($AdkRoot) -and
                        -not [string]::IsNullOrWhiteSpace($installLocation)) {
                    $installedRoot = Resolve-RecoveryBuildValidationPath `
                        -Path $installLocation
                    if (-not $installedRoot.TrimEnd('\').Equals(
                            $AdkRoot.TrimEnd('\'),
                            [StringComparison]::OrdinalIgnoreCase
                        )) {
                        continue
                    }
                }
                $version = [string](Get-RecoveryBuildValidationProperty `
                    -InputObject $entry `
                    -Name 'DisplayVersion')
                if ($version -match '^\d+\.\d+\.\d+\.\d+$') {
                    return $version
                }
            }
        }
        catch {
            # A missing registry provider or inaccessible uninstall key is
            # reported as an unknown version by the qualification checks.
        }
    }
    return $null
}


function Resolve-RecoveryAdkEnvironment {
    <#
    .SYNOPSIS
    Resolves the canonical ADK and WinPE paths without relying on PATH.
    #>
    [CmdletBinding()]
    param (
        [string]$AdkRoot,

        [ValidateSet('amd64', 'arm64')]
        [string]$Architecture = 'amd64',

        [ValidatePattern('^[a-z]{2}-[A-Z]{2}$')]
        [string]$Language = 'en-US'
    )

    $discovery = 'Explicit'
    if ([string]::IsNullOrWhiteSpace($AdkRoot)) {
        $programFilesX86 = [Environment]::GetEnvironmentVariable(
            'ProgramFiles(x86)'
        )
        if ([string]::IsNullOrWhiteSpace($programFilesX86)) {
            $AdkRoot = Join-Path `
                ([System.IO.Path]::GetPathRoot((Get-Location).ProviderPath)) `
                'Program Files (x86)/Windows Kits/10/Assessment and Deployment Kit'
        }
        else {
            $AdkRoot = Join-Path `
                $programFilesX86 `
                'Windows Kits/10/Assessment and Deployment Kit'
        }
        $discovery = 'CanonicalProgramFiles'
    }

    $resolvedAdkRoot = Resolve-RecoveryBuildValidationPath -Path $AdkRoot
    $winPeRoot = Join-Path $resolvedAdkRoot 'Windows Preinstallation Environment'
    $architectureRoot = Join-Path $winPeRoot $Architecture
    $optionalComponentRoot = Join-Path $architectureRoot 'WinPE_OCs'
    $baseWim = Join-Path `
        (Join-Path $architectureRoot $Language.ToLowerInvariant()) `
        'winpe.wim'

    return [pscustomobject][ordered]@{
        Discovery = $discovery
        AdkRoot = $resolvedAdkRoot
        DetectedAdkVersion = Get-RecoveryInstalledAdkVersion `
            -AdkRoot $resolvedAdkRoot
        WinPERoot = $winPeRoot
        Architecture = $Architecture
        ArchitectureRoot = $architectureRoot
        Language = $Language
        BaseWim = $baseWim
        OptionalComponentRoot = $optionalComponentRoot
        CopypePath = Join-Path $winPeRoot 'copype.cmd'
        MakeWinPEMediaPath = Join-Path $winPeRoot 'MakeWinPEMedia.cmd'
    }
}


function Format-RecoveryBuildQualificationReport {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory, ValueFromPipeline)]
        [object]$InputObject
    )

    process {
        $lines = New-Object System.Collections.Generic.List[string]
        $lines.Add('WinPE Recovery build environment qualification')
        $lines.Add(('Checked: {0}' -f $InputObject.CheckedAtUtc))
        $lines.Add(('Overall: {0}' -f $(if ($InputObject.Ready) {
                        'PASS'
                    }
                    else {
                        'FAIL'
                    })))
        $categories = [ordered]@{
            'Host' = @('WindowsPowerShell51', 'WindowsHost', 'ElevationBroker')
            'ADK' = @('AdkRoot', 'AdkVersionMatchesProfile')
            'WinPE runtime' = @(
                'WinPEAddon',
                'WinPEArchitectureRoot',
                'WinPEOptionalComponentRoot',
                'BaseWinPEWim',
                'BaseWinPEWimReadable',
                'RequiredPackageCompatibility',
                'OptionalComponent:'
            )
            'Required tools' = @('Command:', 'Tool:', 'DismFunctional')
            'Source WIM' = @(
                'SourceWimExists',
                'SourceWimExtension',
                'SourceWimReadable',
                'ImageMetadataAvailable',
                'ImageIndexExists',
                'BuildProfileImageCompatibility'
            )
            'Repository' = @('RepositoryPrerequisites')
        }
        $reportedNames = New-Object `
            'System.Collections.Generic.HashSet[string]' `
            ([StringComparer]::OrdinalIgnoreCase)
        foreach ($category in $categories.GetEnumerator()) {
            $categoryChecks = @($InputObject.Checks | Where-Object {
                    $name = [string]$_.Name
                    @($category.Value | Where-Object {
                            $name.StartsWith(
                                [string]$_,
                                [StringComparison]::OrdinalIgnoreCase
                            )
                        }).Count -gt 0
                })
            if ($categoryChecks.Count -eq 0) {
                continue
            }
            $categoryPassed = @($categoryChecks | Where-Object {
                    $_.Required -and -not $_.Passed
                }).Count -eq 0
            $lines.Add(('{0}: {1}' -f `
                        $category.Key,
                        $(if ($categoryPassed) { 'PASS' } else { 'FAIL' })))
            foreach ($check in $categoryChecks) {
                [void]$reportedNames.Add([string]$check.Name)
                $state = if ($check.Passed) { 'PASS' } else { 'FAIL' }
                $lines.Add(('  [{0}] {1} - {2}' -f `
                            $state, $check.Name, $check.Detail))
            }
        }
        foreach ($check in @($InputObject.Checks | Where-Object {
                    -not $reportedNames.Contains([string]$_.Name)
                })) {
            $state = if ($check.Passed) { 'PASS' } else { 'FAIL' }
            $lines.Add(('[{0}] {1} - {2}' -f `
                        $state, $check.Name, $check.Detail))
        }
        return $lines.ToArray()
    }
}


function Get-RecoveryBuildValidationPackageMetadata {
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
    validates the requested image index, and checks Windows PowerShell 5.1,
    Windows, the WinPE elevation broker, and DISM prerequisites used by the
    guarded executor.
    When supplied, a resolved build profile adds WIM compatibility and
    required-CAB checks. An ADK environment adds canonical ADK, WinPE add-on,
    base-WIM, and tool checks without relying on PATH. The function never
    mounts, copies, or modifies the source WIM.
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

        [object]$AdkEnvironment,

        [string[]]$OptionalComponentPath = @()
    )

    $checks = New-Object System.Collections.Generic.List[object]
    $operationErrors = New-Object System.Collections.Generic.List[object]
    $sourceMetadata = $null
    $resolvedSource = Resolve-RecoveryBuildValidationPath -Path $SourceWim
    $isWindows = Test-RecoveryBuildValidationWindows
    $isAdministrator = $isWindows -and
        (Test-RecoveryBuildValidationAdministrator)
    $baseWim = if ($null -ne $AdkEnvironment) {
        [string]$AdkEnvironment.BaseWim
    }
    else {
        $null
    }
    $executionContextEvidence = Get-RecoveryBuildValidationContext `
        -AdministratorRole $isAdministrator `
        -SourceWim $resolvedSource `
        -BaseWim $baseWim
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
            $operationErrors.Add((ConvertTo-RecoveryBuildValidationErrorEvidence $_))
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
                        'The WinPE elevation broker returned source image metadata.'
                    }
                    else {
                        $inspectionErrors = @(if ($null -ne $sourceMetadata) {
                            Get-RecoveryBuildValidationProperty $sourceMetadata 'InspectionErrors'
                        })
                        'Source image metadata is required before execution. ' +
                            (($inspectionErrors | Where-Object { $null -ne $_ } |
                                ForEach-Object { $_.TechnicalDetails }) -join '; ')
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

    $brokerAvailable = Test-RecoveryElevationBrokerAvailable
    $isPowerShell51 = Test-RecoveryBuildValidationPowerShell51
    $checks.Add((New-RecoveryBuildValidationCheck `
                -Name 'WindowsPowerShell51' `
                -Passed $isPowerShell51 `
                -Required $true `
                -Detail $(if ($isPowerShell51) {
                        'Windows PowerShell 5.1 is active.'
                    }
                    else {
                        'Build qualification requires Windows PowerShell 5.1 Desktop edition.'
                    })))
    $checks.Add((New-RecoveryBuildValidationCheck `
                -Name 'WindowsHost' `
                -Passed $isWindows `
                -Required $true `
                -Detail 'Image execution requires Windows.'))
    $checks.Add((New-RecoveryBuildValidationCheck `
                -Name 'ElevationBroker' `
                -Passed $brokerAvailable `
                -Required $true `
                -Detail $(if ($brokerAvailable) {
                        'The WinPE elevation broker client is installed; no elevated session is required.'
                    }
                    else {
                        "Image execution requires the WinPE elevation broker client (see broker/README.md); install it once with broker/Install-CodexWinPEElevationBroker.ps1.$(if ($isAdministrator) { ' This session is elevated, but DISM cmdlets are no longer called directly.' })"
                    })))

    $repositoryPrerequisites = @(
        (Join-Path $repositoryRoot 'launcher/Start-Recovery.ps1')
        (Join-Path $repositoryRoot 'src')
        (Join-Path $PSScriptRoot 'profiles/WinPE-Recovery.amd64.psd1')
    )
    $repositoryReady = @($repositoryPrerequisites | Where-Object {
            -not (Test-Path -LiteralPath $_)
        }).Count -eq 0
    $checks.Add((New-RecoveryBuildValidationCheck `
                -Name 'RepositoryPrerequisites' `
                -Passed $repositoryReady `
                -Required $true `
                -Detail $(if ($repositoryReady) {
                        'Launcher, runtime source, and pinned build profile are present.'
                    }
                    else {
                        'Launcher, runtime source, or pinned build profile is missing.'
                    })))

    $checks.Add((New-RecoveryBuildValidationCheck `
                -Name 'Command:dism.exe' `
                -Passed (Test-RecoveryBuildValidationCommand -Name 'dism.exe') `
                -Required $true `
                -Detail 'dism.exe backs every WinPE elevation broker operation.'))

    $dismFunctional = $metadataAvailable
    $checks.Add((New-RecoveryBuildValidationCheck `
                -Name 'DismFunctional' `
                -Passed $dismFunctional `
                -Required $true `
                -Detail $(if ($dismFunctional) {
                        'DISM inspected the explicitly selected source WIM.'
                    }
                    else {
                        'DISM must be available (via the elevation broker or an elevated session) and able to inspect the source WIM.'
                    })))

    if ($null -ne $AdkEnvironment) {
        $adkChecks = @(
            [pscustomobject]@{
                Name = 'AdkRoot'
                Path = [string]$AdkEnvironment.AdkRoot
                IsDirectory = $true
            }
            [pscustomobject]@{
                Name = 'WinPEAddon'
                Path = [string]$AdkEnvironment.WinPERoot
                IsDirectory = $true
            }
            [pscustomobject]@{
                Name = 'WinPEArchitectureRoot'
                Path = [string]$AdkEnvironment.ArchitectureRoot
                IsDirectory = $true
            }
            [pscustomobject]@{
                Name = 'WinPEOptionalComponentRoot'
                Path = [string]$AdkEnvironment.OptionalComponentRoot
                IsDirectory = $true
            }
            [pscustomobject]@{
                Name = 'BaseWinPEWim'
                Path = [string]$AdkEnvironment.BaseWim
                IsDirectory = $false
            }
            [pscustomobject]@{
                Name = 'Tool:copype.cmd'
                Path = [string]$AdkEnvironment.CopypePath
                IsDirectory = $false
            }
            [pscustomobject]@{
                Name = 'Tool:MakeWinPEMedia.cmd'
                Path = [string]$AdkEnvironment.MakeWinPEMediaPath
                IsDirectory = $false
            }
        )
        foreach ($adkCheck in $adkChecks) {
            $exists = if ($adkCheck.IsDirectory) {
                [System.IO.Directory]::Exists($adkCheck.Path)
            }
            else {
                [System.IO.File]::Exists($adkCheck.Path)
            }
            $checks.Add((New-RecoveryBuildValidationCheck `
                        -Name $adkCheck.Name `
                        -Passed $exists `
                        -Required $true `
                        -Detail $(if ($exists) {
                                "Resolved directly from the ADK installation: $($adkCheck.Path)"
                            }
                            else {
                                "Required ADK/WinPE path was not found: $($adkCheck.Path)"
                            })))
        }

        $expectedAdkVersion = if ($null -ne $BuildProfile) {
            [string]$BuildProfile.AdkVersion
        }
        else {
            $null
        }
        $detectedAdkVersion = [string]$AdkEnvironment.DetectedAdkVersion
        $adkVersionMatches = -not [string]::IsNullOrWhiteSpace(
            $expectedAdkVersion
        ) -and $detectedAdkVersion -eq $expectedAdkVersion
        $checks.Add((New-RecoveryBuildValidationCheck `
                    -Name 'AdkVersionMatchesProfile' `
                    -Passed $adkVersionMatches `
                    -Required $true `
                    -Detail $(if ($adkVersionMatches) {
                            "Detected pinned ADK version $detectedAdkVersion."
                        }
                        elseif ([string]::IsNullOrWhiteSpace($detectedAdkVersion)) {
                            "Unable to detect the installed ADK version; profile requires '$expectedAdkVersion'."
                        }
                        else {
                            "Detected ADK '$detectedAdkVersion'; profile requires '$expectedAdkVersion'."
                        })))

        $baseMetadata = $null
        $baseWimReadable = $false
        $baseWimDetail = 'The base WinPE WIM was not found.'
        if ([System.IO.File]::Exists([string]$AdkEnvironment.BaseWim)) {
            try {
                $baseMetadata = if ($resolvedSource.Equals(
                        [string]$AdkEnvironment.BaseWim,
                        [StringComparison]::OrdinalIgnoreCase
                    )) {
                    $sourceMetadata
                }
                else {
                    Get-RecoveryBuildValidationSourceMetadata `
                        -ImagePath ([string]$AdkEnvironment.BaseWim)
                }
                $baseWimReadable = $null -ne $baseMetadata -and
                    [bool]$baseMetadata.MetadataAvailable -and
                    @($baseMetadata.Images).Count -gt 0
                $baseWimDetail = if ($baseWimReadable) {
                    'The WinPE elevation broker successfully inspected the base WinPE WIM.'
                }
                else {
                    $inspectionErrors = @(if ($null -ne $baseMetadata) {
                        Get-RecoveryBuildValidationProperty $baseMetadata 'InspectionErrors'
                    })
                    'No readable image metadata was returned for the base WinPE WIM. ' +
                        (($inspectionErrors | Where-Object { $null -ne $_ } |
                            ForEach-Object { $_.TechnicalDetails }) -join '; ')
                }
            }
            catch {
                $operationErrors.Add((ConvertTo-RecoveryBuildValidationErrorEvidence $_))
                $baseWimDetail = $_.Exception.Message
            }
        }
        $checks.Add((New-RecoveryBuildValidationCheck `
                    -Name 'BaseWinPEWimReadable' `
                    -Passed $baseWimReadable `
                    -Required $true `
                    -Detail $baseWimDetail))

        $baseWimCompatible = $false
        $baseCompatibilityDetail =
            'Readable base WinPE metadata is required for profile validation.'
        if ($baseWimReadable -and $null -ne $BuildProfile) {
            try {
                Assert-RecoveryBuildProfileImage `
                    -BuildProfile $BuildProfile `
                    -Image @($baseMetadata.Images)[0]
                $baseWimCompatible = $true
                $baseCompatibilityDetail =
                    "Base WinPE WIM matches profile '$($BuildProfile.Id)'."
            }
            catch {
                $baseCompatibilityDetail = $_.Exception.Message
            }
        }
        $checks.Add((New-RecoveryBuildValidationCheck `
                    -Name 'BaseWinPEWimProfileCompatibility' `
                    -Passed $baseWimCompatible `
                    -Required $true `
                    -Detail $baseCompatibilityDetail))
    }

    if ($null -ne $BuildProfile) {
        $packageMetadataValid = $false
        $packageMetadataDetail = 'Package metadata inspection requires Windows.'
        if ($isWindows) {
            try {
                Test-RecoveryBuildProfilePackages -BuildProfile $BuildProfile
                $packageMetadataValid = $true
                $packageMetadataDetail = 'Every required CAB identity, architecture, language, and version matches the selected profile.'
            }
            catch {
                $operationErrors.Add((ConvertTo-RecoveryBuildValidationErrorEvidence $_))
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
    $componentRecords = @()
    if ($null -ne $BuildProfile) {
        $componentRecords += @($BuildProfile.OptionalComponents | ForEach-Object {
                $componentName = [string](Get-RecoveryBuildValidationProperty `
                    -InputObject $_ `
                    -Name 'Name')
                if ([string]::IsNullOrWhiteSpace($componentName)) {
                    $componentName = [System.IO.Path]::GetFileName(
                        [string]$_.Path
                    )
                }
                [pscustomobject]@{
                    Name = $componentName
                    Path = [string]$_.Path
                }
            })
    }
    $componentRecords += @($OptionalComponentPath | ForEach-Object {
            [pscustomobject]@{
                Name = [System.IO.Path]::GetFileName([string]$_)
                Path = [string]$_
            }
        })
    foreach ($componentRecord in $componentRecords) {
        $resolvedComponent = Resolve-RecoveryBuildValidationPath `
            -Path $componentRecord.Path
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
                    -Name "OptionalComponent:$($componentRecord.Name)" `
                    -Passed $componentValid `
                    -Required $true `
                    -Detail 'Optional components must be existing .cab files supplied by the operator.'))
    }

    $failedRequiredChecks = @(
        $checks | Where-Object { $_.Required -and -not $_.Passed }
    )
    return [pscustomobject]@{
        SchemaId = 'winpe-recovery.build-environment-qualification'
        SchemaVersion = '1.0'
        CheckedAtUtc = [DateTime]::UtcNow.ToString('o')
        Host = [pscustomobject][ordered]@{
            OperatingSystem = [Environment]::OSVersion.VersionString
            PowerShellEdition = [string]$PSVersionTable.PSEdition
            PowerShellVersion = [string]$PSVersionTable.PSVersion
            DismVersion = Get-RecoveryBuildValidationCommandVersion `
                -Name 'dism.exe'
        }
        SourceWim = $resolvedSource
        ExecutionContext = $executionContextEvidence
        OperationErrors = $operationErrors.ToArray()
        SourceMetadata = $sourceMetadata
        ImageIndex = $ImageIndex
        BuildProfile = $BuildProfile
        AdkEnvironment = $AdkEnvironment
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

    $result = Invoke-RecoveryElevationBrokerOperation `
        -Operation 'Get-MountedWim' `
        -TimeoutSeconds 300
    return ConvertFrom-RecoveryDismMountedImageList -DismOutput @($result.Output)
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
    $providerAvailable = Test-RecoveryElevationBrokerAvailable
    $inspectionAvailable = $providerAvailable
    $matching = @()
    if ($providerAvailable) {
        try {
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
        catch {
            $inspectionAvailable = $false
            $matching = @()
        }
    }

    return [pscustomobject][ordered]@{
        MountPath = $resolvedMount
        InspectionAvailable = $inspectionAvailable
        HasAbandonedMount = $matching.Count -gt 0
        Passed = $matching.Count -eq 0
        Guidance = if ($matching.Count -gt 0) {
            "Inspect the mounted image and, only if safe, discard it via the WinPE elevation broker: & 'C:\ProgramData\CodexWinPEElevation\Client\Invoke-ElevatedWinPE.ps1' -Operation Dismount-Wim-Discard -MountPath '$resolvedMount'."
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
                $requiredNames.Count -ge $baselineNames.Count -and
                @($requiredNames | Select-Object -Unique).Count -eq $requiredNames.Count
            for ($index = 0;
                    $baselineValid -and $index -lt $requiredNames.Count;
                    $index++) {
                $record = $requiredComponents[$index]
                $identity = [string](Get-RecoveryBuildValidationProperty `
                    -InputObject $record -Name 'PackageIdentity')
                $hash = [string](Get-RecoveryBuildValidationProperty `
                    -InputObject $record -Name 'Sha256')
                $nameValid = if ($index -lt $baselineNames.Count) {
                    $requiredNames[$index] -eq $baselineNames[$index]
                } else { $requiredNames[$index] -match '^WinPE-[A-Za-z0-9-]+$' }
                $baselineValid = $nameValid -and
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

        $builtAtValue = Get-RecoveryBuildValidationProperty `
            -InputObject $manifest `
            -Name 'BuiltAtUtc'
        $builtAtValid = $false
        if ($builtAtValue -is [DateTimeOffset]) {
            $builtAtValid = $builtAtValue.Offset -eq [TimeSpan]::Zero
        }
        elseif ($builtAtValue -is [DateTime]) {
            # PowerShell 7.5+ may materialize ISO JSON timestamps as DateTime
            # values, while Windows PowerShell 5.1 retains the JSON string.
            $builtAtValid = $builtAtValue.Kind -eq [DateTimeKind]::Utc
        }
        else {
            $parsedBuiltAt = [DateTimeOffset]::MinValue
            $builtAtValid = [DateTimeOffset]::TryParse(
                [string]$builtAtValue,
                [ref]$parsedBuiltAt
            ) -and $parsedBuiltAt.Offset -eq [TimeSpan]::Zero
        }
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
        $metadataInspectionAvailable = $false
        $imageIndexFound = $false
        $metadataDetail = 'Get-WindowsImage is unavailable; cryptographic checks remain valid.'
        if ($metadataCommandAvailable -and $outputExists) {
            try {
                $outputMetadata = Get-RecoveryBuildValidationSourceMetadata `
                    -ImagePath $resolvedOutput
                $metadataInspectionAvailable = [bool]$outputMetadata.MetadataAvailable
                if ($metadataInspectionAvailable) {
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
                else {
                    $inspectionMessages = @(
                        $outputMetadata.InspectionErrors |
                            ForEach-Object { [string]$_.TechnicalDetails } |
                            Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
                    )
                    $metadataDetail = if ($inspectionMessages.Count -gt 0) {
                        'WIM metadata inspection was unavailable: {0}' -f `
                            (($inspectionMessages -join ' ') -replace '[\r\n]+', ' ').Trim()
                    }
                    else {
                        'WIM metadata inspection was unavailable; cryptographic checks remain valid.'
                    }
                }
            }
            catch {
                $metadataDetail = 'WIM metadata inspection was unavailable: {0}' -f `
                    $_.Exception.Message
            }
        }
        $checks.Add((New-RecoveryBuildValidationCheck `
                    -Name 'OutputImageIndex' `
                    -Passed $(if ($metadataInspectionAvailable) { $imageIndexFound } else { $true }) `
                    -Required $metadataInspectionAvailable `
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
    'Format-RecoveryBuildQualificationReport'
    'Resolve-RecoveryAdkEnvironment'
    'Test-RecoveryBuildArtifact'
    'Test-RecoveryBuildFreeSpace'
    'Test-RecoveryBuildMountState'
    'Test-RecoveryBuildPrerequisite'
)
