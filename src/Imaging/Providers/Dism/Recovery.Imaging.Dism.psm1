#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$imagingRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$sourceRoot = Split-Path -Parent $imagingRoot
$coreModule = Join-Path $sourceRoot `
    'Core/Operations/Recovery.Core.psd1'
Import-Module $coreModule -ErrorAction Stop
Import-Module (Join-Path $sourceRoot 'Core/Progress/Recovery.Progress.psd1') -ErrorAction Stop

function Get-RecoveryDismImageProperty {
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

function Invoke-RecoveryDismWimInspection {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$ImagePath
    )

    $command = Get-Command -Name 'Get-WindowsImage' -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        throw 'The DISM Get-WindowsImage command is unavailable.'
    }

    $timer = [Diagnostics.Stopwatch]::StartNew()
    Write-Host "[INFO] DISM inspection started: $ImagePath"
    $images = New-Object System.Collections.Generic.List[object]
    $summaries = @(Invoke-RecoveryActivity -Activity 'Inspecting WIM image list' -ScriptBlock {
        param($NativeCommand,$Path)
        & $NativeCommand -ImagePath $Path -ErrorAction Stop
    } -ArgumentList @($command,$ImagePath))
    foreach ($imageSummary in $summaries) {
        $imageIndex = Get-RecoveryDismImageProperty $imageSummary 'ImageIndex'
        if ($null -eq $imageIndex) {
            throw 'DISM returned an image entry without an image index.'
        }
        $details = @(Invoke-RecoveryActivity -Activity "Inspecting WIM image $imageIndex" -ScriptBlock {
            param($NativeCommand,$Path,$Index)
            & $NativeCommand -ImagePath $Path -Index $Index -ErrorAction Stop
        } -ArgumentList @($command,$ImagePath,([int]$imageIndex)))
        if ($details.Count -ne 1) {
            throw "DISM returned $($details.Count) detail records for image index $imageIndex."
        }
        $image = $details[0]
        $images.Add([pscustomobject][ordered]@{
                ImageIndex = $imageIndex
                ImageName = Get-RecoveryDismImageProperty $image 'ImageName'
                ImageDescription = Get-RecoveryDismImageProperty $image 'ImageDescription'
                ImageSizeBytes = Get-RecoveryDismImageProperty $image 'ImageSize'
                Architecture = Get-RecoveryDismImageProperty $image 'Architecture'
                Version = Get-RecoveryDismImageProperty $image 'Version'
                EditionId = Get-RecoveryDismImageProperty $image 'EditionId'
                InstallationType = Get-RecoveryDismImageProperty $image 'InstallationType'
                Languages = @(Get-RecoveryDismImageProperty $image 'Languages')
                CreatedTime = Get-RecoveryDismImageProperty $image 'CreatedTime'
                ModifiedTime = Get-RecoveryDismImageProperty $image 'ModifiedTime'
                WIMBoot = Get-RecoveryDismImageProperty $image 'WIMBoot'
            })
    }

    $timer.Stop()
    Write-Host ('[OK] DISM inspection completed in {0:N2}s; images={1}.' -f `
            $timer.Elapsed.TotalSeconds, $images.Count)
    return [pscustomobject][ordered]@{
        MetadataProvider = 'dism'
        MetadataAvailable = $true
        Images = $images.ToArray()
    }
}

function Invoke-RecoveryDismWimCapture {
    <#
    .SYNOPSIS
    Captures one explicit source root to one explicit new WIM path.

    .DESCRIPTION
    This provider operation owns only the native WIM capture. It does not
    create repository staging, write Image Set metadata, publish content, or
    infer a source or destination.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$SourceRoot,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ImagePath,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ImageName,
        [ValidateSet('Speed','Balanced','Maximum')][string]$Compression = 'Balanced',
        [string]$ScratchDirectory,
        [string]$LogPath
    )

    $resolvedSource = [System.IO.Path]::GetFullPath($SourceRoot)
    $resolvedImage = [System.IO.Path]::GetFullPath($ImagePath)
    if (-not (Test-Path -LiteralPath $resolvedSource -PathType Container)) {
        throw "Explicit capture source root was not found: $resolvedSource"
    }
    if ([System.IO.Path]::GetExtension($resolvedImage) -ine '.wim') {
        throw 'DISM capture currently supports only a single .wim destination.'
    }
    if (Test-Path -LiteralPath $resolvedImage) {
        throw "Capture destination already exists: $resolvedImage"
    }
    $destinationRoot = [System.IO.Path]::GetDirectoryName($resolvedImage)
    if (-not (Test-Path -LiteralPath $destinationRoot -PathType Container)) {
        throw "Capture destination directory was not found: $destinationRoot"
    }
    $command = Get-Command -Name 'New-WindowsImage' -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        throw 'The DISM New-WindowsImage command is unavailable.'
    }

    if ([string]::IsNullOrWhiteSpace($ScratchDirectory)) {
        $ScratchDirectory = Join-Path $destinationRoot '.scratch'
    }
    if ([string]::IsNullOrWhiteSpace($LogPath)) {
        $LogPath = Join-Path $destinationRoot 'capture-dism.log'
    }
    [void][IO.Directory]::CreateDirectory($ScratchDirectory)
    $timer = [Diagnostics.Stopwatch]::StartNew()
    Write-Host "[INFO] DISM capture started: $resolvedSource -> $resolvedImage"
    Write-Host '[INFO] Native DISM progress is shown when available; no percentage is synthesized.'
    $null = & $command `
        -CapturePath $resolvedSource `
        -ImagePath $resolvedImage `
        -Name $ImageName `
        -ScratchDirectory $ScratchDirectory `
        -LogPath $LogPath `
        -CompressionType (@{Speed='None';Balanced='Fast';Maximum='Max'}[$Compression]) `
        -CheckIntegrity `
        -Verify `
        -ErrorAction Stop

    if (-not (Test-Path -LiteralPath $resolvedImage -PathType Leaf)) {
        throw 'DISM returned without creating the explicit capture destination.'
    }
    $item = Get-Item -LiteralPath $resolvedImage -ErrorAction Stop
    $timer.Stop()
    Write-Host ('[OK] DISM capture completed in {0:N2}s; output={1}; bytes={2}.' -f `
            $timer.Elapsed.TotalSeconds, $item.FullName, $item.Length)
    return [pscustomobject][ordered]@{
        ImagePath = $item.FullName
        Format = 'WIM'
        SizeBytes = [UInt64]$item.Length
        ImageIndex = 1
    }
}

function Invoke-RecoveryDismWimApply {
    <#
    .SYNOPSIS
    Applies one explicit WIM index to one explicit, prepared directory.

    .DESCRIPTION
    Owns only the native DISM image application. The caller is responsible for
    stable target selection, confirmation, freshness checks, boot files, and
    evidence. This function never clears, formats, or partitions storage.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ImagePath,
        [Parameter(Mandatory)][ValidateRange(1, [int]::MaxValue)][int]$ImageIndex,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$ApplyPath,
        [string]$ScratchDirectory,
        [string]$LogPath
    )

    $resolvedImage = [System.IO.Path]::GetFullPath($ImagePath)
    $resolvedTarget = [System.IO.Path]::GetFullPath($ApplyPath)
    if (-not (Test-Path -LiteralPath $resolvedImage -PathType Leaf)) {
        throw "Explicit deployment image was not found: $resolvedImage"
    }
    if ([System.IO.Path]::GetExtension($resolvedImage) -ine '.wim') {
        throw 'DISM deployment currently supports only a single .wim source.'
    }
    if (-not (Test-Path -LiteralPath $resolvedTarget -PathType Container)) {
        throw "Explicit deployment target was not found: $resolvedTarget"
    }
    foreach ($item in @(
            (Get-Item -LiteralPath $resolvedImage -Force -ErrorAction Stop)
            (Get-Item -LiteralPath $resolvedTarget -Force -ErrorAction Stop)
        )) {
        if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'The deployment image and target must not be reparse points.'
        }
    }
    if (@(Get-ChildItem -LiteralPath $resolvedTarget -Force -ErrorAction Stop).Count -ne 0) {
        throw 'The prepared Windows target must be empty before image application.'
    }
    $command = Get-Command -Name 'Expand-WindowsImage' -ErrorAction SilentlyContinue
    if ($null -eq $command) {
        throw 'The DISM Expand-WindowsImage command is unavailable.'
    }

    $arguments=@{ImagePath=$resolvedImage;Index=$ImageIndex;ApplyPath=$resolvedTarget;CheckIntegrity=$true;Verify=$true;ErrorAction='Stop'}
    if (-not [string]::IsNullOrWhiteSpace($ScratchDirectory)) {
        if (-not (Test-Path -LiteralPath $ScratchDirectory -PathType Container)) { throw 'Explicit restore scratch directory is missing.' }
        $arguments.ScratchDirectory=$ScratchDirectory
    }
    if (-not [string]::IsNullOrWhiteSpace($LogPath)) { $arguments.LogPath=$LogPath }
    $null=Invoke-RecoveryActivity -Activity 'Applying Windows image' -ScriptBlock {
        param($ApplyCommand,$ApplyArguments)
        # WinPE's native progress repaint can scroll a wall of records. Keep
        # one activity bar; preserve integrity checks, errors and the DISM log.
        $ProgressPreference='SilentlyContinue'
        $null=& $ApplyCommand @ApplyArguments
    } -ArgumentList @($command,$arguments)

    return [pscustomobject][ordered]@{
        ImagePath = $resolvedImage
        ImageIndex = $ImageIndex
        ApplyPath = $resolvedTarget
        Format = 'WIM'
    }
}

function New-RecoveryDismImagingProvider {
    [CmdletBinding()]
    param()

    $available = $null -ne (
        Get-Command -Name 'Get-WindowsImage' -ErrorAction SilentlyContinue
    )
    return New-RecoveryProviderDescriptor `
        -ProviderId 'microsoft.dism' `
        -Name 'Microsoft DISM' `
        -Version '1.0' `
        -Capabilities @(
            New-RecoveryCapability `
                -Name 'InspectWim' `
                -Formats @('WIM') `
                -Cancellation 'Safe'
            New-RecoveryCapability `
                -Name 'CaptureOfflineWindows' `
                -IsMutating $true `
                -Formats @('WIM') `
                -Cancellation 'StageDependent' `
                -Constraints @{ RequiresExistingDestinationDirectory = $true }
            New-RecoveryCapability `
                -Name 'ApplyOfflineWindows' `
                -IsMutating $true `
                -Formats @('WIM') `
                -Cancellation 'StageDependent' `
                -Constraints @{ RequiresEmptyTargetDirectory = $true }
        ) `
        -Constraints @{ Available = $available; Runtime = 'Windows/WinPE' } `
        -Handlers @{
            InspectWim = ${function:Invoke-RecoveryDismWimInspection}
            CaptureOfflineWindows = ${function:Invoke-RecoveryDismWimCapture}
            ApplyOfflineWindows = ${function:Invoke-RecoveryDismWimApply}
        }
}

Export-ModuleMember -Function @(
    'Invoke-RecoveryDismWimCapture'
    'Invoke-RecoveryDismWimApply'
    'Invoke-RecoveryDismWimInspection'
    'New-RecoveryDismImagingProvider'
)
