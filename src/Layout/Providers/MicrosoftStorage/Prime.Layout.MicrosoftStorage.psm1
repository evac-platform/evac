#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$srcRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
Import-Module (Join-Path $srcRoot 'Core/Operations/Prime.Core.psd1') -ErrorAction Stop

function Invoke-PrimeLayoutDiskClear {
    param ([Parameter(Mandatory)][int]$DiskNumber)
    $ProgressPreference = 'SilentlyContinue'
    $disks = @(Get-Disk -Number $DiskNumber -ErrorAction Stop)
    if ($disks.Count -ne 1 -or $disks[0].Number -ne $DiskNumber) {
        throw 'The selected disk could not be uniquely reinspected before clearing.'
    }
    $disk = $disks[0]
    # DiskPart clean already leaves RAW media. Clear-Disk rejects that state;
    # leave it for the following GPT initialization in the confirmed plan.
    if ([string]$disk.PartitionStyle -eq 'RAW') {
        if ($null -eq $disk.NumberOfPartitions -or $disk.NumberOfPartitions -ne 0) {
            throw 'The RAW disk does not report an empty partition table; clearing refused.'
        }
        return [pscustomobject]@{ DiskNumber = $DiskNumber; Cleared = $false; AlreadyRaw = $true }
    }
    if ([string]$disk.PartitionStyle -notin @('GPT', 'MBR')) {
        throw 'The selected disk partition style is unknown; clearing refused.'
    }
    Clear-Disk -Number $DiskNumber -RemoveData -RemoveOEM -Confirm:$false -ErrorAction Stop
    [pscustomobject]@{ DiskNumber = $DiskNumber; Cleared = $true }
}

function Invoke-PrimeLayoutDiskInitialize {
    param ([Parameter(Mandatory)][int]$DiskNumber)
    Initialize-Disk -Number $DiskNumber -PartitionStyle GPT -ErrorAction Stop | Out-Null
    [pscustomobject]@{ DiskNumber = $DiskNumber; PartitionStyle = 'GPT' }
}

function Invoke-PrimeLayoutPartitionCreate {
    param ([int]$DiskNumber, [UInt64]$SizeBytes, [string]$GptType)
    $partition = New-Partition `
        -DiskNumber $DiskNumber `
        -Size $SizeBytes `
        -GptType $GptType `
        -ErrorAction Stop
    if ($null -eq $partition) { throw 'New-Partition returned no partition.' }
    return $partition
}

function Invoke-PrimeLayoutDiskNormalize {
    param ([Parameter(Mandatory)][int]$DiskNumber)
    # A freshly initialized GPT disk can have no partitions at all (WinPE adds no
    # automatic MSR), and Get-Partition then throws "No MSFT_Partition objects
    # found" instead of returning nothing. Any other failure still stops the run.
    try { $partitions = @(Get-Partition -DiskNumber $DiskNumber -ErrorAction Stop) }
    catch {
        if ($_.Exception.Message -match 'No MSFT_Partition objects found') { $partitions = @() }
        else { throw }
    }
    if ($partitions.Count -eq 0) {
        return [pscustomobject]@{
            DiskNumber = $DiskNumber
            AutomaticMsrRemoved = $false
        }
    }
    $msrType = '{e3c9e316-0b5c-4db8-817d-f92df00215ae}'
    $automaticMsr = @($partitions | Where-Object {
            ([string]$_.GptType).Equals(
                $msrType,
                [StringComparison]::OrdinalIgnoreCase)
        })
    if ($partitions.Count -ne 1 -or $automaticMsr.Count -ne 1) {
        throw 'GPT initialization produced unexpected partitions; normalization refused.'
    }
    Remove-Partition `
        -InputObject $automaticMsr[0] `
        -Confirm:$false `
        -ErrorAction Stop
    return [pscustomobject]@{
        DiskNumber = $DiskNumber
        AutomaticMsrRemoved = $true
    }
}

function Invoke-PrimeLayoutPartitionFormat {
    param ([Parameter(Mandatory)][object]$Partition, [string]$FileSystem)
    $volume = Format-Volume `
        -Partition $Partition `
        -FileSystem $FileSystem `
        -Force `
        -Confirm:$false `
        -ErrorAction Stop
    return $volume
}

function New-PrimeMicrosoftStorageLayoutProvider {
    [CmdletBinding()]
    param()
    $commands = @(
        'Get-Disk'
        'Clear-Disk'
        'Initialize-Disk'
        'Get-Partition'
        'Remove-Partition'
        'New-Partition'
        'Format-Volume'
    )
    $available = @($commands | Where-Object {
            $null -eq (Get-Command $_ -ErrorAction SilentlyContinue)
        }).Count -eq 0
    return New-PrimeProviderDescriptor `
        -ProviderId microsoft.storage `
        -Name 'Microsoft Storage' `
        -Version '1.1' `
        -Capabilities @(
            (New-PrimeCapability -Name ClearSelectedDisk -IsMutating $true -Cancellation StageDependent)
            (New-PrimeCapability -Name InitializeSelectedDiskGpt -IsMutating $true -Cancellation StageDependent)
            (New-PrimeCapability -Name NormalizeInitializedDisk -IsMutating $true -Cancellation StageDependent)
            (New-PrimeCapability -Name CreateGptPartition -IsMutating $true -Cancellation StageDependent)
            (New-PrimeCapability -Name FormatPlannedPartition -IsMutating $true -Cancellation StageDependent)
        ) `
        -Constraints @{ Available = $available; SupportsWinReAttributes = $false } `
        -Handlers @{
            ClearSelectedDisk = ${function:Invoke-PrimeLayoutDiskClear}
            InitializeSelectedDiskGpt = ${function:Invoke-PrimeLayoutDiskInitialize}
            NormalizeInitializedDisk = ${function:Invoke-PrimeLayoutDiskNormalize}
            CreateGptPartition = ${function:Invoke-PrimeLayoutPartitionCreate}
            FormatPlannedPartition = ${function:Invoke-PrimeLayoutPartitionFormat}
        }
}

Export-ModuleMember -Function 'New-PrimeMicrosoftStorageLayoutProvider'
