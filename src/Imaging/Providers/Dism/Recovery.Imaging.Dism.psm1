#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$imagingRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$sourceRoot = Split-Path -Parent $imagingRoot
$coreModule = Join-Path $sourceRoot `
    'Core/Operations/Recovery.Core.psd1'
Import-Module $coreModule -ErrorAction Stop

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

    $images = New-Object System.Collections.Generic.List[object]
    foreach ($imageSummary in @(& $command -ImagePath $ImagePath -ErrorAction Stop)) {
        $imageIndex = Get-RecoveryDismImageProperty $imageSummary 'ImageIndex'
        if ($null -eq $imageIndex) {
            throw 'DISM returned an image entry without an image index.'
        }
        $details = @(& $command `
                -ImagePath $ImagePath `
                -Index ([int]$imageIndex) `
                -ErrorAction Stop)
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

    return [pscustomobject][ordered]@{
        MetadataProvider = 'dism'
        MetadataAvailable = $true
        Images = $images.ToArray()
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
        ) `
        -Constraints @{ Available = $available; Runtime = 'Windows/WinPE' } `
        -Handlers @{ InspectWim = ${function:Invoke-RecoveryDismWimInspection} }
}

Export-ModuleMember -Function @(
    'Invoke-RecoveryDismWimInspection'
    'New-RecoveryDismImagingProvider'
)
