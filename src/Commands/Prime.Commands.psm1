#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$timeModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Core/Time/Prime.Time.psd1'
Import-Module $timeModule -ErrorAction Stop
$coreModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Core/Operations/Prime.Core.psd1'
Import-Module $coreModule -ErrorAction Stop
$validationModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Validation/Prime.Validation.psd1'
Import-Module $validationModule -ErrorAction Stop
$storageModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Storage/Prime.Storage.psd1'
Import-Module $storageModule -ErrorAction Stop
$driverModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Drivers/Prime.DriverLoading.psd1'
Import-Module $driverModule -ErrorAction Stop
$networkModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Networking/Prime.Networking.psd1'
Import-Module $networkModule -ErrorAction Stop
$diagnosticsModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Diagnostics/Prime.Diagnostics.psd1'
Import-Module $diagnosticsModule -ErrorAction Stop
$confirmationModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Core/Confirmation/Prime.Confirmation.psd1'
Import-Module $confirmationModule -ErrorAction Stop
$captureVerificationModule = Join-Path (Split-Path -Parent $PSScriptRoot) `
    'Capture/Prime.CaptureVerification.psd1'
Import-Module $captureVerificationModule -ErrorAction Stop
foreach ($serviceModule in @(
        'Capture/Prime.CaptureExecution.psd1'
        'Capture/Prime.CaptureEvidence.psd1'
        'Capture/Prime.VhdxCapture.psd1'
        'Repositories/Prime.Repositories.psd1'
        'Repositories/Prime.RepositoryLifecycle.psd1'
        'Restore/Prime.RestoreInspection.psd1'
        'Restore/Prime.RestorePreparation.psd1'
        'Restore/Prime.MacriumRestore.psd1'
        'Restore/Prime.VhdxRestore.psd1'
        'MachineRecovery/Prime.MachineAssessment.psd1'
        'MachineRecovery/Prime.MachinePreparation.psd1'
        'Browser/Prime.Browser.psd1'
        'Wlan/Prime.Wlan.psd1'
        'Storage/Prime.GptLayout.psd1'
        'Storage/Prime.DiskWipe.psd1'
        'Deployment/Prime.DeploymentExecution.psd1'
        'Deployment/Prime.DeploymentVerification.psd1'
        'BootRepair/Prime.BootRepairExecution.psd1'
        'BootRepair/Prime.BootRepairVerification.psd1'
        'Layout/Prime.LayoutExecution.psd1'
        'Layout/Prime.LayoutVerification.psd1'
    )) {
    Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) $serviceModule) `
        -ErrorAction Stop
}
foreach ($planningModule in @(
        'Capture/Prime.CapturePlanning.psd1'
        'Deployment/Prime.DeploymentPlanning.psd1'
        'BootRepair/Prime.BootRepairPlanning.psd1'
        'Layout/Prime.LayoutPlanning.psd1'
    )) {
    Import-Module (Join-Path (Split-Path -Parent $PSScriptRoot) $planningModule) `
        -ErrorAction Stop
}

function Get-PrimeCommandContextProperty {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$Context,
        [Parameter(Mandatory)][string]$Name
    )

    $property = $Context.PSObject.Properties[$Name]
    if ($null -eq $property) {
        return $null
    }
    return $property.Value
}

function Get-PrimeCommandModuleState {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$Context,
        [Parameter(Mandatory)][string]$Name
    )

    $states = Get-PrimeCommandContextProperty $Context 'ModuleStates'
    if ($null -ne $states) {
        $property = $states.PSObject.Properties[$Name]
        if ($null -ne $property) { return $property.Value }
    }
    return [pscustomobject][ordered]@{
        State = 'Unavailable'
        Reason = 'ModuleStateNotReported'
    }
}

function Copy-PrimeCommandData {
    [CmdletBinding()]
    param ([AllowNull()][object]$InputObject)

    if ($null -eq $InputObject) { return $null }
    if ($InputObject -is [string] -or $InputObject -is [ValueType]) {
        return $InputObject
    }
    if ($InputObject -is [Collections.IDictionary]) {
        $copy = [ordered]@{}
        foreach ($key in $InputObject.Keys) {
            $copy[[string]$key] = Copy-PrimeCommandData $InputObject[$key]
        }
        return [pscustomobject]$copy
    }
    if ($InputObject -is [Collections.IEnumerable]) {
        return ,@(foreach ($item in $InputObject) {
                Copy-PrimeCommandData $item
            })
    }
    $copy = [ordered]@{}
    foreach ($property in $InputObject.PSObject.Properties) {
        $copy[$property.Name] = Copy-PrimeCommandData $property.Value
    }
    return [pscustomobject]$copy
}

function Get-PrimeFreshStorageInventory {
    [CmdletBinding()]
    param (
        [switch]$IncludeProtectionAssessment
    )

    return Prime.Storage\Get-PrimeStorageInventory `
        -IncludeProtectionAssessment:$IncludeProtectionAssessment
}

function Invoke-PrimeCommandNicRecovery {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][object]$DriverLoadResult,
        [Parameter(Mandatory)][string]$ConnectivityTarget,
        [Parameter(Mandatory)][string]$DnsName,
        [string]$WifiSsid,
        [Security.SecureString]$WifiPassphrase
    )
    $networkParameters = @{
        DriverLoadResult = $DriverLoadResult
        ConnectivityTarget = $ConnectivityTarget
        DnsName = $DnsName
    }
    if (-not [string]::IsNullOrWhiteSpace($WifiSsid)) {
        $networkParameters.WifiSsid = $WifiSsid
        $networkParameters.WifiPassphrase = $WifiPassphrase
    }
    return Prime.Networking\Invoke-PrimeNicRecovery `
        @networkParameters
}

function Get-PrimeCommandAccessRoot {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][string]$Path)

    if ($Path -match '^(?<Drive>[A-Za-z]):[\\/]') {
        return '{0}:\' -f $Matches.Drive.ToUpperInvariant()
    }

    return [IO.Path]::GetPathRoot($Path)
}

function Join-PrimeCommandAccessRoot {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][string]$RootPath,
        [Parameter(Mandatory)][string]$ChildPath
    )

    if ($RootPath -match '^[A-Za-z]:\\$') {
        return $RootPath + $ChildPath
    }

    return Join-Path $RootPath $ChildPath
}

function Assert-PrimeCommandContext {
    [CmdletBinding()]
    param ([Parameter(Mandatory)][object]$Context)

    $version = [string](Get-PrimeCommandContextProperty $Context 'ContextVersion')
    $sessionId = Get-PrimeCommandContextProperty $Context 'SessionId'
    $parsedSessionId = [Guid]::Empty
    if ($version -ne '1.0' -or
            -not [Guid]::TryParse([string]$sessionId, [ref]$parsedSessionId) -or
            $parsedSessionId -eq [Guid]::Empty) {
        throw 'A supported PlatformContext with a non-empty session identity is required.'
    }
}

function Get-PrimeCommandCatalog {
    [CmdletBinding()]
    param()

    return @(
        [pscustomobject][ordered]@{ Name = 'tools.browser'; Phase = 'Tool'; Category = 'Tools'; Description = 'Open the prepared portable Chromium browser with an isolated temporary recovery profile, or an explicitly selected saved profile, then return to the TUI.'; IsMutating = $false; Parameters = @('ProfileRoot'); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'tools.browser.profiles'; Phase = 'Inventory'; Category = 'Tools'; Description = 'Find saved browser profile markers at EvacBrowser\profile.json on freshly inventoried drives and list drives that can hold a new profile, without recursive scanning or mutation.'; IsMutating = $false; Parameters = @(); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'tools.browser.profile.create'; Phase = 'Tool'; Category = 'Tools'; Description = 'Create a saved browser profile folder on one explicitly selected drive from tools.browser.profiles.'; IsMutating = $true; Parameters = @('Root','FriendlyName'); RequiredParameters = @('Root','FriendlyName') }
        [pscustomobject][ordered]@{ Name = 'machine.capture.prepare'; Phase = 'Inventory'; Category = 'MachineRecovery'; Description = 'Bind fresh machine assessment and native GPT metadata to an explicit repository on another disk, checking aggregate estimated capacity without creating staging or authorizing capture.'; IsMutating = $false; Parameters = @('SourceDiskStableId','WindowsPartitionStableId','RepositoryId','RepositoryPath','RepositoryDiskStableId','RepositoryPartitionStableId'); RequiredParameters = @('SourceDiskStableId','WindowsPartitionStableId','RepositoryId','RepositoryPath','RepositoryDiskStableId','RepositoryPartitionStableId') }
        [pscustomobject][ordered]@{ Name = 'storage.gpt-layout'; Phase = 'Inventory'; Category = 'Storage'; Description = 'Read Windows-reported GPT GUIDs, bounds, names and full partition attributes for one explicit stable disk identity, binding discovery before and after the native query.'; IsMutating = $false; Parameters = @('DiskStableId'); RequiredParameters = @('DiskStableId') }
        [pscustomobject][ordered]@{ Name = 'platform.status'; Phase = 'Inventory'; Category = 'Platform'; Description = 'Show the retained platform session and module state.'; IsMutating = $false; Parameters = @(); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'windows.installations'; Phase = 'Inventory'; Category = 'Storage'; Description = 'Discover Windows roots with fresh stable disk and partition identities, marking the running environment.'; IsMutating = $false; Parameters = @(); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'storage.inventory'; Phase = 'Inventory'; Category = 'Storage'; Description = 'Take a fresh read-only disk, partition, and volume inventory; optionally include deeper Windows-installation and BitLocker protection assessment.'; IsMutating = $false; Parameters = @('IncludeProtectionAssessment'); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'network.inventory'; Phase = 'Inventory'; Category = 'Network'; Description = 'Show the cached read-only network inventory.'; IsMutating = $false; Parameters = @(); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'network.wifi.discover'; Phase = 'Execution'; Category = 'Network'; Description = 'After driver load, rescan PnP, initialize WinPE networking, identify wireless adapters, and discover visible SSIDs without associating.'; IsMutating = $true; Parameters = @(); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'drivers.inventory'; Phase = 'Inventory'; Category = 'Drivers'; Description = 'Show driver inventory and explicit driver-loading capability state.'; IsMutating = $false; Parameters = @(); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'drivers.offline.discover'; Phase = 'Inventory'; Category = 'Drivers'; Description = 'Discover offline Windows installations and rank only compatible NIC INFs from their Driver Stores.'; IsMutating = $false; Parameters = @('HardwareCandidate','WindowsInstallation'); RequiredParameters = @('HardwareCandidate') }
        [pscustomobject][ordered]@{ Name = 'drivers.auto.recover'; Phase = 'Execution'; Category = 'Drivers'; Description = 'Find prioritized devices missing drivers, rank compatible offline Driver Store packages, try each candidate once, and verify resulting PnP state.'; IsMutating = $true; Parameters = @('DeviceTarget','WindowsInstallation','SearchRoot','SearchAllDrives','IncludeConnectedDrives','IncludeOther','MaximumCandidatesPerDevice'); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'drivers.external.sources'; Phase = 'Inventory'; Category = 'Drivers'; Description = 'List lettered drives that can be searched for drivers, marking USB and other external media. Read-only; never selects a drive.'; IsMutating = $false; Parameters = @(); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'drivers.external.search'; Phase = 'Inventory'; Category = 'Drivers'; Description = 'Recursively search every listed drive (SearchAllDrives) or explicitly selected drive roots (SearchRoot) for INFs matching devices that are missing drivers (including storage controllers) and rank them. Read-only; loads nothing.'; IsMutating = $false; Parameters = @('SearchRoot','SearchAllDrives','IncludeOther'); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'drivers.load.simulate'; Phase = 'Simulation'; Category = 'Drivers'; Description = 'Plan an explicit INF file or the top-level INF files in a technician-selected directory, with optional hardware-ID matching.'; IsMutating = $false; Parameters = @('Path','HardwareId'); RequiredParameters = @('Path') }
        [pscustomobject][ordered]@{ Name = 'drivers.load.execute'; Phase = 'Execution'; Category = 'Drivers'; Description = 'Load a technician-selected, content-revalidated INF set into the active WinPE session without a destructive-operation confirmation.'; IsMutating = $true; Parameters = @('Plan','Challenge','ConfirmedPlanId','ConfirmationText'); RequiredParameters = @('Plan') }
        [pscustomobject][ordered]@{ Name = 'network.recover'; Phase = 'Execution'; Category = 'Network'; Description = 'After a verified automatic or confirmed explicit driver load, rescan PnP, verify the device, optionally associate Wi-Fi, renew DHCP, classify actual connectivity, and attempt trusted time synchronization.'; IsMutating = $true; Parameters = @('DriverLoadResult','ConnectivityTarget','DnsName','WifiSsid','WifiPassphrase'); RequiredParameters = @('DriverLoadResult','ConnectivityTarget','DnsName') }
        [pscustomobject][ordered]@{ Name = 'diagnostics.inventory'; Phase = 'Inventory'; Category = 'Diagnostics'; Description = 'Show cached diagnostics when the module was enabled.'; IsMutating = $false; Parameters = @(); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'imaging.providers'; Phase = 'Inventory'; Category = 'Imaging'; Description = 'Show imaging provider identities and capabilities.'; IsMutating = $false; Parameters = @(); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'platform.preflight'; Phase = 'Validation'; Category = 'Platform'; Description = 'Validate cached runtime prerequisites without discovery or mutation.'; IsMutating = $false; Parameters = @(); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'platform.diagnostic-shell'; Phase = 'Tool'; Category = 'Platform'; Description = 'Open a contextual PowerShell console and return to the TUI when it exits.'; IsMutating = $false; Parameters = @(); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'platform.command-shell'; Phase = 'Tool'; Category = 'Platform'; Description = 'Open a contextual Command Prompt and return to the TUI when it exits.'; IsMutating = $false; Parameters = @(); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'analytics.destinations'; Phase = 'Inventory'; Category = 'Diagnostics'; Description = 'Discover USB, SD, MMC, or non-system SCSI/SAS paths eligible for an analytics dump.'; IsMutating = $false; Parameters = @(); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'analytics.dump'; Phase = 'Tool'; Category = 'Diagnostics'; Description = 'Collect read-only discovery and diagnostic command output at an explicitly selected external path.'; IsMutating = $false; Parameters = @('EvidenceDirectory','CommandName'); RequiredParameters = @('EvidenceDirectory') }
        [pscustomobject][ordered]@{ Name = 'images.repositories'; Phase = 'Inventory'; Category = 'Imaging'; Description = 'Find repository markers at known locations on local partitions without recursive scanning or mutation.'; IsMutating = $false; Parameters = @('Inventory'); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'images.catalog'; Phase = 'Inventory'; Category = 'Imaging'; Description = 'Read the disposable image catalog from one explicit repository path without hashing or mutation.'; IsMutating = $false; Parameters = @('RepositoryPath'); RequiredParameters = @('RepositoryPath') }
        [pscustomobject][ordered]@{ Name = 'images.layout'; Phase = 'Inventory'; Category = 'Imaging'; Description = 'Read the validated layout document for one explicit available Image Set.'; IsMutating = $false; Parameters = @('RepositoryPath','ImageSetId'); RequiredParameters = @('RepositoryPath','ImageSetId') }
        [pscustomobject][ordered]@{ Name = 'operation.confirmation'; Phase = 'Validation'; Category = 'Safety'; Description = 'Create a content-bound confirmation challenge for an exact simulated plan.'; IsMutating = $false; Parameters = @('Plan'); RequiredParameters = @('Plan') }
        [pscustomobject][ordered]@{ Name = 'capture.verify'; Phase = 'Verification'; Category = 'Capture'; Description = 'Inspect and hash an exact staged capture without writing evidence or publishing it.'; IsMutating = $false; Parameters = @('VerificationPlan'); RequiredParameters = @('VerificationPlan') }
        [pscustomobject][ordered]@{ Name = 'boot-repair.diagnose'; Phase = 'Validation'; Category = 'BootRepair'; Description = 'Perform bounded read-only file diagnosis for one explicit GPT/UEFI Windows and system partition pairing.'; IsMutating = $false; Parameters = @('DiskStableId','WindowsPartitionStableId','WindowsRoot','SystemPartitionStableId','SystemRoot','LayoutSnapshot'); RequiredParameters = @('DiskStableId','WindowsPartitionStableId','WindowsRoot','SystemPartitionStableId','SystemRoot','LayoutSnapshot') }
        [pscustomobject][ordered]@{ Name = 'deployment.verify'; Phase = 'Verification'; Category = 'Deployment'; Description = 'Perform read-only structural verification against the exact completed deployment plan.'; IsMutating = $false; Parameters = @('VerificationPlan'); RequiredParameters = @('VerificationPlan') }
        [pscustomobject][ordered]@{ Name = 'restore.verify'; Phase = 'Verification'; Category = 'Restore'; Description = 'Perform read-only structural verification against the exact completed deployment plan.'; IsMutating = $false; Parameters = @('VerificationPlan'); RequiredParameters = @('VerificationPlan') }
        [pscustomobject][ordered]@{ Name = 'boot-repair.verify'; Phase = 'Verification'; Category = 'BootRepair'; Description = 'Verify stable targets, boot artifacts, and a Windows loader entry through read-only BCD enumeration.'; IsMutating = $false; Parameters = @('VerificationPlan'); RequiredParameters = @('VerificationPlan') }
        [pscustomobject][ordered]@{ Name = 'layout.verify'; Phase = 'Verification'; Category = 'Layout'; Description = 'Verify exact GPT partition order, sizes, types, filesystems, and WinRE visibility without mutation.'; IsMutating = $false; Parameters = @('VerificationPlan'); RequiredParameters = @('VerificationPlan') }
        [pscustomobject][ordered]@{ Name = 'capture.execute'; Phase = 'Execution'; Category = 'Capture'; Description = 'Execute an exactly confirmed, revalidated single-WIM capture plan with persisted checkpoints and bounded cancellation.'; IsMutating = $true; Parameters = @('Plan','Challenge','ConfirmedPlanId','ConfirmationText','CancellationToken'); RequiredParameters = @('Plan','Challenge','ConfirmedPlanId','ConfirmationText') }
        [pscustomobject][ordered]@{Name='restore.vhdx.images';Phase='Inventory';Category='Restore';Description='List VHDX capture sets directly under the standard EvacVhdxCaptures folder on local drives.';IsMutating=$false;Parameters=@('Inventory');RequiredParameters=@()}
        [pscustomobject][ordered]@{Name='restore.vhdx.sources';Phase='Inventory';Category='Restore';Description='List verified capture-set disk choices.';IsMutating=$false;Parameters=@('CaptureSetPath');RequiredParameters=@('CaptureSetPath')}
        [pscustomobject][ordered]@{Name='restore.vhdx.targets';Phase='Inventory';Category='Restore';Description='Inspect a selected VHDX read-only and list eligible targets.';IsMutating=$false;Parameters=@('CaptureSetPath','ImageFileName','Inventory');RequiredParameters=@('CaptureSetPath','ImageFileName')}
        [pscustomobject][ordered]@{Name='restore.vhdx.plan';Phase='Simulation';Category='Restore';Description='Review an explicitly selected same-capacity VHDX disk overwrite.';IsMutating=$false;Parameters=@('CaptureSetPath','ImageFileName','TargetDiskStableId');RequiredParameters=@('CaptureSetPath','ImageFileName','TargetDiskStableId')}
        [pscustomobject][ordered]@{Name='restore.vhdx.execute';Phase='Execution';Category='Restore';Description='Restore and verify a held VHDX logical disk after confirmation; keep the target offline.';IsMutating=$true;Parameters=@('Plan','Challenge','ConfirmedPlanId','ConfirmationText','CancellationToken');RequiredParameters=@('Plan','Challenge','ConfirmedPlanId','ConfirmationText')}
        [pscustomobject][ordered]@{ Name = 'capture.vhdx.inventory'; Phase = 'Inventory'; Category = 'Capture'; Description = 'Read-only whole-disk capture discovery and encryption assessment.'; IsMutating = $false; Parameters = @(); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'capture.vhdx.plan'; Phase = 'Simulation'; Category = 'Capture'; Description = 'Plan offline VHDX capture from explicitly selected source disks to a separate NTFS partition.'; IsMutating = $false; Parameters = @('SourceDiskStableId','DestinationDiskStableId','DestinationPartitionStableId','DestinationRoot','Name','Mode'); RequiredParameters = @('SourceDiskStableId','DestinationDiskStableId','DestinationPartitionStableId','DestinationRoot','Name') }
        [pscustomobject][ordered]@{ Name = 'capture.vhdx.execute'; Phase = 'Execution'; Category = 'Capture'; Description = 'Clone, fully verify, restore source flags, and publish a whole-disk VHDX capture set after one affirmative review.'; IsMutating = $true; Parameters = @('Plan','Challenge','ConfirmedPlanId','ConfirmationText','CleanShutdownConfirmed'); RequiredParameters = @('Plan','Challenge','ConfirmedPlanId','ConfirmationText','CleanShutdownConfirmed') }
        [pscustomobject][ordered]@{ Name = 'deployment.execute'; Phase = 'Execution'; Category = 'Deployment'; Description = 'Apply an image to an explicitly selected empty partition, provision UEFI boot files, and write bound evidence after fresh confirmation.'; IsMutating = $true; Parameters = @('Plan','Challenge','ConfirmedPlanId','ConfirmationText','CancellationToken'); RequiredParameters = @('Plan','Challenge','ConfirmedPlanId','ConfirmationText') }
        [pscustomobject][ordered]@{ Name = 'restore.execute'; Phase = 'Execution'; Category = 'Restore'; Description = 'Restore a Windows volume capture to an explicitly selected empty partition, provision UEFI boot files, and write bound evidence after fresh confirmation.'; IsMutating = $true; Parameters = @('Plan','Challenge','ConfirmedPlanId','ConfirmationText','CancellationToken'); RequiredParameters = @('Plan','Challenge','ConfirmedPlanId','ConfirmationText') }
        [pscustomobject][ordered]@{ Name = 'boot-repair.execute'; Phase = 'Execution'; Category = 'BootRepair'; Description = 'Rebuild UEFI boot files for exactly confirmed and freshly revalidated Windows and system partitions.'; IsMutating = $true; Parameters = @('Plan','Challenge','ConfirmedPlanId','ConfirmationText','CancellationToken'); RequiredParameters = @('Plan','Challenge','ConfirmedPlanId','ConfirmationText') }
        [pscustomobject][ordered]@{ Name = 'layout.execute'; Phase = 'Execution'; Category = 'Layout'; Description = 'Erase one exactly confirmed disk and reconstruct its EFI, MSR, and Windows GPT layout after fresh stable-identity revalidation.'; IsMutating = $true; Parameters = @('Plan','Challenge','ConfirmedPlanId','ConfirmationText','CancellationToken'); RequiredParameters = @('Plan','Challenge','ConfirmedPlanId','ConfirmationText') }
        [pscustomobject][ordered]@{ Name = 'machine.capture.assess'; Phase = 'Inventory'; Category = 'MachineRecovery'; Description = 'Assess every partition on one explicitly selected offline Windows disk for future machine backup; reports blockers and never authorizes mutation.'; IsMutating = $false; Parameters = @('SourceDiskStableId','WindowsPartitionStableId'); RequiredParameters = @('SourceDiskStableId','WindowsPartitionStableId') }
        [pscustomobject][ordered]@{ Name = 'restore.inspect'; Phase = 'Inventory'; Category = 'Restore'; Description = 'Read and hash one volume-capture image and report the free space its restore needs, so nothing is erased for an image that cannot be restored.'; IsMutating = $false; Parameters = @('RepositoryId','RepositoryPath','ImageSetId','ProviderId','VerificationAttemptId'); RequiredParameters = @('RepositoryId','RepositoryPath','ImageSetId','ProviderId') }
        [pscustomobject][ordered]@{ Name = 'restore.targets'; Phase = 'Inventory'; Category = 'Restore'; Description = 'List the disks that could be wiped and the Windows partitions that could be formatted for a restore, with the reason every other one is excluded. Never selects a target.'; IsMutating = $false; Parameters = @('RepositoryDiskStableId','RepositoryPartitionStableId','RequiredWindowsBytes','ImageSetId'); RequiredParameters = @('RepositoryDiskStableId','RepositoryPartitionStableId','RequiredWindowsBytes','ImageSetId') }
        [pscustomobject][ordered]@{ Name = 'restore.reformat.simulate'; Phase = 'Simulation'; Category = 'Restore'; Description = 'Validate one existing Windows partition and return an immutable plan to format it, without executing it.'; IsMutating = $false; Parameters = @('TargetDiskStableId','TargetPartitionStableId','RepositoryDiskStableId','RepositoryPartitionStableId','ImageSetId','ProviderId'); RequiredParameters = @('TargetDiskStableId','TargetPartitionStableId','RepositoryDiskStableId','RepositoryPartitionStableId','ImageSetId','ProviderId') }
        [pscustomobject][ordered]@{ Name = 'restore.reformat.execute'; Phase = 'Execution'; Category = 'Restore'; Description = 'Format one exactly confirmed NTFS Windows partition after fresh stable-identity revalidation; no other partition is changed.'; IsMutating = $true; Parameters = @('Plan','Challenge','ConfirmedPlanId','ConfirmationText'); RequiredParameters = @('Plan','Challenge','ConfirmedPlanId','ConfirmationText') }
        [pscustomobject][ordered]@{ Name = 'restore.target.access-paths'; Phase = 'Execution'; Category = 'Restore'; Description = 'Give the Windows and EFI partitions of one restore target a drive letter when they lack one. Changes drive letters only, never data.'; IsMutating = $true; Parameters = @('DiskStableId','WindowsPartitionStableId','SystemPartitionStableId'); RequiredParameters = @('DiskStableId','WindowsPartitionStableId','SystemPartitionStableId') }
        [pscustomobject][ordered]@{ Name = 'storage.wipe.targets'; Phase = 'Inventory'; Category = 'Storage'; Description = 'List eligible disks for a quick partition clear and explain exclusions; never selects one.'; IsMutating = $false; Parameters = @(); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'storage.wipe.plan'; Phase = 'Simulation'; Category = 'Storage'; Description = 'Review clearing the partitions of one explicitly selected disk, leaving it RAW.'; IsMutating = $false; Parameters = @('TargetDiskStableId'); RequiredParameters = @('TargetDiskStableId') }
        [pscustomobject][ordered]@{ Name = 'storage.wipe.execute'; Phase = 'Execution'; Category = 'Storage'; Description = 'Clear the confirmed disk partition layout in WinPE and verify it is RAW; does not zero every sector.'; IsMutating = $true; Parameters = @('Plan','Challenge','ConfirmedPlanId','ConfirmationText'); RequiredParameters = @('Plan','Challenge','ConfirmedPlanId','ConfirmationText') }
        [pscustomobject][ordered]@{ Name = 'restore.macrium.images'; Phase = 'Inventory'; Category = 'Restore'; Description = 'Read-only search of connected volumes for Macrium Reflect image files (.mrimg). Lists choices; never selects one.'; IsMutating = $false; Parameters = @('Inventory'); RequiredParameters = @() }
        [pscustomobject][ordered]@{ Name = 'restore.macrium.inspect'; Phase = 'Inventory'; Category = 'Restore'; Description = 'Read one explicitly selected .mrimg, check its index checksum and report its disk layout; Full also checks every data block.'; IsMutating = $false; Parameters = @('ImagePath','Full'); RequiredParameters = @('ImagePath') }
        [pscustomobject][ordered]@{ Name = 'restore.macrium.targets'; Phase = 'Inventory'; Category = 'Restore'; Description = 'List the disks a .mrimg could be restored to, with the reason every other disk is excluded. Never selects a target.'; IsMutating = $false; Parameters = @('ImagePath','Inventory'); RequiredParameters = @('ImagePath') }
        [pscustomobject][ordered]@{ Name = 'restore.macrium.plan'; Phase = 'Simulation'; Category = 'Restore'; Description = 'Plan restoring one .mrimg to one explicitly selected whole disk, listing every partition that will be destroyed.'; IsMutating = $false; Parameters = @('ImagePath','TargetDiskStableId'); RequiredParameters = @('ImagePath','TargetDiskStableId') }
        [pscustomobject][ordered]@{ Name = 'restore.macrium.execute'; Phase = 'Execution'; Category = 'Restore'; Description = 'Verify the image, erase the exactly confirmed disk, write the image partitions and partition table, and read every block back.'; IsMutating = $true; Parameters = @('Plan','Challenge','ConfirmedPlanId','ConfirmationText'); RequiredParameters = @('Plan','Challenge','ConfirmedPlanId','ConfirmationText') }
        [pscustomobject][ordered]@{ Name='restore.efi.simulate';Phase='Simulation';Category='Restore';Description='Plan creating a missing EFI partition on the selected restore disk, using free space or a reviewed empty-Windows shrink.';IsMutating=$false;Parameters=@('TargetDiskStableId','TargetWindowsPartitionStableId','WindowsRoot','RepositoryDiskStableId','RepositoryPartitionStableId','RequiredWindowsBytes','ImageSetId','WindowsWillBeFormatted');RequiredParameters=@('TargetDiskStableId','TargetWindowsPartitionStableId','WindowsRoot','RepositoryDiskStableId','RepositoryPartitionStableId','RequiredWindowsBytes','ImageSetId') }
        [pscustomobject][ordered]@{ Name='restore.efi.execute';Phase='Execution';Category='Restore';Description='Execute an exactly confirmed missing-EFI preparation plan with fresh target checks.';IsMutating=$true;Parameters=@('Plan','Challenge','ConfirmedPlanId','ConfirmationText');RequiredParameters=@('Plan','Challenge','ConfirmedPlanId','ConfirmationText') }
        [pscustomobject][ordered]@{ Name = 'capture.evidence.simulate'; Phase = 'Simulation'; Category = 'Capture'; Description = 'Return a confirmation-ready plan for persisting exact successful verification evidence.'; IsMutating = $false; Parameters = @('VerificationPlan','VerificationResult'); RequiredParameters = @('VerificationPlan','VerificationResult') }
        [pscustomobject][ordered]@{ Name = 'capture.evidence.execute'; Phase = 'Execution'; Category = 'Capture'; Description = 'Persist exactly confirmed verification evidence after fresh read-only verification.'; IsMutating = $true; Parameters = @('Plan','Challenge','ConfirmedPlanId','ConfirmationText'); RequiredParameters = @('Plan','Challenge','ConfirmedPlanId','ConfirmationText') }
        [pscustomobject][ordered]@{ Name = 'capture.publish.simulate'; Phase = 'Simulation'; Category = 'Capture'; Description = 'Return a confirmation-ready repository publication plan for verified staging.'; IsMutating = $false; Parameters = @('RepositoryPath','StagingOperationId'); RequiredParameters = @('RepositoryPath','StagingOperationId') }
        [pscustomobject][ordered]@{ Name = 'capture.publish.execute'; Phase = 'Execution'; Category = 'Capture'; Description = 'Publish an exactly confirmed, freshly revalidated staged Image Set.'; IsMutating = $true; Parameters = @('Plan','Challenge','ConfirmedPlanId','ConfirmationText'); RequiredParameters = @('Plan','Challenge','ConfirmedPlanId','ConfirmationText') }
        [pscustomobject][ordered]@{
            Name = 'capture.simulate'; Phase = 'Simulation'; Category = 'Capture'; IsMutating = $false
            Description = 'Validate inputs and return an immutable offline capture plan without executing it.'
            Parameters = @('CaptureType','SourceRoot','SourcePartitionStableId','SourceDiskStableId','DestinationDiskStableId','DestinationPartitionStableId','SourceSizeBytes','RepositoryId','RepositoryPath','ProviderId','FriendlyName','Compression','RepositoryMaximumFileBytes','LayoutSnapshot','ConfirmGeneralized','ConflictingGeneralizationEvidence','OverrideConflictingGeneralizationEvidence','ImageSetId')
            RequiredParameters = @('CaptureType','SourceRoot','SourcePartitionStableId','SourceDiskStableId','DestinationDiskStableId','DestinationPartitionStableId','SourceSizeBytes','RepositoryId','RepositoryPath','ProviderId','FriendlyName')
        }
        [pscustomobject][ordered]@{
            Name = 'deployment.simulate'; Phase = 'Simulation'; Category = 'Deployment'; IsMutating = $false
            Description = 'Validate inputs and return an immutable existing-layout deployment plan without executing it.'
            Parameters = @('RepositoryId','RepositoryPath','RepositoryDiskStableId','RepositoryPartitionStableId','ImageSetId','ImageIndex','TargetDiskStableId','TargetWindowsPartitionStableId','TargetWindowsRoot','TargetSystemPartitionStableId','TargetSystemRoot','TargetDiskSizeBytes','TargetWindowsPartitionSizeBytes','TargetLayoutSnapshot','ProviderId','AcknowledgeExistingWindowsReplacement')
            RequiredParameters = @('RepositoryId','RepositoryPath','RepositoryDiskStableId','RepositoryPartitionStableId','ImageSetId','ImageIndex','TargetDiskStableId','TargetWindowsPartitionStableId','TargetWindowsRoot','TargetSystemPartitionStableId','TargetSystemRoot','TargetDiskSizeBytes','TargetWindowsPartitionSizeBytes','TargetLayoutSnapshot','ProviderId')
        }
        [pscustomobject][ordered]@{
            Name = 'restore.simulate'; Phase = 'Simulation'; Category = 'Restore'; IsMutating = $false
            Description = 'Validate inputs and return an immutable existing-layout Windows volume restore plan without executing it.'
            Parameters = @('RepositoryId','RepositoryPath','RepositoryDiskStableId','RepositoryPartitionStableId','ImageSetId','ImageIndex','TargetDiskStableId','TargetWindowsPartitionStableId','TargetWindowsRoot','TargetSystemPartitionStableId','TargetSystemRoot','TargetDiskSizeBytes','TargetWindowsPartitionSizeBytes','TargetLayoutSnapshot','ProviderId','VerificationAttemptId')
            RequiredParameters = @('RepositoryId','RepositoryPath','RepositoryDiskStableId','RepositoryPartitionStableId','ImageSetId','ImageIndex','TargetDiskStableId','TargetWindowsPartitionStableId','TargetWindowsRoot','TargetSystemPartitionStableId','TargetSystemRoot','TargetDiskSizeBytes','TargetWindowsPartitionSizeBytes','TargetLayoutSnapshot','ProviderId')
        }
        [pscustomobject][ordered]@{
            Name = 'boot-repair.simulate'; Phase = 'Simulation'; Category = 'BootRepair'; IsMutating = $false
            Description = 'Validate a bounded diagnosis and return an immutable boot-repair plan without executing it.'
            Parameters = @('Diagnosis','ProviderId','AcknowledgeBootConfigurationReplacement')
            RequiredParameters = @('Diagnosis','ProviderId')
        }
        [pscustomobject][ordered]@{
            Name = 'layout.simulate'; Phase = 'Simulation'; Category = 'Layout'; IsMutating = $false
            Description = 'Validate an explicit target snapshot and return an immutable bare-metal layout plan without executing it.'
            Parameters = @('TargetDiskStableId','TargetDiskSnapshot','ImageSetId','DesiredLayout','ProviderId')
            RequiredParameters = @('TargetDiskStableId','TargetDiskSnapshot','ImageSetId','DesiredLayout','ProviderId')
        }
    )
}

function Get-PrimeCommandBrowserProfileListing {
    <# Read-only: fresh inventory, then marker checks at each lettered drive root. #>
    [CmdletBinding()]
    param()
    $inventory = Get-PrimeFreshStorageInventory
    $runtimeRoot = if ([string]::IsNullOrWhiteSpace([string]$env:SystemRoot)) { $null }
        else { Get-PrimeCommandAccessRoot -Path ([string]$env:SystemRoot) }
    $profiles = New-Object System.Collections.Generic.List[object]
    $drives = New-Object System.Collections.Generic.List[object]
    $warnings = New-Object System.Collections.Generic.List[string]
    foreach ($partition in @($inventory.Partitions)) {
        $root = @($partition.AccessPaths | Where-Object { [string]$_ -match '^[A-Za-z]:\\$' } | Select-Object -First 1)
        if ($root.Count -ne 1) { continue }
        $root = [string]$root[0]
        $isRuntime = $runtimeRoot -and $root.TrimEnd('\') -ieq $runtimeRoot.TrimEnd('\')
        $found = @()
        try { $found = @(Find-PrimeBrowserProfile -SearchRoot @($root)) }
        catch { $warnings.Add(('Could not inspect browser profile marker at {0}.' -f $root)); continue }
        foreach ($entry in $found) {
            $profiles.Add([pscustomobject][ordered]@{
                ProfileRoot=$entry.ProfileRoot; ProfileId=$entry.ProfileId; FriendlyName=$entry.FriendlyName
                State=$entry.State; Reason=$entry.Reason; CanSelect=($entry.State -eq 'Available')
                DiskNumber=$partition.DiskNumber; PartitionNumber=$partition.PartitionNumber
            })
        }
        $blocker = if ($isRuntime) { 'Temporary recovery runtime drive.' }
            elseif ($partition.IsReadOnly -ne $false) { 'Read-only or unknown write state.' }
            elseif ($partition.IsSystem -eq $true -or $partition.IsBoot -eq $true) { 'System or boot partition.' }
            elseif ($found.Count -ne 0) { 'Already has a EvacBrowser folder.' }
            else { $null }
        $drives.Add([pscustomobject][ordered]@{
            Root=$root; Label=$partition.FileSystemLabel; FileSystem=$partition.FileSystem
            FreeBytes=$partition.SizeRemainingBytes; DiskNumber=$partition.DiskNumber
            PartitionNumber=$partition.PartitionNumber; CanCreate=($null -eq $blocker); Reason=$blocker
        })
    }
    [pscustomobject]@{ Profiles=$profiles.ToArray(); Drives=$drives.ToArray(); SearchWarnings=$warnings.ToArray() }
}

function Get-PrimeCommandDriveInfo {
    <# Mockable fallback listing of ready fixed and removable lettered drives. #>
    [CmdletBinding()]
    param()
    return @([IO.DriveInfo]::GetDrives() | Where-Object {
            $_.IsReady -and $_.DriveType -in @([IO.DriveType]::Fixed, [IO.DriveType]::Removable)
        } | ForEach-Object {
            [pscustomobject][ordered]@{
                Root=[string]$_.RootDirectory.FullName; Label=[string]$_.VolumeLabel
                FileSystem=[string]$_.DriveFormat; SizeBytes=[int64]$_.TotalSize
                IsExternal=$_.DriveType -eq [IO.DriveType]::Removable
            }
        })
}

function Get-PrimeCommandExternalDriverSource {
    <#
    Read-only: fresh inventory, then every lettered drive other than the runtime
    drive. If the inventory is unavailable or lists nothing, fall back to the
    ready lettered drives the OS reports.
    #>
    [CmdletBinding()]
    param()
    $runtimeRoot = if ([string]::IsNullOrWhiteSpace([string]$env:SystemRoot)) { $null }
        else { Get-PrimeCommandAccessRoot -Path ([string]$env:SystemRoot) }
    $sources = New-Object System.Collections.Generic.List[object]
    try {
        $inventory = Get-PrimeFreshStorageInventory
        foreach ($partition in @($inventory.Partitions)) {
            $root = @($partition.AccessPaths | Where-Object { [string]$_ -match '^[A-Za-z]:\\$' } | Select-Object -First 1)
            if ($root.Count -ne 1) { continue }
            $root = [string]$root[0]
            if ($runtimeRoot -and $root.TrimEnd('\') -ieq $runtimeRoot.TrimEnd('\')) { continue }
            $disk = @($inventory.Disks | Where-Object { $_.DiskNumber -eq $partition.DiskNumber } | Select-Object -First 1)
            $sources.Add([pscustomobject][ordered]@{
                Root=$root; Label=$partition.FileSystemLabel; FileSystem=$partition.FileSystem
                SizeBytes=$partition.Size; DiskNumber=$partition.DiskNumber; PartitionNumber=$partition.PartitionNumber
                BusType=$(if ($disk.Count -eq 1) { $disk[0].BusType } else { $null })
                IsExternal=$(if ($disk.Count -eq 1) { $disk[0].IsExternal -eq $true } else { $false })
            })
        }
    }
    catch { Write-Verbose "Storage inventory unavailable for driver sources: $($_.Exception.Message)" }
    if ($sources.Count -eq 0) {
        foreach ($drive in @(Get-PrimeCommandDriveInfo)) {
            if ($runtimeRoot -and ([string]$drive.Root).TrimEnd('\') -ieq $runtimeRoot.TrimEnd('\')) { continue }
            $sources.Add([pscustomobject][ordered]@{
                Root=[string]$drive.Root; Label=$drive.Label; FileSystem=$drive.FileSystem
                SizeBytes=$drive.SizeBytes; DiskNumber=$null; PartitionNumber=$null
                BusType=$null; IsExternal=[bool]$drive.IsExternal
            })
        }
    }
    return @($sources.ToArray() | Sort-Object @{Expression='IsExternal';Descending=$true}, Root)
}

function Assert-PrimeCommandExternalDriverSource {
    <# The root must be one of the freshly listed drives; nothing is inferred from a path. #>
    [CmdletBinding()]
    param ([Parameter(Mandatory)][string]$Path)
    $full = [IO.Path]::GetFullPath($Path)
    $root = Get-PrimeCommandAccessRoot -Path $full
    $match = @(Get-PrimeCommandExternalDriverSource | Where-Object { [string]$_.Root -ieq $root })
    if ($match.Count -ne 1) { throw 'Select a drive from the freshly listed driver sources.' }
    if (-not [IO.Directory]::Exists($full)) { throw "The driver source folder was not found: $full" }
    return $full
}

function Resolve-PrimeCommandExternalDriverRoot {
    <# SearchAllDrives expands to every freshly listed drive; SearchRoot entries must each be a listed drive. #>
    [CmdletBinding()]
    param ([Parameter(Mandatory)][hashtable]$Parameters)
    if ($Parameters.ContainsKey('SearchAllDrives') -and [bool]$Parameters.SearchAllDrives) {
        $roots = @(Get-PrimeCommandExternalDriverSource | ForEach-Object { [string]$_.Root })
        if ($roots.Count -eq 0) { throw 'No searchable drives were found.' }
        return $roots
    }
    if (-not $Parameters.ContainsKey('SearchRoot')) { return @() }
    return @(@($Parameters.SearchRoot) | ForEach-Object { Assert-PrimeCommandExternalDriverSource -Path ([string]$_) })
}

function Invoke-PrimeCommandComputerThenDrivers {
    <#
    Runs the offline-Windows driver search first, then searches every connected
    drive (other than the Windows volumes already searched) for the targets that
    remain unresolved. Session-only driver loading, verified per device.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][hashtable]$PrimeParameters,
        [AllowEmptyCollection()][object[]]$Installation = @()
    )
    $unresolvedStates = @('NoCompatibleDriver', 'CandidatesExhausted')
    $first = $null
    $remaining = @($PrimeParameters.DeviceTarget)
    if ($Installation.Count -gt 0) {
        $computerParameters = $PrimeParameters.Clone()
        $computerParameters.WindowsInstallation = $Installation
        $first = Prime.DriverLoading\Invoke-PrimeAutomaticDriverRecovery @computerParameters
        $remaining = @($first.Devices | Where-Object { $_.State -in $unresolvedStates } |
                ForEach-Object { $_.Target })
    }
    if ($remaining.Count -eq 0) {
        if ($null -eq $first) { throw 'No Windows installation or searchable drive was found.' }
        return $first
    }
    $searchedRoots = @($Installation | ForEach-Object {
            $path = [string]$_.WindowsPath
            if (-not [string]::IsNullOrWhiteSpace($path)) { (Get-PrimeCommandAccessRoot -Path $path).TrimEnd('\') }
        })
    $roots = @(Get-PrimeCommandExternalDriverSource | ForEach-Object { [string]$_.Root } |
            Where-Object { $searchedRoots -notcontains $_.TrimEnd('\') })
    if ($roots.Count -eq 0) {
        if ($null -eq $first) { throw 'No Windows installation or searchable drive was found.' }
        return $first
    }
    $driveParameters = @{
        Architecture = $PrimeParameters.Architecture
        IncludeOther = $PrimeParameters.IncludeOther
        DeviceTarget = $remaining
        SearchRoot   = $roots
    }
    if ($PrimeParameters.ContainsKey('MaximumCandidatesPerDevice')) {
        $driveParameters.MaximumCandidatesPerDevice = $PrimeParameters.MaximumCandidatesPerDevice
    }
    $second = Prime.DriverLoading\Invoke-PrimeAutomaticDriverRecovery @driveParameters
    if ($null -eq $first) { return $second }
    $devices = @(@($first.Devices | Where-Object { $_.State -notin $unresolvedStates }) + @($second.Devices))
    $failed = @($devices | Where-Object { $_.State -in $unresolvedStates }).Count
    $recovered = @($devices | Where-Object State -eq 'Recovered').Count
    return [pscustomobject][ordered]@{
        SchemaId = $first.SchemaId; SchemaVersion = $first.SchemaVersion
        StartedAtUtc = $first.StartedAtUtc; CompletedAtUtc = $second.CompletedAtUtc
        Status = $(if ($failed -eq 0) { 'Succeeded' } elseif ($recovered -gt 0) { 'SucceededWithWarnings' } else { 'Failed' })
        TargetCount = $first.TargetCount; RecoveredCount = $recovered
        AlreadyFunctionalCount = @($devices | Where-Object State -eq 'AlreadyFunctional').Count
        FailedCount = $failed
        Search = [pscustomobject][ordered]@{ Computer = $first.Search; ConnectedDrives = $second.Search }
        Devices = $devices
    }
}

function Invoke-PrimeCommand {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][ValidateNotNullOrEmpty()][string]$Name,
        [Parameter(Mandatory)][object]$Context,
        [hashtable]$Parameters = @{}
    )

    Assert-PrimeCommandContext -Context $Context
    $descriptor = @(Get-PrimeCommandCatalog | Where-Object Name -eq $Name)
    if ($descriptor.Count -ne 1) {
        throw "Unknown recovery command: $Name"
    }
    $unexpected = @($Parameters.Keys | Where-Object {
            $_ -notin @($descriptor[0].Parameters)
        })
    if ($unexpected.Count -ne 0) {
        throw "EVAC command '$Name' received undeclared parameters: $($unexpected -join ', ')."
    }
    $missing = @($descriptor[0].RequiredParameters | Where-Object {
            -not $Parameters.ContainsKey($_) -or $null -eq $Parameters[$_]
        })
    if ($missing.Count -ne 0) {
        throw "EVAC command '$Name' requires parameters: $($missing -join ', ')."
    }

    $operationId = [Guid]::NewGuid()
    if($Name -like 'restore.vhdx.*'){
        try{
            $data=switch($Name){
                'restore.vhdx.images' {Get-PrimeVhdxRestoreImages @Parameters}
                'restore.vhdx.sources' {@(Get-PrimeVhdxRestoreSources @Parameters)}
                'restore.vhdx.targets' {Get-PrimeVhdxRestoreAssessment @Parameters}
                'restore.vhdx.plan' {New-PrimeVhdxRestorePlan @Parameters}
                'restore.vhdx.execute' {
                    if(-not $Context.Environment.IsWinPE){throw 'VHDX disk restoration requires WinPE.'}
                    Invoke-PrimeVhdxRestore @Parameters
                }
            }
            return New-PrimeOperationResult -OperationId $operationId -OperationType $Name -Status Succeeded -Data $data
        }catch{
            return New-PrimeOperationResult -OperationId $operationId -OperationType $Name -Status Failed -Errors @(
                (New-PrimeOperationError -Code 'VhdxRestore.Rejected' -Category Safety -Stage $Name -Message $_.Exception.Message -SuggestedAction 'Keep incomplete targets offline. Reinspect the source and explicitly selected target before retrying.')
            ) -Data ([pscustomobject]@{TargetMutationStarted=[bool]$_.Exception.Data['TargetMutationStarted'];TargetMayBeOffline=[bool]$_.Exception.Data['TargetMayBeOffline'];JournalPath=$_.Exception.Data['JournalPath']})
        }
    }
    if ($Name -like 'capture.vhdx.*') {
        try {
            $data = switch ($Name) {
                'capture.vhdx.inventory' { Get-PrimeVhdxCaptureInventory }
                'capture.vhdx.plan' { New-PrimeVhdxCapturePlan @Parameters }
                'capture.vhdx.execute' {
                    if (-not $Context.Environment.IsWinPE) { throw 'VHDX capture execution requires WinPE.' }
                    Invoke-PrimeVhdxCapture @Parameters -RuntimeIdentity $Context.RuntimeIdentity
                }
            }
            return New-PrimeOperationResult -OperationId $operationId -OperationType $Name -Status Succeeded -Data $data
        } catch {
            return New-PrimeOperationResult -OperationId $operationId -OperationType $Name -Status Failed -Errors @(
                (New-PrimeOperationError -Code 'VhdxCapture.Rejected' -Category Safety -Stage $Name -Message $_.Exception.Message -SuggestedAction 'Use fresh explicit disk selections; preserve any .partial staging directory and inspect failure.json.'))
        }
    }
    if ($Name -like 'storage.wipe.*') {
        try {
            $data = switch ($Name) {
                'storage.wipe.targets' { Get-PrimeDiskWipeTargets -Inventory (Get-PrimeFreshStorageInventory) }
                'storage.wipe.plan' { New-PrimeDiskWipePlan -TargetDiskStableId $Parameters.TargetDiskStableId -Inventory (Get-PrimeFreshStorageInventory) }
                'storage.wipe.execute' {
                    if (-not $Context.Environment.IsWinPE) { throw 'Disk clearing requires WinPE.' }
                    Invoke-PrimeDiskWipe @Parameters
                }
            }
            return New-PrimeOperationResult -OperationId $operationId -OperationType $Name -Status Succeeded -Data $data
        } catch {
            return New-PrimeOperationResult -OperationId $operationId -OperationType $Name -Status Failed -Errors @(
                (New-PrimeOperationError -Code 'DiskClear.Rejected' -Category Safety -Stage $Name -Message $_.Exception.Message -SuggestedAction 'Reinspect the selected disk and review a fresh plan before retrying.')) -Data ([pscustomobject]@{
                    Journal = $_.Exception.Data['PrimeJournal']
                    TargetMutationStarted = [bool]$_.Exception.Data['TargetMutationStarted']
                    ReinspectionRequired = [bool]$_.Exception.Data['TargetMutationStarted']
                })
        }
    }
    if ($Name -like 'restore.macrium.*') {
        try {
            $data = switch ($Name) {
                'restore.macrium.images' {
                    $inventory = if ($Parameters.ContainsKey('Inventory')) { $Parameters.Inventory } else { Get-PrimeFreshStorageInventory }
                    @(Find-PrimeMacriumImageFile -Inventory $inventory)
                }
                'restore.macrium.inspect' {
                    if ($Parameters.ContainsKey('Full') -and [bool]$Parameters.Full) { Test-PrimeMacriumImage -ImagePath $Parameters.ImagePath }
                    else { Get-PrimeMacriumImage -ImagePath $Parameters.ImagePath }
                }
                'restore.macrium.targets' {
                    $inventory = if ($Parameters.ContainsKey('Inventory')) { $Parameters.Inventory } else { Get-PrimeFreshStorageInventory }
                    Get-PrimeMacriumRestoreTargets -Inventory $inventory -Image (Get-PrimeMacriumImage -ImagePath $Parameters.ImagePath)
                }
                'restore.macrium.plan' {
                    New-PrimeMacriumRestorePlan -ImagePath $Parameters.ImagePath -TargetDiskStableId $Parameters.TargetDiskStableId -Inventory (Get-PrimeFreshStorageInventory)
                }
                'restore.macrium.execute' {
                    if (-not $Context.Environment.IsWinPE) { throw 'Restoring a Macrium image requires WinPE.' }
                    Invoke-PrimeMacriumRestore @Parameters
                }
            }
            return New-PrimeOperationResult -OperationId $operationId -OperationType $Name -Status Succeeded -Data $data
        } catch {
            return New-PrimeOperationResult -OperationId $operationId -OperationType $Name -Status Failed -Errors @(
                (New-PrimeOperationError -Code 'MacriumRestore.Rejected' -Category Safety -Stage $Name -Message $_.Exception.Message -SuggestedAction 'Check the image and disk selection. Reinspect the target if mutation began; review a fresh plan before retrying.')) -Data ([pscustomobject]@{
                    Journal = $_.Exception.Data['PrimeJournal']
                    TargetMutationStarted = [bool]$_.Exception.Data['TargetMutationStarted']
                    ReinspectionRequired = [bool]$_.Exception.Data['TargetMutationStarted']
                })
        }
    }
    if ($Name -eq 'platform.preflight') {
        $report = Test-PrimeRuntimePreflight -Context $Context
        $errors = @()
        if (-not $report.Passed) {
            $errors = @($report.Checks | Where-Object {
                    -not $_.Passed -and $_.Importance -eq 'Required'
                } | ForEach-Object {
                    New-PrimeOperationError `
                        -Code "Preflight.$($_.Name)" `
                        -Category Validation `
                        -Stage 'Preflight' `
                        -Message $_.Detail `
                        -SuggestedAction $_.SuggestedAction
                })
        }
        return New-PrimeOperationResult `
            -OperationId $operationId `
            -OperationType $Name `
            -Status $(if ($report.Passed) { 'Succeeded' } else { 'Failed' }) `
            -Data $report `
            -Errors $errors
    }
    if ($Name -eq 'operation.confirmation') {
        try {
            $challenge = New-PrimeOperationConfirmationChallenge `
                -OperationPlan $Parameters.Plan
            return New-PrimeOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Succeeded `
                -Data (Copy-PrimeCommandData $challenge)
        }
        catch {
            $errorRecord = New-PrimeOperationError `
                -Code 'Confirmation.PlanRejected' `
                -Category Validation `
                -Stage $Name `
                -Message 'The plan could not be prepared for confirmation.' `
                -TechnicalDetails $_.Exception.Message `
                -SuggestedAction 'Simulate the workflow again and submit the exact returned plan.'
            return New-PrimeOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Failed `
                -Errors @($errorRecord)
        }
    }
    if ($Name -eq 'boot-repair.diagnose') {
        try {
            $diagnosis = Get-PrimeBootDiagnosis `
                -DiskStableId ([string]$Parameters.DiskStableId) `
                -WindowsPartitionStableId ([string]$Parameters.WindowsPartitionStableId) `
                -WindowsRoot ([string]$Parameters.WindowsRoot) `
                -SystemPartitionStableId ([string]$Parameters.SystemPartitionStableId) `
                -SystemRoot ([string]$Parameters.SystemRoot) `
                -LayoutSnapshot $Parameters.LayoutSnapshot
            return New-PrimeOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Succeeded `
                -Data (Copy-PrimeCommandData $diagnosis)
        }
        catch {
            return New-PrimeOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Failed `
                -Errors @((New-PrimeOperationError `
                        -Code 'BootRepair.DiagnosisRejected' `
                        -Category Validation `
                        -Stage $Name `
                        -Message 'The selected GPT/UEFI boot pairing could not be diagnosed.' `
                        -TechnicalDetails $_.Exception.Message `
                        -SuggestedAction 'Use fresh storage inventory and provide one disk plus distinct Windows and EFI system partitions with stable identities.'))
        }
    }
    if ($Name -eq 'tools.browser.profiles') {
        try {
            $listing = Get-PrimeCommandBrowserProfileListing
            return New-PrimeOperationResult -OperationId $operationId -OperationType $Name -Status Succeeded `
                -Data (Copy-PrimeCommandData $listing)
        }
        catch {
            return New-PrimeOperationResult -OperationId $operationId -OperationType $Name -Status Failed `
                -Errors @((New-PrimeOperationError -Code 'Browser.ProfileDiscoveryFailed' -Category Configuration -Stage $Name `
                        -Message 'Saved browser profiles could not be listed.' -TechnicalDetails $_.Exception.Message))
        }
    }
    if ($Name -eq 'tools.browser.profile.create') {
        try {
            $root = Get-PrimeCommandAccessRoot -Path ([string]$Parameters.Root)
            $candidates = @((Get-PrimeCommandBrowserProfileListing).Drives | Where-Object CanCreate -eq $true)
            if (@($candidates | Where-Object { [string]$_.Root -ieq $root }).Count -ne 1) {
                throw 'Select a drive listed as able to hold a new browser profile.'
            }
            $created = New-PrimeBrowserProfile -Root $root -FriendlyName ([string]$Parameters.FriendlyName)
            return New-PrimeOperationResult -OperationId $operationId -OperationType $Name -Status Succeeded `
                -Data (Copy-PrimeCommandData $created)
        }
        catch {
            return New-PrimeOperationResult -OperationId $operationId -OperationType $Name -Status Failed `
                -Errors @((New-PrimeOperationError -Code 'Browser.ProfileCreateFailed' -Category Validation -Stage $Name `
                        -Message 'The saved browser profile could not be created.' -TechnicalDetails $_.Exception.Message))
        }
    }
    if ($Name -eq 'tools.browser') {
        try {
            $browserParameters = @{ PlatformContext = $Context }
            if ($Parameters.ContainsKey('ProfileRoot') -and
                -not [string]::IsNullOrWhiteSpace([string]$Parameters['ProfileRoot'])) {
                $browserParameters.ProfileRoot = [string]$Parameters['ProfileRoot']
            }
            $browser = Start-PrimeChromium @browserParameters
            return New-PrimeOperationResult -OperationId $operationId -OperationType $Name -Status Succeeded `
                -Data (Copy-PrimeCommandData $browser)
        }
        catch {
            return New-PrimeOperationResult -OperationId $operationId -OperationType $Name -Status Failed `
                -Errors @((New-PrimeOperationError -Code 'Browser.LaunchFailed' -Category Configuration -Stage $Name `
                        -Message 'The portable browser could not be opened.' -TechnicalDetails $_.Exception.Message))
        }
    }
    if ($Name -in @('platform.diagnostic-shell', 'platform.command-shell')) {
        try {
            $shell = if ($Name -eq 'platform.diagnostic-shell') {
                Prime.Diagnostics\Start-PrimeDiagnosticShell `
                    -PlatformContext $Context
            }
            else {
                Prime.Diagnostics\Start-PrimeDiagnosticCommandPrompt `
                    -PlatformContext $Context
            }
            return New-PrimeOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Succeeded `
                -Data (Copy-PrimeCommandData $shell)
        }
        catch {
            return New-PrimeOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Failed `
                -Errors @((New-PrimeOperationError `
                        -Code 'Diagnostics.ShellLaunchFailed' `
                        -Category Configuration `
                        -Stage $Name `
                        -Message 'The requested diagnostic console could not be opened.' `
                        -TechnicalDetails $_.Exception.Message))
        }
    }
    if ($Name -eq 'images.catalog') {
        try {
            $catalog = Get-PrimeImageCatalog `
                -RepositoryPath ([string]$Parameters.RepositoryPath)
            return New-PrimeOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Succeeded `
                -Data (Copy-PrimeCommandData $catalog)
        }
        catch {
            return New-PrimeOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Failed `
                -Errors @((New-PrimeOperationError `
                        -Code 'Images.CatalogFailed' `
                        -Category Validation `
                        -Stage $Name `
                        -Message 'The selected image repository could not be cataloged.' `
                        -TechnicalDetails $_.Exception.Message `
                        -SuggestedAction 'Enter the path to one repository containing a valid EvacImages/repository.json marker.'))
        }
    }
    if ($Name -eq 'images.layout') {
        try {
            $layout = Get-PrimeImageSetLayout `
                -RepositoryPath ([string]$Parameters.RepositoryPath) `
                -ImageSetId ([Guid]$Parameters.ImageSetId)
            return New-PrimeOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Succeeded `
                -Data (Copy-PrimeCommandData $layout)
        }
        catch {
            return New-PrimeOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Failed `
                -Errors @((New-PrimeOperationError `
                        -Code 'Images.LayoutRejected' `
                        -Category Validation `
                        -Stage $Name `
                        -Message 'The selected Image Set layout could not be read.' `
                        -TechnicalDetails $_.Exception.Message `
                        -SuggestedAction 'Select one available Image Set from a fresh catalog.'))
        }
    }
    if ($Name -eq 'drivers.offline.discover') {
        try {
            $installations = if ($Parameters.ContainsKey('WindowsInstallation')) {
                @($Parameters.WindowsInstallation)
            }
            else {
                $storage = Get-PrimeFreshStorageInventory `
                    -IncludeProtectionAssessment
                @(Prime.Storage\Get-PrimeWindowsInstallation `
                    -Inventory $storage)
            }
            $result = Prime.DriverLoading\Find-PrimeOfflineNetworkDriver `
                -WindowsInstallation $installations `
                -HardwareCandidate @($Parameters.HardwareCandidate)
            return New-PrimeOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Succeeded `
                -Data (Copy-PrimeCommandData $result)
        }
        catch {
            return New-PrimeOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Failed `
                -Errors @((New-PrimeOperationError `
                        -Code 'Drivers.OfflineDiscoveryFailed' `
                        -Category Provider `
                        -Stage $Name `
                        -Message 'Offline NIC driver discovery did not complete.' `
                        -TechnicalDetails $_.Exception.Message `
                        -SuggestedAction 'Review offline Windows accessibility or use explicit external media fallback.'))
        }
    }
    if ($Name -eq 'drivers.external.sources') {
        try {
            $sources = @(Get-PrimeCommandExternalDriverSource)
            return New-PrimeOperationResult -OperationId $operationId -OperationType $Name -Status Succeeded `
                -Data (Copy-PrimeCommandData ([pscustomobject]@{ Sources = $sources }))
        }
        catch {
            return New-PrimeOperationResult -OperationId $operationId -OperationType $Name -Status Failed `
                -Errors @((New-PrimeOperationError -Code 'Drivers.ExternalSourcesFailed' -Category Configuration -Stage $Name `
                        -Message 'Driver source drives could not be listed.' -TechnicalDetails $_.Exception.Message))
        }
    }
    if ($Name -eq 'drivers.external.search') {
        try {
            $searchRoots = @(Resolve-PrimeCommandExternalDriverRoot -Parameters $Parameters)
            if ($searchRoots.Count -eq 0) { throw 'Specify SearchRoot or SearchAllDrives.' }
            $includeOther = $Parameters.ContainsKey('IncludeOther') -and [bool]$Parameters.IncludeOther
            $targets = @(Prime.DriverLoading\Get-PrimeDriverRecoveryTarget -IncludeOther:$includeOther)
            if ($targets.Count -eq 0) {
                $data = [pscustomobject][ordered]@{ Status = 'NothingToDo'; DeviceTargets = @(); Matches = @(); MatchCount = 0; SearchRoots = @(); InfFilesScanned = 0; Truncated = $false; Warnings = @() }
            }
            else {
                $data = Prime.DriverLoading\Find-PrimeExternalDriver -SearchRoot $searchRoots -DeviceTarget $targets
                $data | Add-Member -NotePropertyName Status -NotePropertyValue 'Searched' -Force
            }
            return New-PrimeOperationResult -OperationId $operationId -OperationType $Name -Status Succeeded `
                -Data (Copy-PrimeCommandData $data)
        }
        catch {
            return New-PrimeOperationResult -OperationId $operationId -OperationType $Name -Status Failed `
                -Errors @((New-PrimeOperationError -Code 'Drivers.ExternalSearchFailed' -Category Configuration -Stage $Name `
                        -Message 'The connected drives could not be searched for drivers.' -TechnicalDetails $_.Exception.Message))
        }
    }
    if ($Name -eq 'drivers.auto.recover') {
        try {
            $moduleState = Get-PrimeCommandModuleState `
                -Context $Context -Name 'DriverLoading'
            if ([string]$moduleState.State -ne 'Available') {
                throw "Driver loading is not available: $($moduleState.State) / $($moduleState.Reason)."
            }
            $externalRoot = @(Resolve-PrimeCommandExternalDriverRoot -Parameters $Parameters)
            $includeDrives = $Parameters.ContainsKey('IncludeConnectedDrives') -and
                [bool]$Parameters.IncludeConnectedDrives -and $externalRoot.Count -eq 0
            $installations = @(if ($externalRoot.Count -gt 0) { @() }
            elseif ($Parameters.ContainsKey('WindowsInstallation')) {
                @($Parameters.WindowsInstallation)
            }
            elseif ($includeDrives) {
                # Computer first; an unreadable or missing Windows install (for
                # example no storage driver yet) simply moves on to the drives.
                try {
                    $storage = Get-PrimeFreshStorageInventory `
                        -IncludeProtectionAssessment
                    @(Prime.Storage\Get-PrimeWindowsInstallation `
                        -Inventory $storage)
                }
                catch { @() }
            }
            else {
                $storage = Get-PrimeFreshStorageInventory `
                    -IncludeProtectionAssessment
                @(Prime.Storage\Get-PrimeWindowsInstallation `
                    -Inventory $storage)
            })
            $runtimeIdentity = Get-PrimeCommandContextProperty $Context 'RuntimeIdentity'
            $architecture = if ($null -eq $runtimeIdentity) { $null } else {
                [string](Get-PrimeCommandContextProperty `
                    $runtimeIdentity 'ProcessArchitecture')
            }
            if ([string]::IsNullOrWhiteSpace($architecture)) { $architecture='amd64' }
            if ($architecture -eq 'x64') { $architecture='amd64' }
            $recoveryParameters = @{
                Architecture=$architecture
                IncludeOther=$Parameters.ContainsKey('IncludeOther') -and
                    [bool]$Parameters.IncludeOther
            }
            if ($externalRoot.Count -gt 0) { $recoveryParameters.SearchRoot=$externalRoot }
            else { $recoveryParameters.WindowsInstallation=$installations }
            if ($Parameters.ContainsKey('DeviceTarget')) {
                $recoveryParameters.DeviceTarget=@($Parameters.DeviceTarget)
            }
            else {
                $targets = @(Prime.DriverLoading\Get-PrimeDriverRecoveryTarget `
                    -IncludeOther:($Parameters.ContainsKey('IncludeOther') -and
                        [bool]$Parameters.IncludeOther))
                $network = Get-PrimeCommandContextProperty $Context 'Networking'
                $adapters = @(if ($null -ne $network -and
                        $null -ne $network.PSObject.Properties['Adapters']) {
                        @($network.Adapters)
                    })
                $ipConfigurations = @(if ($null -ne $network -and
                        $null -ne $network.PSObject.Properties['IPConfigurations']) {
                        @($network.IPConfigurations)
                    })
                $excluded = New-Object System.Collections.Generic.List[object]
                $selected = New-Object System.Collections.Generic.List[object]
                foreach ($target in $targets) {
                    $adapter = @($adapters | Where-Object {
                            [string]::Equals([string]$_.PnPDeviceId,
                                [string]$target.InstanceId,
                                [StringComparison]::OrdinalIgnoreCase) -and
                            [bool]$_.DriverPresent
                        } | Select-Object -First 1)
                    if ($adapter.Count -eq 0) { $selected.Add($target); continue }
                    $ip = @($ipConfigurations | Where-Object {
                            $_.InterfaceIndex -eq $adapter[0].InterfaceIndex
                        } | Select-Object -First 1)
                    $hasIp = $ip.Count -gt 0 -and
                        @($ip[0].IPv4Addresses | Where-Object {
                            -not [string]::IsNullOrWhiteSpace([string]$_)
                        }).Count -gt 0
                    $adapterUp = [string]$adapter[0].Status -in @('Up','2')
                    $excluded.Add([pscustomobject][ordered]@{
                            Target=$target; Adapter=$adapter[0]
                            Reason=$(if ($hasIp) {'InterfaceHasIpConfiguration'}
                                elseif ($adapterUp) {'DriverLoadedActiveWithoutIp'}
                                else {'DriverLoadedInterfaceInactive'})
                        })
                }
                $recoveryParameters.DeviceTarget=$selected.ToArray()
            }
            if ($Parameters.ContainsKey('MaximumCandidatesPerDevice')) {
                $recoveryParameters.MaximumCandidatesPerDevice=
                    [int]$Parameters.MaximumCandidatesPerDevice
            }
            # Wireless adapter drivers (WifiCx/WDI) fail DriverEntry unless the
            # supporting services are registered first, so prepare the optional
            # Wi-Fi stack before any network driver is loaded.
            if (@($recoveryParameters.DeviceTarget | Where-Object {
                        [string]$_.Category -eq 'Network' }).Count -gt 0) {
                try { [void](Install-PrimeWlanStack -PlatformContext $Context) }
                catch { Write-Verbose "Wi-Fi support was not prepared: $($_.Exception.Message)" }
            }
            if ($includeDrives) {
                $result = Invoke-PrimeCommandComputerThenDrivers `
                    -PrimeParameters $recoveryParameters -Installation $installations
            }
            else {
                $result = Prime.DriverLoading\Invoke-PrimeAutomaticDriverRecovery `
                    @recoveryParameters
            }
            if ($null -ne (Get-Variable excluded -ErrorAction SilentlyContinue)) {
                $result | Add-Member -NotePropertyName ExcludedTargets `
                    -NotePropertyValue $excluded.ToArray()
            }
            return New-PrimeOperationResult `
                -OperationId $operationId -OperationType $Name `
                -Status $(if ($result.Status -eq 'Failed') {'Failed'}
                    elseif ($result.Status -eq 'SucceededWithWarnings') {'SucceededWithWarnings'}
                    else {'Succeeded'}) `
                -Data (Copy-PrimeCommandData $result)
        }
        catch {
            return New-PrimeOperationResult `
                -OperationId $operationId -OperationType $Name -Status Failed `
                -Errors @((New-PrimeOperationError `
                    -Code 'Drivers.AutomaticRecoveryFailed' -Category Provider `
                    -Stage $Name -Message 'Automatic driver recovery did not complete.' `
                    -TechnicalDetails $_.Exception.Message `
                    -SuggestedAction 'Review detailed analytics or use one explicit external INF.'))
        }
    }
    if ($Name -eq 'network.recover') {
        try {
            $recoveryParameters = @{
                DriverLoadResult = $Parameters.DriverLoadResult
                ConnectivityTarget = $Parameters.ConnectivityTarget
                DnsName = $Parameters.DnsName
            }
            if ($Parameters.ContainsKey('WifiSsid')) {
                [void](Install-PrimeWlanStack -PlatformContext $Context)
                $recoveryParameters.WifiSsid = $Parameters.WifiSsid
                $recoveryParameters.WifiPassphrase = $Parameters.WifiPassphrase
            }
            $result = Invoke-PrimeCommandNicRecovery @recoveryParameters
            $deviceFunctionalProperty = $result.PSObject.Properties['DeviceFunctional']
            if ($null -ne $deviceFunctionalProperty -and
                    -not [bool]$deviceFunctionalProperty.Value) {
                return New-PrimeOperationResult `
                    -OperationId $operationId `
                    -OperationType $Name `
                    -Status Failed `
                    -Data (Copy-PrimeCommandData $result) `
                    -Errors @((New-PrimeOperationError `
                            -Code 'DRIVER_LOADED_DEVICE_FAILED' `
                            -Category Provider `
                            -Stage 'DeviceVerification' `
                            -Message 'The driver package loaded, but the network device is not functional.' `
                            -TechnicalDetails ("Device={0}; PnPCode={1}" -f
                                $result.Device, $result.PnPCode) `
                            -SuggestedAction 'Try the next compatible driver candidate.'))
            }
            return New-PrimeOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Succeeded `
                -Data (Copy-PrimeCommandData $result)
        }
        catch {
            return New-PrimeOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Failed `
                -Errors @((New-PrimeOperationError `
                        -Code 'Network.PrimeFailed' `
                        -Category Provider `
                        -Stage $Name `
                        -Message 'NIC recovery did not complete.' `
                        -TechnicalDetails $_.Exception.Message `
                        -SuggestedAction 'Review the exact driver result and retry with explicit DNS and connectivity targets.'))
        }
    }
    if ($Name -eq 'network.wifi.discover') {
        try {
            $wlan = Install-PrimeWlanStack -PlatformContext $Context
            $result = Prime.Networking\Invoke-PrimeWifiDiscovery
            Add-Member -InputObject $result -NotePropertyName WlanSupport -NotePropertyValue $wlan -Force
            return New-PrimeOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Succeeded `
                -Data (Copy-PrimeCommandData $result)
        }
        catch {
            return New-PrimeOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Failed `
                -Errors @((New-PrimeOperationError `
                        -Code 'Network.WifiDiscoveryFailed' `
                        -Category Provider `
                        -Stage $Name `
                        -Message 'Wi-Fi discovery did not complete.' `
                        -TechnicalDetails $_.Exception.Message))
        }
    }
    if ($Name -eq 'analytics.dump') {
        try {
            $platformRoot = [string](Get-PrimeCommandContextProperty `
                    $Context 'PlatformRoot')
            if ([string]::IsNullOrWhiteSpace($platformRoot)) {
                throw 'Analytics collection requires PlatformContext.PlatformRoot.'
            }
            $scriptPath = Join-Path $platformRoot `
                'src/Qualification/Invoke-PrimeAnalyticsDump.ps1'
            $analyticsParameters = @{
                PlatformContext = $Context
                PlatformRoot = $platformRoot
                EvidenceDirectory = [string]$Parameters.EvidenceDirectory
            }
            if ($Parameters.ContainsKey('CommandName')) {
                $analyticsParameters.CommandName = @($Parameters.CommandName)
            }
            $analytics = & $scriptPath @analyticsParameters
            $failed = @($analytics.CommandOutputs | Where-Object {
                    $_.Status -notin @('Succeeded', 'SucceededWithWarnings')
                })
            return New-PrimeOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status $(if ($failed.Count) { 'SucceededWithWarnings' } else { 'Succeeded' }) `
                -Data (Copy-PrimeCommandData $analytics)
        }
        catch {
            return New-PrimeOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Failed `
                -Errors @((New-PrimeOperationError `
                        -Code 'Analytics.DumpFailed' `
                        -Category Configuration `
                        -Stage $Name `
                        -Message 'The analytics dump could not be written.' `
                        -TechnicalDetails $_.Exception.Message `
                        -SuggestedAction 'Select a discovered external path or enter a valid external or UNC directory.'))
        }
    }
    if ($Name -in @(
            'capture.verify',
            'deployment.verify',
            'restore.verify',
            'boot-repair.verify',
            'layout.verify'
        )) {
        try {
            if ($Name -eq 'layout.verify') {
                return Test-PrimeGptDiskLayout `
                    -Plan $Parameters.VerificationPlan
            }
            if ($Name -eq 'boot-repair.verify') {
                return Test-PrimeUefiBootRepair `
                    -Plan $Parameters.VerificationPlan
            }
            if ($Name -eq 'restore.verify') { return Test-PrimeOfflineVolumeRestore -Plan $Parameters.VerificationPlan }
            if ($Name -eq 'deployment.verify') {
                return Test-PrimeOfflineDeployment `
                    -Plan $Parameters.VerificationPlan
            }
            $providers = @(Get-PrimeCommandContextProperty $Context 'Providers')
            return Test-PrimeCapturedImageSet `
                -Plan $Parameters.VerificationPlan `
                -Providers $providers
        }
        catch {
            $verificationKind = if ($Name -eq 'deployment.verify') {
                'deployment'
            }
            elseif ($Name -eq 'boot-repair.verify') { 'boot-repair' }
            elseif ($Name -eq 'layout.verify') { 'layout' }
            else { 'capture' }
            $errorRecord = New-PrimeOperationError `
                -Code 'Verification.RequestRejected' `
                -Category Validation `
                -Stage $Name `
                -Message "The $verificationKind verification request was rejected." `
                -TechnicalDetails $_.Exception.Message `
                -SuggestedAction "Use the exact verification plan returned by $verificationKind execution."
            return New-PrimeOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Failed `
                -Errors @($errorRecord)
        }
    }
    if ($Name -eq 'machine.capture.prepare') {
        try {
            $preparation = Get-PrimeMachineCapturePreparation `
                -SourceDiskStableId ([string]$Parameters.SourceDiskStableId) `
                -WindowsPartitionStableId ([string]$Parameters.WindowsPartitionStableId) `
                -RepositoryId ([Guid]$Parameters.RepositoryId) -RepositoryPath ([string]$Parameters.RepositoryPath) `
                -RepositoryDiskStableId ([string]$Parameters.RepositoryDiskStableId) `
                -RepositoryPartitionStableId ([string]$Parameters.RepositoryPartitionStableId)
            return New-PrimeOperationResult -OperationId $operationId -OperationType $Name `
                -Status Succeeded -Data (Copy-PrimeCommandData $preparation)
        }
        catch {
            return New-PrimeOperationResult -OperationId $operationId -OperationType $Name -Status Failed `
                -Errors @((New-PrimeOperationError -Code 'MachineRecovery.PreparationRejected' `
                        -Category Validation -Stage $Name -Message 'Machine capture preparation failed; nothing was changed.' `
                        -TechnicalDetails $_.Exception.Message))
        }
    }
    if ($Name -eq 'storage.gpt-layout') {
        try {
            $layout = Get-PrimeGptDiskLayout -DiskStableId ([string]$Parameters.DiskStableId)
            return New-PrimeOperationResult -OperationId $operationId `
                -OperationType $Name -Status Succeeded -Data (Copy-PrimeCommandData $layout)
        }
        catch {
            return New-PrimeOperationResult -OperationId $operationId -OperationType $Name -Status Failed `
                -Errors @((New-PrimeOperationError -Code 'Storage.GptLayoutRejected' `
                        -Category Storage -Stage $Name `
                        -Message 'The selected disk GPT metadata could not be read and bound; nothing was changed.' `
                        -TechnicalDetails $_.Exception.Message))
        }
    }
    if ($Name -eq 'machine.capture.assess') {
        try {
            $inventory = Get-PrimeFreshStorageInventory -IncludeProtectionAssessment
            $installations = @(Prime.Storage\Get-PrimeWindowsInstallation -Inventory $inventory)
            $assessment = Get-PrimeMachineCaptureAssessment -Inventory $inventory `
                -WindowsInstallations $installations `
                -SourceDiskStableId ([string]$Parameters.SourceDiskStableId) `
                -WindowsPartitionStableId ([string]$Parameters.WindowsPartitionStableId)
            return New-PrimeOperationResult -OperationId $operationId `
                -OperationType $Name -Status Succeeded -Data (Copy-PrimeCommandData $assessment)
        }
        catch {
            return New-PrimeOperationResult -OperationId $operationId `
                -OperationType $Name -Status Failed `
                -Errors @((New-PrimeOperationError -Code 'MachineRecovery.AssessmentRejected' `
                        -Category Validation -Stage $Name `
                        -Message 'The machine backup source could not be assessed; nothing was changed.' `
                        -TechnicalDetails $_.Exception.Message))
        }
    }
    if ($Name -eq 'restore.inspect') {
        try {
            $source = Get-PrimeWindowsVolumeRestoreSource `
                -RepositoryId ([Guid]$Parameters.RepositoryId) `
                -RepositoryPath ([string]$Parameters.RepositoryPath) `
                -ImageSetId ([Guid]$Parameters.ImageSetId) `
                -VerificationAttemptId $(if ($Parameters.ContainsKey('VerificationAttemptId')) { [Guid]$Parameters.VerificationAttemptId } else { [Guid]::Empty })
            $requirements = Get-PrimeVolumeRestoreRequirements `
                -ImagePath $source.ImagePath -ProviderId ([string]$Parameters.ProviderId) `
                -VerificationAttemptId $(if ($Parameters.ContainsKey('VerificationAttemptId')) { [Guid]$Parameters.VerificationAttemptId } else { [Guid]::Empty })
            return New-PrimeOperationResult `
                -OperationId $operationId -OperationType $Name -Status Succeeded `
                -Data (Copy-PrimeCommandData ([pscustomobject][ordered]@{
                            Source = $source; Requirements = $requirements }))
        }
        catch {
            return New-PrimeOperationResult `
                -OperationId $operationId -OperationType $Name -Status Failed `
                -Errors @((New-PrimeOperationError `
                        -Code 'Restore.InspectionFailed' -Category Validation -Stage $Name `
                        -Message 'The image could not be verified for restore; nothing was changed.' `
                        -TechnicalDetails $_.Exception.Message `
                        -SuggestedAction 'Check the repository and image, or choose another image.'))
        }
    }
    if ($Name -eq 'restore.targets') {
        try {
            $inventory = Get-PrimeFreshStorageInventory
            $candidates = Get-PrimeRestoreTargetCandidates -Inventory $inventory `
                -RepositoryDiskStableId ([string]$Parameters.RepositoryDiskStableId) `
                -RepositoryPartitionStableId ([string]$Parameters.RepositoryPartitionStableId) `
                -RequiredWindowsBytes ([UInt64]$Parameters.RequiredWindowsBytes) `
                -ImageSetId ([Guid]$Parameters.ImageSetId)
            return New-PrimeOperationResult `
                -OperationId $operationId -OperationType $Name -Status Succeeded `
                -Data (Copy-PrimeCommandData $candidates)
        }
        catch {
            return New-PrimeOperationResult `
                -OperationId $operationId -OperationType $Name -Status Failed `
                -Errors @((New-PrimeOperationError `
                        -Code 'Restore.TargetDiscoveryFailed' -Category Storage -Stage $Name `
                        -Message 'Restore targets could not be listed; nothing was changed.' `
                        -TechnicalDetails $_.Exception.Message))
        }
    }
    if ($Name -eq 'restore.target.access-paths') {
        try {
            $paths = Set-PrimeRestoreTargetAccessPaths `
                -DiskStableId ([string]$Parameters.DiskStableId) `
                -WindowsPartitionStableId ([string]$Parameters.WindowsPartitionStableId) `
                -SystemPartitionStableId ([string]$Parameters.SystemPartitionStableId) `
                -Confirm:$false
            return New-PrimeOperationResult `
                -OperationId $operationId -OperationType $Name -Status Succeeded `
                -Data (Copy-PrimeCommandData $paths)
        }
        catch {
            return New-PrimeOperationResult `
                -OperationId $operationId -OperationType $Name -Status Failed `
                -Errors @((New-PrimeOperationError `
                        -Code 'Restore.AccessPathsFailed' -Category Storage -Stage $Name `
                        -Message 'The target partitions could not be given drive letters.' `
                        -TechnicalDetails $_.Exception.Message))
        }
    }    if ($Name -in @(
            'capture.execute',
            'capture.evidence.execute',
            'capture.publish.execute',
            'deployment.execute',
            'restore.execute',
            'boot-repair.execute',
            'layout.execute',
            'restore.reformat.execute',
            'restore.efi.execute',
            'drivers.load.execute'
        )) {
        try {
            if ($Name -eq 'drivers.load.execute') {
                $moduleState = Get-PrimeCommandModuleState `
                    -Context $Context -Name 'DriverLoading'
                if ([string]$moduleState.State -ne 'Available') {
                    throw "Driver loading is not available: $($moduleState.State) / $($moduleState.Reason)."
                }
                $driverParameters = @{ Plan = $Parameters.Plan }
                foreach ($optionalName in @(
                        'Challenge', 'ConfirmedPlanId', 'ConfirmationText')) {
                    if ($Parameters.ContainsKey($optionalName)) {
                        $driverParameters[$optionalName] = $Parameters[$optionalName]
                    }
                }
                $driverResult = Prime.DriverLoading\Invoke-PrimeDriverLoad `
                    @driverParameters
                $driverErrors = @($driverResult.Results | Where-Object {
                        -not $_.Succeeded
                    } | ForEach-Object {
                        New-PrimeOperationError `
                            -Code 'Drivers.NativeLoadFailed' `
                            -Category Provider `
                            -Severity $(if ($driverResult.Status -eq 'Failed') {
                                    'Error'
                                } else { 'Warning' }) `
                            -Stage $Name `
                            -Message "Driver load failed: $($_.Path)" `
                            -TechnicalDetails $(if ($null -ne $_.Error) {
                                    $_.Error
                                } else { @($_.Output) -join ' ' }) `
                            -ProviderId 'microsoft.drvload' `
                            -ProviderErrorCode ([string]$_.ExitCode)
                    })
                return New-PrimeOperationResult `
                    -OperationId $Parameters.Plan.OperationId `
                    -OperationType $Name `
                    -Status $driverResult.Status `
                    -Data (Copy-PrimeCommandData $driverResult) `
                    -Errors $driverErrors
            }
            $providers = @(Get-PrimeCommandContextProperty $Context 'Providers')
            if ($Name -eq 'capture.execute') {
                $runtimeIdentity = Get-PrimeCommandContextProperty `
                    $Context 'RuntimeIdentity'
                if ($null -eq $runtimeIdentity) {
                    throw 'Capture execution requires bootstrap-owned embedded runtime identity.'
                }
                $captureParameters = @{
                    Plan = $Parameters.Plan
                    Challenge = $Parameters.Challenge
                    ConfirmedPlanId = $Parameters.ConfirmedPlanId
                    ConfirmationText = $Parameters.ConfirmationText
                    RuntimeIdentity = $runtimeIdentity
                    Providers = $providers
                    Confirm = $false
                }
                if ($Parameters.ContainsKey('CancellationToken')) {
                    $captureParameters.CancellationToken =
                        $Parameters.CancellationToken
                }
                return Invoke-PrimeOfflineCapture @captureParameters
            }
            if ($Name -in @('deployment.execute','restore.execute')) {
                $deploymentParameters = @{
                    Plan = $Parameters.Plan
                    Challenge = $Parameters.Challenge
                    ConfirmedPlanId = $Parameters.ConfirmedPlanId
                    ConfirmationText = $Parameters.ConfirmationText
                    Providers = $providers
                    Confirm = $false
                }
                if ($Parameters.ContainsKey('CancellationToken')) {
                    $deploymentParameters.CancellationToken =
                        $Parameters.CancellationToken
                }
                if ($Name -eq 'restore.execute') { return Invoke-PrimeOfflineVolumeRestore @deploymentParameters }
                return Invoke-PrimeOfflineDeployment @deploymentParameters
            }
            if ($Name -eq 'boot-repair.execute') {
                $repairParameters = @{
                    Plan = $Parameters.Plan
                    Challenge = $Parameters.Challenge
                    ConfirmedPlanId = $Parameters.ConfirmedPlanId
                    ConfirmationText = $Parameters.ConfirmationText
                    Confirm = $false
                }
                if ($Parameters.ContainsKey('CancellationToken')) {
                    $repairParameters.CancellationToken =
                        $Parameters.CancellationToken
                }
                return Invoke-PrimeUefiBootRepair @repairParameters
            }
            if ($Name -eq 'restore.reformat.execute') {
                return Invoke-PrimeWindowsPartitionReformat `
                    -Plan $Parameters.Plan `
                    -Challenge $Parameters.Challenge `
                    -ConfirmedPlanId $Parameters.ConfirmedPlanId `
                    -ConfirmationText $Parameters.ConfirmationText `
                    -Confirm:$false
            }
            if ($Name -eq 'restore.efi.execute') {
                return Invoke-PrimeRestoreEfiPreparation -Plan $Parameters.Plan -Challenge $Parameters.Challenge `
                    -ConfirmedPlanId $Parameters.ConfirmedPlanId -ConfirmationText $Parameters.ConfirmationText -Confirm:$false
            }
            if ($Name -eq 'layout.execute') {
                $layoutParameters = @{
                    Plan = $Parameters.Plan
                    Challenge = $Parameters.Challenge
                    ConfirmedPlanId = $Parameters.ConfirmedPlanId
                    ConfirmationText = $Parameters.ConfirmationText
                    Confirm = $false
                }
                if ($Parameters.ContainsKey('CancellationToken')) {
                    $layoutParameters.CancellationToken =
                        $Parameters.CancellationToken
                }
                return Invoke-PrimeGptLayoutReconstruction @layoutParameters
            }
            if ($Name -eq 'capture.evidence.execute') {
                return Invoke-PrimeCaptureEvidencePersistence `
                    -Plan $Parameters.Plan `
                    -Challenge $Parameters.Challenge `
                    -ConfirmedPlanId $Parameters.ConfirmedPlanId `
                    -ConfirmationText $Parameters.ConfirmationText `
                    -Providers $providers `
                    -Confirm:$false
            }
            [void](Test-PrimeOperationConfirmation `
                -OperationPlan $Parameters.Plan `
                -Challenge $Parameters.Challenge `
                -ConfirmedPlanId $Parameters.ConfirmedPlanId `
                -ConfirmationText $Parameters.ConfirmationText)
            return Invoke-PrimeImageSetPublication `
                -Plan $Parameters.Plan `
                -ConfirmedPlanId $Parameters.ConfirmedPlanId `
                -Confirm:$false
        }
        catch {
            $errorRecord = New-PrimeOperationError `
                -Code 'Execution.RequestRejected' `
                -Category Safety `
                -Stage $Name `
                -Message 'The confirmed execution request was rejected.' `
                -TechnicalDetails $_.Exception.Message `
                -SuggestedAction 'Simulate again, review the exact mutation summary, and create a fresh confirmation challenge.'
            return New-PrimeOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Failed `
                -Errors @($errorRecord)
        }
    }
    if ($Name -eq 'capture.publish.simulate') {
        try {
            $plan = New-PrimeImageSetPublicationPlan `
                -RepositoryPath $Parameters.RepositoryPath `
                -StagingOperationId $Parameters.StagingOperationId
            return New-PrimeOperationResult `
                -OperationId $plan.OperationId `
                -OperationType $Name `
                -Status Succeeded `
                -Data (Copy-PrimeCommandData $plan)
        }
        catch {
            $errorRecord = New-PrimeOperationError `
                -Code 'Simulation.InputRejected' `
                -Category Validation `
                -Stage $Name `
                -Message 'The publication simulation request was rejected.' `
                -TechnicalDetails $_.Exception.Message `
                -SuggestedAction 'Verify the staged Image Set and correct the explicit repository inputs.'
            return New-PrimeOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Failed `
                -Errors @($errorRecord)
        }
    }
    if ($descriptor[0].Phase -eq 'Simulation') {
        try {
            $planningParameters = @{} + $Parameters
            $planningParameters.OperationId = $operationId
            $plan = switch ($Name) {
                'capture.simulate' {
                    New-PrimeOfflineCapturePlan @planningParameters
                }
                'capture.evidence.simulate' {
                    New-PrimeCaptureEvidencePersistencePlan @planningParameters
                }
                'restore.simulate' { New-PrimeOfflineVolumeRestorePlan @planningParameters }
                'deployment.simulate' {
                    New-PrimeOfflineDeploymentPlan @planningParameters
                }
                'boot-repair.simulate' {
                    New-PrimeBootRepairPlan @planningParameters
                }
                'layout.simulate' {
                    New-PrimeBareMetalLayoutPlan @planningParameters
                }
                'restore.reformat.simulate' {
                    New-PrimeWindowsPartitionReformatPlan @planningParameters
                }
                'restore.efi.simulate' { New-PrimeRestoreEfiPlan @planningParameters }
                'drivers.load.simulate' {
                    $moduleState = Get-PrimeCommandModuleState `
                        -Context $Context -Name 'DriverLoading'
                    if ([string]$moduleState.State -ne 'Available') {
                        throw "Driver loading is not available: $($moduleState.State) / $($moduleState.Reason)."
                    }
                    New-PrimeDriverLoadPlan @planningParameters
                }
            }
            return New-PrimeOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Succeeded `
                -Data (Copy-PrimeCommandData $plan)
        }
        catch {
            $errorRecord = New-PrimeOperationError `
                -Code 'Simulation.InputRejected' `
                -Category Validation `
                -Stage $Name `
                -Message 'The simulation request was rejected.' `
                -TechnicalDetails $_.Exception.Message `
                -SuggestedAction 'Correct the explicit inputs and run the simulation again.'
            return New-PrimeOperationResult `
                -OperationId $operationId `
                -OperationType $Name `
                -Status Failed `
                -Errors @($errorRecord)
        }
    }

    $data = switch ($Name) {
        'platform.status' {
            $moduleStates = Get-PrimeCommandContextProperty $Context 'ModuleStates'
            [pscustomobject][ordered]@{
                ContextVersion = $Context.ContextVersion
                SessionId = [string]$Context.SessionId
                Time = Copy-PrimeCommandData `
                    (Get-PrimeCommandContextProperty $Context 'Time')
                Environment = Copy-PrimeCommandData `
                    (Get-PrimeCommandContextProperty $Context 'Environment')
                Modules = Copy-PrimeCommandData $moduleStates
                ModuleStates = Copy-PrimeCommandData $moduleStates
            }
        }
        'images.repositories' {
            $inventory = if ($Parameters.ContainsKey('Inventory')) { $Parameters.Inventory } else { Get-PrimeFreshStorageInventory }
            $repositories = New-Object System.Collections.Generic.List[object]
            $warnings = New-Object System.Collections.Generic.List[string]
            foreach ($partition in @($inventory.Partitions)) {
                $disks = @($inventory.Disks | Where-Object DiskNumber -eq $partition.DiskNumber)
                $paths = @($partition.AccessPaths | Where-Object {
                    -not [string]::IsNullOrWhiteSpace([string]$_)
                } | Select-Object -Unique)
                # Prefer a readable drive path while retaining the partition binding.
                $paths = @($paths | Sort-Object @{Expression={ if ($_ -match '^[A-Za-z]:\\$') { 0 } else { 1 } }})
                foreach ($path in $paths) {
                    try {
                        $found = @(Prime.Repositories\Find-PrimeImageRepository -SearchRoot @([string]$path))
                    }
                    catch {
                        $warnings.Add(('Could not inspect repository marker at {0}.' -f $path))
                        continue
                    }
                    if ($found.Count -eq 0) { continue }
                    foreach ($repository in $found) {
                        $bound = $disks.Count -eq 1 -and
                            -not [string]::IsNullOrWhiteSpace([string]$disks[0].StableId) -and
                            -not [string]::IsNullOrWhiteSpace([string]$partition.StableId)
                        $repositories.Add([pscustomobject][ordered]@{
                            RepositoryPath=$repository.RepositoryPath
                            RepositoryId=$repository.RepositoryId
                            FriendlyName=$repository.FriendlyName
                            State=$repository.State
                            Reason=if (-not $bound) { 'Stable storage identity unavailable.' } else { $repository.Reason }
                            PublicationMode=$repository.PublicationMode
                            DiskStableId=if ($disks.Count -eq 1) { $disks[0].StableId } else { $null }
                            PartitionStableId=$partition.StableId
                            DiskNumber=$partition.DiskNumber
                            PartitionNumber=$partition.PartitionNumber
                            CanSelect=$bound -and $repository.State -eq 'Available'
                        })
                    }
                    break
                }
            }
            [pscustomobject]@{ Repositories=$repositories.ToArray(); SearchWarnings=$warnings.ToArray() }
        }
        'windows.installations' {
            $inventory = Get-PrimeFreshStorageInventory -IncludeProtectionAssessment
            $runtimeWindows = [string]$env:SystemRoot
            $runtimeRoot = if ([string]::IsNullOrWhiteSpace($runtimeWindows)) { $null }
                else { Get-PrimeCommandAccessRoot -Path $runtimeWindows }
            $runtimePartitions = @($inventory.Partitions | Where-Object {
                    $runtimeRoot -and @($_.AccessPaths | Where-Object {
                        ([string]$_).TrimEnd('\') -ieq $runtimeRoot.TrimEnd('\')
                    }).Count -gt 0
                })
            $installations = @(Prime.Storage\Get-PrimeWindowsInstallation -Inventory $inventory)
            $rows = @(foreach ($installation in $installations) {
                $partitions = @($inventory.Partitions | Where-Object {
                    [string]$_.StableId -eq [string]$installation.PartitionStableId -and
                    $_.DiskNumber -eq $installation.DiskNumber
                })
                $disks = @($inventory.Disks | Where-Object {
                    [string]$_.StableId -eq [string]$installation.DiskStableId -and
                    $_.DiskNumber -eq $installation.DiskNumber
                })
                $isRunning = ($runtimeRoot -and
                    ([string]$installation.RootPath).TrimEnd('\') -ieq $runtimeRoot.TrimEnd('\')) -or
                    @($runtimePartitions | Where-Object {
                        $_.DiskNumber -eq $installation.DiskNumber -and
                        $_.PartitionNumber -eq $installation.PartitionNumber
                    }).Count -gt 0
                $displayRoot = [string]$installation.RootPath
                if ($partitions.Count -eq 1) {
                    $driveRoots = @($partitions[0].AccessPaths | Where-Object {
                        [string]$_ -match '^[A-Za-z]:\\$'
                    })
                    if ($driveRoots.Count -gt 0) { $displayRoot = [string]$driveRoots[0] }
                }
                [pscustomobject][ordered]@{
                    RootPath = $displayRoot
                    DiskStableId = $installation.DiskStableId
                    PartitionStableId = $installation.PartitionStableId
                    DiskNumber = $installation.DiskNumber
                    PartitionNumber = $installation.PartitionNumber
                    SizeBytes = if ($partitions.Count -eq 1) { $partitions[0].SizeBytes } else { 0 }
                    IsRunningEnvironment = [bool]$isRunning
                    WindowsPresence = $installation.WindowsPresence
                    IsAccessible = $installation.IsAccessible
                    CanSelect = -not $isRunning -and $installation.IsAccessible -eq $true -and
                        $installation.WindowsPresence -eq 'Confirmed' -and
                        $partitions.Count -eq 1 -and $disks.Count -eq 1 -and
                        -not [string]::IsNullOrWhiteSpace([string]$installation.DiskStableId) -and
                        -not [string]::IsNullOrWhiteSpace([string]$installation.PartitionStableId) -and
                        $partitions[0].SizeBytes -gt 0
                }
            })
            [pscustomobject][ordered]@{
                RunningRoot = $runtimeRoot
                IsWinPE = [bool](Get-PrimeCommandContextProperty $Context 'Environment').IsWinPE
                Installations = $rows
                Inventory = Copy-PrimeCommandData $inventory
            }
        }
        'storage.inventory' {
            $includeProtectionAssessment = $Parameters.ContainsKey(
                'IncludeProtectionAssessment') -and
                [bool]$Parameters.IncludeProtectionAssessment
            Copy-PrimeCommandData `
                (Get-PrimeFreshStorageInventory `
                    -IncludeProtectionAssessment:$includeProtectionAssessment)
        }
        'analytics.destinations' {
            $inventory = Get-PrimeFreshStorageInventory
            $candidates = New-Object System.Collections.Generic.List[object]
            foreach ($partition in @($inventory.Partitions)) {
                $disks = @($inventory.Disks | Where-Object {
                        $_.DiskNumber -eq $partition.DiskNumber -and
                        [string]$_.BusType -in @('USB', 'SD', 'MMC', 'SCSI', 'SAS') -and
                        $_.IsBoot -ne $true -and
                        $_.IsSystem -ne $true -and
                        -not [string]::IsNullOrWhiteSpace([string]$_.StableId)
                    })
                if ($disks.Count -ne 1) { continue }
                if ($partition.IsBoot -eq $true -or $partition.IsSystem -eq $true) {
                    continue
                }
                $roots = @(@($partition.AccessPaths) | ForEach-Object {
                        Get-PrimeCommandAccessRoot -Path ([string]$_)
                    } | Where-Object {
                        -not [string]::IsNullOrWhiteSpace([string]$_)
                    } | Select-Object -Unique)
                $driveRoot = @($roots | Where-Object { $_ -match '^[A-Za-z]:\\$' } |
                    Select-Object -First 1)
                $rootPath = if ($driveRoot.Count -gt 0) { $driveRoot[0] }
                    elseif ($roots.Count -gt 0) { $roots[0] }
                    else { $null }
                if (-not [string]::IsNullOrWhiteSpace($rootPath)) {
                    $candidates.Add([pscustomobject][ordered]@{
                            RootPath = $rootPath
                            SuggestedDirectory = Join-PrimeCommandAccessRoot `
                                -RootPath $rootPath `
                                -ChildPath 'EvacEvidence\PrimeAnalytics'
                            DiskStableId = [string]$disks[0].StableId
                            PartitionStableId = [string]$partition.StableId
                            BusType = [string]$disks[0].BusType
                            FileSystem = [string]$partition.FileSystem
                            SizeRemainingBytes = $partition.SizeRemainingBytes
                        })
                }
            }
            [pscustomobject][ordered]@{
                DetectedAtUtc = $inventory.DetectedAtUtc
                Candidates = $candidates.ToArray()
            }
        }
        'network.inventory' {
            [pscustomobject][ordered]@{
                CommandStatus = 'Succeeded'
                ModuleState = Copy-PrimeCommandData `
                    (Get-PrimeCommandModuleState $Context 'Networking')
                Inventory = Copy-PrimeCommandData `
                    (Get-PrimeCommandContextProperty $Context 'Networking')
            }
        }
        'drivers.inventory' {
            [pscustomobject][ordered]@{
                CommandStatus = 'Succeeded'
                ModuleState = Copy-PrimeCommandData `
                    (Get-PrimeCommandModuleState $Context 'DriverLoading')
                Inventory = Copy-PrimeCommandData `
                    (Get-PrimeCommandContextProperty $Context 'DriverLoading')
            }
        }
        'diagnostics.inventory' {
            $inventory = Get-PrimeCommandContextProperty $Context 'Diagnostics'
            [pscustomobject][ordered]@{
                CommandStatus = 'Succeeded'
                ModuleState = Copy-PrimeCommandData `
                    (Get-PrimeCommandModuleState $Context 'Diagnostics')
                Enabled = $null -ne $inventory
                Inventory = Copy-PrimeCommandData $inventory
            }
        }
        'imaging.providers' {
            @((Get-PrimeCommandContextProperty $Context 'Providers') |
                ForEach-Object {
                    [pscustomobject][ordered]@{
                        ProviderId = $_.ProviderId
                        Name = $_.Name
                        Version = $_.Version
                        Capabilities = Copy-PrimeCommandData $_.Capabilities
                        Constraints = Copy-PrimeCommandData $_.Constraints
                    }
                })
        }
    }

    return New-PrimeOperationResult `
        -OperationId $operationId `
        -OperationType $Name `
        -Status Succeeded `
        -Data $data
}

Export-ModuleMember -Function @(
    'Get-PrimeCommandCatalog'
    'Invoke-PrimeCommand'
)
