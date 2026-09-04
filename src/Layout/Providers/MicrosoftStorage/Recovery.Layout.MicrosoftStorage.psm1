#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$srcRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
Import-Module (Join-Path $srcRoot 'Core/Operations/Recovery.Core.psd1') -ErrorAction Stop

function Invoke-RecoveryLayoutDiskClear {
    param ([Parameter(Mandatory)][int]$DiskNumber)
    Clear-Disk -Number $DiskNumber -RemoveData -RemoveOEM -Confirm:$false -ErrorAction Stop
    [pscustomobject]@{ DiskNumber = $DiskNumber; Cleared = $true }
}

function Invoke-RecoveryLayoutDiskInitialize {
    param ([Parameter(Mandatory)][int]$DiskNumber)
    Initialize-Disk -Number $DiskNumber -PartitionStyle GPT -ErrorAction Stop | Out-Null
    [pscustomobject]@{ DiskNumber = $DiskNumber; PartitionStyle = 'GPT' }
}

function Invoke-RecoveryLayoutPartitionCreate {
    param ([int]$DiskNumber, [UInt64]$SizeBytes, [string]$GptType)
    $partition = New-Partition `
        -DiskNumber $DiskNumber `
        -Size $SizeBytes `
        -GptType $GptType `
        -ErrorAction Stop
    if ($null -eq $partition) { throw 'New-Partition returned no partition.' }
    return $partition
}

function Invoke-RecoveryLayoutPartitionFormat {
    param ([Parameter(Mandatory)][object]$Partition, [string]$FileSystem)
    $volume = Format-Volume `
        -Partition $Partition `
        -FileSystem $FileSystem `
        -Force `
        -Confirm:$false `
        -ErrorAction Stop
    return $volume
}

function New-RecoveryMicrosoftStorageLayoutProvider {
    [CmdletBinding()]
    param()
    $commands = @('Clear-Disk','Initialize-Disk','New-Partition','Format-Volume')
    $available = @($commands | Where-Object {
            $null -eq (Get-Command $_ -ErrorAction SilentlyContinue)
        }).Count -eq 0
    return New-RecoveryProviderDescriptor `
        -ProviderId microsoft.storage `
        -Name 'Microsoft Storage' `
        -Version '1.0' `
        -Capabilities @(
            (New-RecoveryCapability -Name ClearSelectedDisk -IsMutating $true -Cancellation StageDependent)
            (New-RecoveryCapability -Name InitializeSelectedDiskGpt -IsMutating $true -Cancellation StageDependent)
            (New-RecoveryCapability -Name CreateGptPartition -IsMutating $true -Cancellation StageDependent)
            (New-RecoveryCapability -Name FormatPlannedPartition -IsMutating $true -Cancellation StageDependent)
        ) `
        -Constraints @{ Available = $available; SupportsWinReAttributes = $false } `
        -Handlers @{
            ClearSelectedDisk = ${function:Invoke-RecoveryLayoutDiskClear}
            InitializeSelectedDiskGpt = ${function:Invoke-RecoveryLayoutDiskInitialize}
            CreateGptPartition = ${function:Invoke-RecoveryLayoutPartitionCreate}
            FormatPlannedPartition = ${function:Invoke-RecoveryLayoutPartitionFormat}
        }
}

Export-ModuleMember -Function 'New-RecoveryMicrosoftStorageLayoutProvider'
