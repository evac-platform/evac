#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$srcRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $srcRoot 'Core/Operations/Recovery.Core.psd1') `
    -ErrorAction Stop


function Get-RecoveryLayoutProperty {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$InputObject,
        [Parameter(Mandatory)][string]$Name
    )

    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) {
        return $null
    }
    return $property.Value
}


function Assert-RecoveryLayoutStableIdentity {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][string]$Identity,
        [Parameter(Mandatory)][string]$Kind
    )

    if ([string]::IsNullOrWhiteSpace($Identity) -or
            $Identity -match '^\d+$' -or
            $Identity -match '^[A-Za-z]:?[\\/]?$') {
        throw "$Kind must be a stable identity, not a disk number or drive letter."
    }
}


function Get-RecoveryLayoutSha256 {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][string]$Value)

    $algorithm = [Security.Cryptography.SHA256]::Create()
    try {
        $bytes = [Text.Encoding]::UTF8.GetBytes($Value)
        return ([BitConverter]::ToString(
                $algorithm.ComputeHash($bytes)
            )).Replace('-', '').ToLowerInvariant()
    }
    finally {
        $algorithm.Dispose()
    }
}


function Get-RecoveryDiskSnapshotFingerprint {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$DiskSnapshot)

    $normalizedPartitions = @(
        @(Get-RecoveryLayoutProperty `
                -InputObject $DiskSnapshot `
                -Name 'Partitions') |
            Sort-Object -Property @{ Expression = {
                    [UInt64](Get-RecoveryLayoutProperty $_ 'OffsetBytes')
                } }, @{ Expression = {
                    [string](Get-RecoveryLayoutProperty $_ 'StableId')
                } } |
            ForEach-Object {
                [pscustomobject][ordered]@{
                    StableId = [string](Get-RecoveryLayoutProperty $_ 'StableId')
                    OffsetBytes = [UInt64](Get-RecoveryLayoutProperty $_ 'OffsetBytes')
                    SizeBytes = [UInt64](Get-RecoveryLayoutProperty $_ 'SizeBytes')
                    Type = [string](Get-RecoveryLayoutProperty $_ 'Type')
                }
            }
    )
    $normalized = [pscustomobject][ordered]@{
        StableId = [string](Get-RecoveryLayoutProperty $DiskSnapshot 'StableId')
        SizeBytes = [UInt64](Get-RecoveryLayoutProperty $DiskSnapshot 'SizeBytes')
        PartitionStyle = [string](Get-RecoveryLayoutProperty `
            $DiskSnapshot `
            'PartitionStyle')
        IsBoot = Get-RecoveryLayoutProperty $DiskSnapshot 'IsBoot'
        IsSystem = Get-RecoveryLayoutProperty $DiskSnapshot 'IsSystem'
        IsReadOnly = Get-RecoveryLayoutProperty $DiskSnapshot 'IsReadOnly'
        IsOffline = Get-RecoveryLayoutProperty $DiskSnapshot 'IsOffline'
        Partitions = $normalizedPartitions
    }
    return Get-RecoveryLayoutSha256 `
        -Value ($normalized | ConvertTo-Json -Depth 8 -Compress)
}


function Get-RecoveryDesiredLayoutFingerprint {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$DesiredLayout)

    $partitions = @(
        @($DesiredLayout.Partitions) |
            Sort-Object -Property Order |
            ForEach-Object {
                [pscustomobject][ordered]@{
                    Order = [int]$_.Order
                    Role = [string]$_.Role
                    SizeBytes = [UInt64]$_.SizeBytes
                    Filesystem = [string]$_.Filesystem
                }
            }
    )
    $normalized = [pscustomobject][ordered]@{
        SchemaId = [string]$DesiredLayout.SchemaId
        SchemaVersion = [string]$DesiredLayout.SchemaVersion
        ImageSetId = [string]$DesiredLayout.ImageSetId
        LayoutKind = [string]$DesiredLayout.LayoutKind
        BootMode = [string]$DesiredLayout.BootMode
        PartitionStyle = [string]$DesiredLayout.PartitionStyle
        Partitions = $partitions
    }
    return Get-RecoveryLayoutSha256 `
        -Value ($normalized | ConvertTo-Json -Depth 8 -Compress)
}


function Get-RecoveryLayoutRoleContract {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][string]$Role)

    switch ($Role) {
        'EFI' {
            return [pscustomobject]@{
                GptType = '{c12a7328-f81f-11d2-ba4b-00a0c93ec93b}'
                Filesystem = 'FAT32'
                Format = $true
            }
        }
        'MSR' {
            return [pscustomobject]@{
                GptType = '{e3c9e316-0b5c-4db8-817d-f92df00215ae}'
                Filesystem = $null
                Format = $false
            }
        }
        'Windows' {
            return [pscustomobject]@{
                GptType = '{ebd0a0a2-b9e5-4433-87c0-68b6b72699c7}'
                Filesystem = 'NTFS'
                Format = $true
            }
        }
        'WinRE' {
            return [pscustomobject]@{
                GptType = '{de94bba4-06d1-4d40-a16a-bfd50179d6ac}'
                Filesystem = 'NTFS'
                Format = $true
            }
        }
        default {
            throw "Unsupported bare-metal partition role: $Role"
        }
    }
}


function Assert-RecoveryDesiredLayout {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$DesiredLayout,
        [Parameter(Mandatory)][Guid]$ImageSetId,
        [Parameter(Mandatory)][UInt64]$TargetDiskSizeBytes
    )

    if ($DesiredLayout.SchemaId -ne 'winpe-recovery.image-set-layout' -or
            $DesiredLayout.SchemaVersion -ne '1.0' -or
            $DesiredLayout.LayoutKind -ne 'SemanticDisk') {
        throw 'DesiredLayout must be a supported SemanticDisk layout document.'
    }
    if (-not ([string]$DesiredLayout.ImageSetId).Equals(
            $ImageSetId.ToString(),
            [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Desired layout does not belong to the explicitly selected Image Set.'
    }
    if ($DesiredLayout.PartitionStyle -ne 'GPT' -or
            $DesiredLayout.BootMode -ne 'UEFI') {
        throw 'Bare-metal reconstruction currently supports only GPT/UEFI layouts.'
    }

    $partitions = @($DesiredLayout.Partitions | Sort-Object -Property Order)
    if ($partitions.Count -lt 3) {
        throw 'Bare-metal layout requires EFI, MSR, and Windows partitions.'
    }
    $allowedRoles = @('EFI', 'MSR', 'Windows', 'WinRE')
    $requiredRoles = @('EFI', 'MSR', 'Windows')
    $totalBytes = [UInt64]0
    for ($index = 0; $index -lt $partitions.Count; $index++) {
        $partition = $partitions[$index]
        if ([int]$partition.Order -ne ($index + 1)) {
            throw 'Desired partition order must be unique and consecutive from one.'
        }
        $role = [string]$partition.Role
        if ($role -notin $allowedRoles) {
            throw "Unsupported bare-metal partition role: $role"
        }
        $sizeBytes = [UInt64]0
        if (-not [UInt64]::TryParse(
                [string]$partition.SizeBytes,
                [ref]$sizeBytes) -or $sizeBytes -eq 0) {
            throw "Partition '$role' must have an explicit non-zero size."
        }
        if ([UInt64]::MaxValue - $totalBytes -lt $sizeBytes) {
            throw 'Desired partition sizes overflow UInt64 capacity.'
        }
        $totalBytes += $sizeBytes

        $contract = Get-RecoveryLayoutRoleContract -Role $role
        $filesystem = [string](Get-RecoveryLayoutProperty `
            -InputObject $partition `
            -Name 'Filesystem')
        if ($contract.Format -and $filesystem -ne $contract.Filesystem) {
            throw "Partition '$role' must explicitly use $($contract.Filesystem)."
        }
        if (-not $contract.Format -and
                -not [string]::IsNullOrWhiteSpace($filesystem)) {
            throw "Partition '$role' must not declare a filesystem."
        }
    }
    foreach ($role in $allowedRoles) {
        $count = @($partitions | Where-Object Role -eq $role).Count
        if (($role -in $requiredRoles -and $count -ne 1) -or
                ($role -eq 'WinRE' -and $count -gt 1)) {
            throw "Bare-metal layout has an invalid count for role '$role'."
        }
    }
    if ($totalBytes -gt $TargetDiskSizeBytes) {
        throw 'Desired partition sizes exceed the explicitly selected disk.'
    }

    return [pscustomobject]@{
        Partitions = $partitions
        TotalBytes = $totalBytes
        UnallocatedBytes = $TargetDiskSizeBytes - $totalBytes
    }
}


function New-RecoveryBareMetalLayoutPlan {
    <#
    .SYNOPSIS
    Creates a non-executing destructive plan for an exact GPT/UEFI layout.

    .DESCRIPTION
    Requires one explicit stable disk identity, a current target snapshot, and
    a semantic Image Set layout. It refuses boot/system/read-only/offline disks
    and provides no override. No disk command is executed.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$TargetDiskStableId,
        [Parameter(Mandatory)][object]$TargetDiskSnapshot,
        [Parameter(Mandatory)][Guid]$ImageSetId,
        [Parameter(Mandatory)][object]$DesiredLayout,
        [Parameter(Mandatory)][ValidatePattern('^[a-z0-9][a-z0-9.-]+$')][string]$ProviderId,
        [Guid]$OperationId = [Guid]::NewGuid()
    )

    Assert-RecoveryLayoutStableIdentity `
        -Identity $TargetDiskStableId `
        -Kind 'TargetDiskStableId'
    if ($ImageSetId -eq [Guid]::Empty -or $OperationId -eq [Guid]::Empty) {
        throw 'Image Set and operation identities must be non-empty UUIDs.'
    }
    $snapshotStableId = [string](Get-RecoveryLayoutProperty `
        -InputObject $TargetDiskSnapshot `
        -Name 'StableId')
    if (-not $snapshotStableId.Equals(
            $TargetDiskStableId,
            [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Target snapshot does not match the explicitly selected disk identity.'
    }

    foreach ($state in @(
            @{ Name = 'IsBoot'; Unsafe = $true }
            @{ Name = 'IsSystem'; Unsafe = $true }
            @{ Name = 'IsReadOnly'; Unsafe = $true }
            @{ Name = 'IsOffline'; Unsafe = $true }
        )) {
        $value = Get-RecoveryLayoutProperty `
            -InputObject $TargetDiskSnapshot `
            -Name $state.Name
        if ($null -eq $value) {
            throw "Target snapshot must explicitly report $($state.Name)."
        }
        if ($value -isnot [bool]) {
            throw "Target snapshot $($state.Name) must be a Boolean value."
        }
        if ([bool]$value -eq $state.Unsafe) {
            throw "Target disk is unsafe for layout reconstruction: $($state.Name) is true."
        }
    }

    $targetSizeBytes = [UInt64]0
    if (-not [UInt64]::TryParse(
            [string](Get-RecoveryLayoutProperty `
                -InputObject $TargetDiskSnapshot `
                -Name 'SizeBytes'),
            [ref]$targetSizeBytes) -or $targetSizeBytes -eq 0) {
        throw 'Target snapshot must include a non-zero disk size.'
    }
    $currentPartitionStyle = [string](Get-RecoveryLayoutProperty `
        -InputObject $TargetDiskSnapshot `
        -Name 'PartitionStyle')
    if ($currentPartitionStyle -notin @('RAW', 'GPT', 'MBR')) {
        throw 'Target snapshot must report RAW, GPT, or MBR partition style.'
    }
    foreach ($currentPartition in @(
            Get-RecoveryLayoutProperty `
                -InputObject $TargetDiskSnapshot `
                -Name 'Partitions'
        )) {
        $currentSize = [UInt64]0
        $currentOffset = [UInt64]0
        if (-not [UInt64]::TryParse(
                [string](Get-RecoveryLayoutProperty `
                    -InputObject $currentPartition `
                    -Name 'SizeBytes'),
                [ref]$currentSize) -or $currentSize -eq 0 -or
                -not [UInt64]::TryParse(
                    [string](Get-RecoveryLayoutProperty `
                        -InputObject $currentPartition `
                        -Name 'OffsetBytes'),
                    [ref]$currentOffset) -or
                [string]::IsNullOrWhiteSpace([string](
                    Get-RecoveryLayoutProperty `
                        -InputObject $currentPartition `
                        -Name 'Type'
                ))) {
            throw 'Target snapshot contains incomplete current partition geometry.'
        }
    }
    $layout = Assert-RecoveryDesiredLayout `
        -DesiredLayout $DesiredLayout `
        -ImageSetId $ImageSetId `
        -TargetDiskSizeBytes $targetSizeBytes

    $snapshotFingerprint = Get-RecoveryDiskSnapshotFingerprint `
        -DiskSnapshot $TargetDiskSnapshot
    $layoutFingerprint = Get-RecoveryDesiredLayoutFingerprint `
        -DesiredLayout $DesiredLayout
    $mutations = New-Object System.Collections.Generic.List[object]
    $sequence = 1
    $mutations.Add([pscustomobject][ordered]@{
            Sequence = $sequence
            Action = 'ClearSelectedDisk'
            Source = $snapshotFingerprint
            Target = $TargetDiskStableId
            Effect = 'Remove all existing partitions and data.'
        })
    $sequence++
    $mutations.Add([pscustomobject][ordered]@{
            Sequence = $sequence
            Action = 'InitializeSelectedDiskGpt'
            Source = $null
            Target = $TargetDiskStableId
            Effect = 'Create a new GPT partition table; Windows may add an automatic MSR partition.'
        })
    $sequence++
    $mutations.Add([pscustomobject][ordered]@{
            Sequence = $sequence
            Action = 'NormalizeInitializedDisk'
            Source = $null
            Target = $TargetDiskStableId
            Effect = 'Remove only the automatic MSR partition, when present, before creating the exact displayed layout.'
        })

    $plannedPartitions = New-Object System.Collections.Generic.List[object]
    foreach ($partition in $layout.Partitions) {
        $role = [string]$partition.Role
        $contract = Get-RecoveryLayoutRoleContract -Role $role
        $reference = "planned-$($role.ToLowerInvariant())-$($partition.Order)"
        $planned = [pscustomobject][ordered]@{
            Reference = $reference
            Order = [int]$partition.Order
            Role = $role
            SizeBytes = [UInt64]$partition.SizeBytes
            GptType = $contract.GptType
            Filesystem = $contract.Filesystem
        }
        $plannedPartitions.Add($planned)
        $sequence++
        $mutations.Add([pscustomobject][ordered]@{
                Sequence = $sequence
                Action = 'CreateGptPartition'
                Source = $null
                Target = $TargetDiskStableId
                PartitionReference = $reference
                Role = $role
                SizeBytes = $planned.SizeBytes
                GptType = $planned.GptType
            })
        if ($contract.Format) {
            $sequence++
            $mutations.Add([pscustomobject][ordered]@{
                    Sequence = $sequence
                    Action = 'FormatPlannedPartition'
                    Source = $null
                    Target = $reference
                    Role = $role
                    Filesystem = $contract.Filesystem
                })
        }
        if ($role -eq 'WinRE') {
            $sequence++
            $mutations.Add([pscustomobject][ordered]@{
                    Sequence = $sequence
                    Action = 'SetWinReGptAttributes'
                    Source = $null
                    Target = $reference
                    GptAttributes = '0x8000000000000001'
                })
        }
    }

    return New-RecoveryOperationPlan `
        -OperationId $OperationId `
        -OperationType 'ReconstructGptDiskLayout' `
        -IsMutating $true `
        -ProviderId $ProviderId `
        -Parameters @{
            RequiredConfirmation = "ERASE $TargetDiskStableId"
            ImageSetId = $ImageSetId
            Target = [pscustomobject][ordered]@{
                DiskStableId = $TargetDiskStableId
                SizeBytes = $targetSizeBytes
                SnapshotFingerprint = $snapshotFingerprint
                Snapshot = $TargetDiskSnapshot
            }
            DesiredLayoutFingerprint = $layoutFingerprint
            PartitionStyle = 'GPT'
            BootMode = 'UEFI'
            PlannedPartitions = $plannedPartitions.ToArray()
            AllocatedBytes = $layout.TotalBytes
            UnallocatedBytes = $layout.UnallocatedBytes
            DestroysAllExistingData = $true
            VerificationRequired = $true
        } `
        -PlannedMutations $mutations.ToArray() `
        -Warnings @(
            'This plan destroys every partition and all data on the selected disk.'
            'Layout execution is not implemented by this planning module.'
            'Stable target identity and the complete disk snapshot must be revalidated immediately before execution.'
        )
}


function New-RecoveryLayoutVerificationPlan {
    <#
    .SYNOPSIS
    Creates a separate read-only verification plan for a layout plan.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$LayoutPlan,
        [Guid]$OperationId = [Guid]::NewGuid()
    )

    if ($LayoutPlan.SchemaId -ne 'winpe-recovery.operation-plan' -or
            $LayoutPlan.SchemaVersion -ne '1.0' -or
            $LayoutPlan.OperationType -ne 'ReconstructGptDiskLayout' -or
            -not $LayoutPlan.IsMutating) {
        throw 'LayoutPlan is not a supported bare-metal layout plan.'
    }
    if ($OperationId -eq [Guid]::Empty) {
        throw 'Verification operation identity must be a non-empty UUID.'
    }

    return New-RecoveryOperationPlan `
        -OperationId $OperationId `
        -OperationType 'VerifyGptDiskLayout' `
        -IsMutating $false `
        -ProviderId $LayoutPlan.ProviderId `
        -Parameters @{
            LayoutOperationId = $LayoutPlan.OperationId
            LayoutPlanFingerprint = Get-RecoveryOperationPlanFingerprint `
                -OperationPlan $LayoutPlan
            TargetDiskStableId = $LayoutPlan.Parameters.Target.DiskStableId
            ExpectedDiskSizeBytes = $LayoutPlan.Parameters.Target.SizeBytes
            ExpectedLayoutFingerprint = `
                $LayoutPlan.Parameters.DesiredLayoutFingerprint
            ExpectedPartitions = $LayoutPlan.Parameters.PlannedPartitions
            ExpectedUnallocatedBytes = $LayoutPlan.Parameters.UnallocatedBytes
            Checks = @(
                'StableDiskIdentity'
                'GptPartitionStyle'
                'PartitionOrderRolesAndSizes'
                'PartitionTypeGuids'
                'Filesystems'
                'WinReAttributes'
            )
            SuccessAssertion = 'DiskLayoutVerification: Passed'
        } `
        -Warnings @(
            'Verification is read-only and checks the current normalized storage inventory.'
            'Layout verification does not imply image deployment or boot success.'
        )
}


Export-ModuleMember -Function @(
    'Get-RecoveryDiskSnapshotFingerprint'
    'New-RecoveryBareMetalLayoutPlan'
    'New-RecoveryLayoutVerificationPlan'
)
