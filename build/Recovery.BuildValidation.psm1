#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'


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
        throw 'Recovery.ImageManagement must be imported before validation.'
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


function Test-RecoveryBuildPrerequisite {
    <#
    .SYNOPSIS
    Performs read-only preflight checks for a user-supplied source WIM.

    .DESCRIPTION
    Accepts any explicit local WIM path. It hashes and inspects the source,
    validates the requested image index, and checks the Windows, elevation, and
    DISM command prerequisites used by the guarded executor. It never mounts,
    copies, or modifies the source WIM.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [ValidateNotNullOrEmpty()]
        [string]$SourceWim,

        [Parameter(Mandatory)]
        [ValidateRange(1, [int]::MaxValue)]
        [int]$ImageIndex,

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
    if (@($OptionalComponentPath).Count -gt 0) {
        $requiredCommands += 'Add-WindowsPackage'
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

    $components = New-Object System.Collections.Generic.List[object]
    foreach ($componentPath in @($OptionalComponentPath)) {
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
        OptionalComponents = $components.ToArray()
        Checks = $checks.ToArray()
        Ready = $failedRequiredChecks.Count -eq 0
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

        [string]$SourceWim
    )

    $checks = New-Object System.Collections.Generic.List[object]
    $resolvedOutput = Resolve-RecoveryBuildValidationPath -Path $OutputWim
    if ([string]::IsNullOrWhiteSpace($ProvenancePath)) {
        $ProvenancePath = "$resolvedOutput.provenance.json"
    }
    $resolvedProvenance = Resolve-RecoveryBuildValidationPath -Path $ProvenancePath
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
        $schemaValid = $schemaVersion -eq '1.0'
        $checks.Add((New-RecoveryBuildValidationCheck `
                    -Name 'SchemaVersion' `
                    -Passed $schemaValid `
                    -Required $true `
                    -Detail "Expected 1.0; found '$schemaVersion'."))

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
        Checks = $checks.ToArray()
        IsValid = $failedRequiredChecks.Count -eq 0
        IsReadOnly = $true
    }
}


Export-ModuleMember -Function @(
    'Test-RecoveryBuildArtifact'
    'Test-RecoveryBuildPrerequisite'
)
