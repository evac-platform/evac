#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$srcRoot = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $srcRoot 'Core/Time/Recovery.Time.psd1') -ErrorAction Stop
Import-Module (Join-Path $srcRoot 'Core/Operations/Recovery.Core.psd1') `
    -ErrorAction Stop


function Resolve-RecoveryBootRepairPath {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][string]$Path)

    $expanded = [Environment]::ExpandEnvironmentVariables($Path)
    if (-not [System.IO.Path]::IsPathRooted($expanded)) {
        $expanded = Join-Path (Get-Location).ProviderPath $expanded
    }
    return [System.IO.Path]::GetFullPath($expanded)
}


function Test-RecoveryBootRepairPathWithin {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Directory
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


function Assert-RecoveryBootRepairStableIdentity {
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


function Get-RecoveryBootRepairProperty {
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


function Assert-RecoveryBootRepairLayout {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$LayoutSnapshot,
        [Parameter(Mandatory)][string]$DiskStableId,
        [Parameter(Mandatory)][string]$WindowsPartitionStableId,
        [Parameter(Mandatory)][string]$SystemPartitionStableId
    )

    $layoutDiskId = [string](Get-RecoveryBootRepairProperty `
        -InputObject $LayoutSnapshot `
        -Name 'DiskStableId')
    $partitionStyle = [string](Get-RecoveryBootRepairProperty `
        -InputObject $LayoutSnapshot `
        -Name 'PartitionStyle')
    $bootMode = [string](Get-RecoveryBootRepairProperty `
        -InputObject $LayoutSnapshot `
        -Name 'BootMode')
    if (-not $layoutDiskId.Equals(
            $DiskStableId,
            [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Boot repair layout must bind the explicitly selected disk identity.'
    }
    if ($partitionStyle -ne 'GPT' -or $bootMode -ne 'UEFI') {
        throw 'Boot repair currently supports only an explicit GPT/UEFI layout.'
    }

    $partitions = @(Get-RecoveryBootRepairProperty `
        -InputObject $LayoutSnapshot `
        -Name 'Partitions')
    foreach ($required in @(
            @{ Id = $WindowsPartitionStableId; Role = 'Windows' }
            @{ Id = $SystemPartitionStableId; Role = 'System' }
        )) {
        $matching = @($partitions | Where-Object {
                ([string](Get-RecoveryBootRepairProperty `
                        -InputObject $_ `
                        -Name 'PartitionStableId')).Equals(
                    $required.Id,
                    [StringComparison]::OrdinalIgnoreCase
                ) -and
                ([string](Get-RecoveryBootRepairProperty `
                        -InputObject $_ `
                        -Name 'Role')) -eq $required.Role
            })
        if ($matching.Count -ne 1) {
            throw "Boot repair layout must contain one $($required.Role) partition with the selected stable identity."
        }
    }
}


function Get-RecoveryBootEvidenceFingerprint {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$Evidence)

    $fields = @(
        'DiskStableId'
        'WindowsPartitionStableId'
        'SystemPartitionStableId'
        'WindowsRoot'
        'SystemRoot'
        'SystemHivePresent'
        'SoftwareHivePresent'
        'WindowsLoaderPresent'
        'BcdStorePresent'
        'UefiBootManagerPresent'
    )
    $values = foreach ($field in $fields) {
        $value = Get-RecoveryBootRepairProperty `
            -InputObject $Evidence `
            -Name $field
        "$field=$value"
    }
    $bytes = [Text.Encoding]::UTF8.GetBytes(($values -join "`n"))
    $algorithm = [Security.Cryptography.SHA256]::Create()
    try {
        return ([BitConverter]::ToString(
                $algorithm.ComputeHash($bytes)
            )).Replace('-', '').ToLowerInvariant()
    }
    finally {
        $algorithm.Dispose()
    }
}


function Get-RecoveryBootDiagnosis {
    <#
    .SYNOPSIS
    Diagnoses one explicitly selected offline GPT/UEFI Windows boot pairing.

    .DESCRIPTION
    Performs bounded file-existence checks only. It does not run BCDBoot,
    BCDEdit, disk tools, registry loaders, or any other mutation command.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$DiskStableId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$WindowsPartitionStableId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$WindowsRoot,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$SystemPartitionStableId,
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$SystemRoot,
        [Parameter(Mandatory)][object]$LayoutSnapshot,
        [Guid]$DiagnosisId = [Guid]::NewGuid()
    )

    foreach ($identity in @(
            @{ Value = $DiskStableId; Kind = 'DiskStableId' }
            @{ Value = $WindowsPartitionStableId; Kind = 'WindowsPartitionStableId' }
            @{ Value = $SystemPartitionStableId; Kind = 'SystemPartitionStableId' }
        )) {
        Assert-RecoveryBootRepairStableIdentity `
            -Identity $identity.Value `
            -Kind $identity.Kind
    }
    if ($DiagnosisId -eq [Guid]::Empty) {
        throw 'Diagnosis identity must be a non-empty UUID.'
    }
    if ($WindowsPartitionStableId.Equals(
            $SystemPartitionStableId,
            [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Windows and EFI system partitions must have distinct stable identities.'
    }
    Assert-RecoveryBootRepairLayout `
        -LayoutSnapshot $LayoutSnapshot `
        -DiskStableId $DiskStableId `
        -WindowsPartitionStableId $WindowsPartitionStableId `
        -SystemPartitionStableId $SystemPartitionStableId

    $resolvedWindowsRoot = Resolve-RecoveryBootRepairPath -Path $WindowsRoot
    $resolvedSystemRoot = Resolve-RecoveryBootRepairPath -Path $SystemRoot
    foreach ($path in @($resolvedWindowsRoot, $resolvedSystemRoot)) {
        if (-not (Test-Path -LiteralPath $path -PathType Container)) {
            throw "Explicit boot-repair path was not found: $path"
        }
    }
    if ($resolvedWindowsRoot.Equals(
            $resolvedSystemRoot,
            [StringComparison]::OrdinalIgnoreCase) -or
            (Test-RecoveryBootRepairPathWithin `
                -Path $resolvedWindowsRoot `
                -Directory $resolvedSystemRoot) -or
            (Test-RecoveryBootRepairPathWithin `
                -Path $resolvedSystemRoot `
                -Directory $resolvedWindowsRoot)) {
        throw 'Windows and EFI system roots must be independent paths.'
    }

    $evidence = [pscustomobject][ordered]@{
        DiskStableId = $DiskStableId
        WindowsPartitionStableId = $WindowsPartitionStableId
        SystemPartitionStableId = $SystemPartitionStableId
        WindowsRoot = $resolvedWindowsRoot
        SystemRoot = $resolvedSystemRoot
        SystemHivePresent = Test-Path -LiteralPath (
            Join-Path $resolvedWindowsRoot 'Windows/System32/Config/SYSTEM'
        ) -PathType Leaf
        SoftwareHivePresent = Test-Path -LiteralPath (
            Join-Path $resolvedWindowsRoot 'Windows/System32/Config/SOFTWARE'
        ) -PathType Leaf
        WindowsLoaderPresent = Test-Path -LiteralPath (
            Join-Path $resolvedWindowsRoot 'Windows/System32/winload.efi'
        ) -PathType Leaf
        BcdStorePresent = Test-Path -LiteralPath (
            Join-Path $resolvedSystemRoot 'EFI/Microsoft/Boot/BCD'
        ) -PathType Leaf
        UefiBootManagerPresent = Test-Path -LiteralPath (
            Join-Path $resolvedSystemRoot 'EFI/Microsoft/Boot/bootmgfw.efi'
        ) -PathType Leaf
    }

    $windowsValid = $evidence.SystemHivePresent -and
        $evidence.SoftwareHivePresent -and
        $evidence.WindowsLoaderPresent
    $bootFilesValid = $evidence.BcdStorePresent -and
        $evidence.UefiBootManagerPresent
    $state = 'Repairable'
    $recommendedAction = 'RebuildUefiBootFiles'
    $reason = 'One or more required UEFI boot artifacts are missing.'
    if (-not $windowsValid) {
        $state = 'Unsupported'
        $recommendedAction = 'None'
        $reason = 'The selected root is not a complete supported offline Windows installation.'
    }
    elseif ($bootFilesValid) {
        $state = 'ArtifactsPresent'
        $recommendedAction = 'None'
        $reason = 'Required offline Windows and UEFI boot artifacts are present; BCD semantics and boot remain unverified.'
    }

    return [pscustomobject][ordered]@{
        SchemaId = 'winpe-recovery.boot-diagnosis'
        SchemaVersion = '1.0'
        DiagnosisId = $DiagnosisId
        DiagnosedAtUtc = Get-RecoveryUtcNow
        State = $state
        RecommendedAction = $recommendedAction
        Reason = $reason
        Evidence = $evidence
        EvidenceFingerprint = Get-RecoveryBootEvidenceFingerprint `
            -Evidence $evidence
        LayoutSnapshot = $LayoutSnapshot
    }
}


function New-RecoveryBootRepairPlan {
    <#
    .SYNOPSIS
    Creates a non-executing boot-repair plan from a repairable diagnosis.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$Diagnosis,
        [Parameter(Mandatory)][ValidatePattern('^[a-z0-9][a-z0-9.-]+$')][string]$ProviderId,
        [switch]$AcknowledgeBootConfigurationReplacement,
        [Guid]$OperationId = [Guid]::NewGuid()
    )

    if ($Diagnosis.SchemaId -ne 'winpe-recovery.boot-diagnosis' -or
            $Diagnosis.SchemaVersion -ne '1.0') {
        throw 'Diagnosis is not a supported boot diagnosis.'
    }
    $diagnosisId = [Guid]::Empty
    if (-not [Guid]::TryParse(
            [string]$Diagnosis.DiagnosisId,
            [ref]$diagnosisId) -or $diagnosisId -eq [Guid]::Empty) {
        throw 'Boot diagnosis identity must be a non-empty UUID.'
    }
    if ($OperationId -eq [Guid]::Empty) {
        throw 'Boot-repair operation identity must be a non-empty UUID.'
    }
    foreach ($identity in @(
            @{
                Value = [string]$Diagnosis.Evidence.DiskStableId
                Kind = 'DiskStableId'
            }
            @{
                Value = [string]$Diagnosis.Evidence.WindowsPartitionStableId
                Kind = 'WindowsPartitionStableId'
            }
            @{
                Value = [string]$Diagnosis.Evidence.SystemPartitionStableId
                Kind = 'SystemPartitionStableId'
            }
        )) {
        Assert-RecoveryBootRepairStableIdentity `
            -Identity $identity.Value `
            -Kind $identity.Kind
    }
    Assert-RecoveryBootRepairLayout `
        -LayoutSnapshot $Diagnosis.LayoutSnapshot `
        -DiskStableId $Diagnosis.Evidence.DiskStableId `
        -WindowsPartitionStableId `
            $Diagnosis.Evidence.WindowsPartitionStableId `
        -SystemPartitionStableId $Diagnosis.Evidence.SystemPartitionStableId
    $actualFingerprint = Get-RecoveryBootEvidenceFingerprint `
        -Evidence $Diagnosis.Evidence
    if (-not $actualFingerprint.Equals(
            [string]$Diagnosis.EvidenceFingerprint,
            [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Boot diagnosis evidence changed after diagnosis.'
    }
    if ($Diagnosis.State -ne 'Repairable' -or
            $Diagnosis.RecommendedAction -ne 'RebuildUefiBootFiles') {
        throw 'Boot repair can be planned only from a repairable diagnosis.'
    }
    if ($Diagnosis.Evidence.BcdStorePresent -and
            -not $AcknowledgeBootConfigurationReplacement) {
        throw 'Replacing an existing BCD store requires explicit acknowledgement.'
    }

    $diskStableId = [string]$Diagnosis.Evidence.DiskStableId
    $warnings = New-Object System.Collections.Generic.List[string]
    $warnings.Add('Boot-repair execution requires fresh stable-identity and diagnosis revalidation.')
    $warnings.Add('A separate boot-repair verification operation is required.')
    if ($Diagnosis.Evidence.BcdStorePresent) {
        $warnings.Add('The existing BCD store may be replaced by the planned repair.')
    }

    return New-RecoveryOperationPlan `
        -OperationId $OperationId `
        -OperationType 'RepairUefiBootFiles' `
        -IsMutating $true `
        -ProviderId $ProviderId `
        -Parameters @{
            DiagnosisId = $Diagnosis.DiagnosisId
            DiagnosisFingerprint = $Diagnosis.EvidenceFingerprint
            RequiredConfirmation = "REPAIR BOOT $diskStableId"
            Target = [pscustomobject][ordered]@{
                DiskStableId = $diskStableId
                WindowsPartitionStableId = `
                    $Diagnosis.Evidence.WindowsPartitionStableId
                WindowsRoot = $Diagnosis.Evidence.WindowsRoot
                SystemPartitionStableId = `
                    $Diagnosis.Evidence.SystemPartitionStableId
                SystemRoot = $Diagnosis.Evidence.SystemRoot
                PartitionStyle = 'GPT'
                BootMode = 'UEFI'
                LayoutSnapshot = $Diagnosis.LayoutSnapshot
            }
            ExistingBcdReplacementAcknowledged = `
                [bool]$AcknowledgeBootConfigurationReplacement
            RepartitionDisk = $false
            FormatPartitions = $false
            VerificationRequired = $true
        } `
        -PlannedMutations @(
            [pscustomobject][ordered]@{
                Sequence = 1
                Action = 'CreateOrReplaceUefiBootFiles'
                Source = $Diagnosis.Evidence.WindowsRoot
                Target = $Diagnosis.Evidence.SystemRoot
                TargetDiskStableId = $diskStableId
                TargetPartitionStableId = `
                    $Diagnosis.Evidence.SystemPartitionStableId
            }
        ) `
        -Warnings $warnings.ToArray()
}


function New-RecoveryBootRepairVerificationPlan {
    <#
    .SYNOPSIS
    Creates a separate read-only verification plan for a boot-repair plan.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$BootRepairPlan,
        [Guid]$OperationId = [Guid]::NewGuid()
    )

    if ($BootRepairPlan.SchemaId -ne 'winpe-recovery.operation-plan' -or
            $BootRepairPlan.SchemaVersion -ne '1.0' -or
            $BootRepairPlan.OperationType -ne 'RepairUefiBootFiles' -or
            -not $BootRepairPlan.IsMutating) {
        throw 'BootRepairPlan is not a supported boot-repair plan.'
    }
    if ($OperationId -eq [Guid]::Empty) {
        throw 'Verification operation identity must be a non-empty UUID.'
    }

    return New-RecoveryOperationPlan `
        -OperationId $OperationId `
        -OperationType 'VerifyUefiBootRepair' `
        -IsMutating $false `
        -ProviderId $BootRepairPlan.ProviderId `
        -Parameters @{
            BootRepairOperationId = $BootRepairPlan.OperationId
            BootRepairPlanFingerprint = Get-RecoveryOperationPlanFingerprint `
                -OperationPlan $BootRepairPlan
            DiagnosisId = $BootRepairPlan.Parameters.DiagnosisId
            TargetDiskStableId = $BootRepairPlan.Parameters.Target.DiskStableId
            WindowsPartitionStableId = `
                $BootRepairPlan.Parameters.Target.WindowsPartitionStableId
            SystemPartitionStableId = `
                $BootRepairPlan.Parameters.Target.SystemPartitionStableId
            WindowsRoot = $BootRepairPlan.Parameters.Target.WindowsRoot
            SystemRoot = $BootRepairPlan.Parameters.Target.SystemRoot
            Checks = @(
                'StableTargetIdentity'
                'OfflineWindowsLoader'
                'UefiBootManager'
                'BcdStore'
                'BcdWindowsLoaderEntry'
            )
            SuccessAssertion = 'OfflineBootRepairVerification: Passed'
        } `
        -Warnings @(
            'Verification uses read-only BCDEdit output and file checks.'
            'Offline verification does not claim that Windows booted.'
        )
}


Export-ModuleMember -Function @(
    'Get-RecoveryBootDiagnosis'
    'New-RecoveryBootRepairPlan'
    'New-RecoveryBootRepairVerificationPlan'
)
