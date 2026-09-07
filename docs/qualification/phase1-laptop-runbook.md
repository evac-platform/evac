# Disposable laptop: discovery first, capture only after identity review

This is a reviewable procedure, not authorization to capture. Do not use an old
WIM in place of a failed fresh build. The final handoff must identify the exact
WIM hash, source commit and build result. Boot qualification remains pending
until this candidate runs on the laptop.

## Required devices and files

- Disposable AMD64 Windows laptop, AC power, fully shut down (not hibernated),
  with no irreplaceable data. Unlock/hibernation remediation is outside the
  discovery-only phase; report an inaccessible source rather than changing it.
- Existing working Ventoy USB with operator-provided
  `/ventoy/ventoy_wimboot.img` on its large data partition, not VTOYEFI.
  See [Ventoy WIM boot instructions](https://www.ventoy.net/en/plugin_wimboot.html).
  Do not install/repartition Ventoy as part of this test.
- Fresh `WinPE-Recovery.wim`, `.sha256`, `.provenance.json` and this runbook.
  Copy the WIM to the Ventoy data partition under a distinct filename and
  compare its SHA-256 against the final handoff before booting.
- A separately identifiable, already formatted NTFS USB destination with a
  stable disk identity and partition GUID. A separate external SSD is preferred
  to the boot USB. No formatting is authorized. Conservative available space:
  at least the selected Windows partition size plus 1 GiB for evidence/staging.
  MBR media without a partition GUID must not be used as capture destination.
- An existing `RecoveryImages/repository.json` with `PublicationMode` equal to
  `AtomicRename` on that destination. Repository provisioning, if needed, occurs
  only after the discovery review, at the explicitly approved path. The marker
  contract is documented in [image repositories](../image-repositories.md).
  Do not improvise another capture script if repository setup is missing.

## Boot and discovery only

Use the laptop's one-time UEFI boot menu to select the identified Ventoy USB,
then choose the exact newly copied WIM. Keep existing firmware security policy;
report a Secure Boot failure rather than changing firmware or keys during this
test. The generated startup command uses WinPE's absolute Windows PowerShell
path. The menu accepts Up/Down or a complete option number followed by Enter;
its viewport follows the selection on short consoles. **Dump Analytics is
always the final option.** Press **Q** only when ready to shut down WinPE.

The TUI offers **Open Diagnostic PowerShell** and **Open Command Prompt**.
PowerShell starts through the supported `-NoTui` launcher and therefore has a
fresh `$PlatformContext` and `$CommandCatalog`. Command Prompt starts in the
platform root with bounded recovery context environment variables. Type `exit`
to close either child and return to the waiting TUI.

The Storage Inventory page takes a fresh snapshot and displays every disk and
partition with stable identity, capacity, access path, filesystem/volume
health, free space, and safety blockers. It never selects a target.

Before any other qualification, record the Home page Time lines. With the NIC
still unavailable, confirm that runtime UTC advances normally and does not jump
when offline Windows reports a timezone or crosses a DST boundary. The page
must show `FirmwareOrRuntimeClock`, `Unvalidated`, `TimestampsTrusted=False`,
`Clock correction: Attempted=False Applied=False`, and the offline timezone as
independent diagnostic context. A mismatch is expected to warn, not compensate.

If the displayed clock really is wrong and no trusted network source is
available, use Diagnostic PowerShell for an explicit technician correction:

```powershell
$timeModule = Join-Path $PlatformContext.PlatformRoot `
    'src\Core\Time\Recovery.Time.psd1'
Import-Module $timeModule -Force
Get-RecoveryTimeStatus | Format-List *
$correctTime = [DateTimeOffset]::Parse((Read-Host `
    'Correct local time including UTC offset, for example 2026-09-07T13:30:00-04:00'))
$timePlan = New-RecoveryManualTimeCorrectionPlan `
    -CorrectTime $correctTime -Reason (Read-Host 'Reason')
$timePlan | Format-List *
$timeResult = Set-RecoveryManualTime -Plan $timePlan `
    -ConfirmationText (Read-Host 'Type RequiredConfirmation exactly')
$timeResult | Format-List *
```

Do not paste or assign the confirmation from the plan. Review the current local
and UTC values, target UTC, reason, and exact mutation first. A confirmed result
must report `TechnicianSupplied` / `TechnicianConfirmed`, trusted timestamps,
and its pre/post values and delta. Normal discovery never prompts or performs
this workflow. If trusted network synchronization later succeeds, a fresh boot
or initialization reports `NetworkTime` / `Trusted` independently of timezone.

The **Dump Analytics** page provides the supported evidence workflow. Open it
once to refresh and display external USB, SD, and MMC destination candidates.
Press **Enter** again, then enter a displayed number or type an explicit
external/UNC directory. The command layer validates the destination, runs the
existing read-only discovery collector, and adds platform, network,
diagnostics, and imaging-provider command results. It writes timestamped JSON
and text files and displays their exact paths. It does not invoke workflow
simulation, capture, deployment, layout, boot repair, or any native mutation.

Run the repo-owned discovery collector from the initialized process. It calls
only runtime qualification, cached preflight, fresh storage inventory, and the
existing read-only offline-Windows discovery service. It continues across
independent read-only failures and returns them by phase.

```powershell
$discoveryScript = Join-Path $PlatformContext.PlatformRoot `
    'src\Qualification\Invoke-RecoveryDiscoveryQualification.ps1'
$discovery = & $discoveryScript -PlatformContext $PlatformContext
$discovery | ConvertTo-Json -Depth 30
```

To persist the same JSON plus a text copy, pass an explicitly selected directory
on a discovered USB, SD, or MMC disk. The collector maps that path back to the
cached partition and stable disk identity before writing. It refuses local or
unmapped paths and never chooses a destination itself.

```powershell
$discovery = & $discoveryScript `
    -PlatformContext $PlatformContext `
    -EvidenceDirectory 'E:\RecoveryEvidence'
$discovery | ConvertTo-Json -Depth 30
```

If a technician intentionally starts another PowerShell process, rehydrate it
through the supported launcher rather than importing individual modules or
reconstructing context fields:

```powershell
$platformRoot = Join-Path $env:SystemDrive 'RecoveryPlatform'
. (Join-Path $platformRoot 'launcher\Start-Recovery.ps1') -NoTui
```

This repeats only the platform's defined read-only bootstrap inventories. It
does not restore an old process object and does not invoke a planning or
execution command. `$env:SystemDrive` locates the WinPE RAM payload only; it
never selects a Windows source or image destination.

STOP here. No capture, repository creation, evidence writes to physical storage,
drive-letter assignment, unlock, format, clear, apply, boot repair or BCD change.
The self-test checks that commands exist; it does not invoke mutating commands.
Discovery reads storage and filesystem metadata. Bootstrap logging is RAM-only
under the supplied default configuration.

Send back the complete collector JSON or the two explicit evidence files. They
contain the runtime identity, qualification checks, preflight result, inventory,
Windows installations, and phase-specific errors. Also report:

1. Which physical devices you connected (laptop internal drive, Ventoy USB,
   intended destination USB), their model/capacity, and which you propose as
   source/destination.
2. All disk stable IDs/identity kinds, disk numbers (association/display only),
   size, bus, partition style, boot/system/read-only/offline flags.
3. All partition stable IDs, parent disk numbers, GPT types, offsets/sizes,
   access paths, filesystem, available bytes, hidden/system/recovery flags.
4. Windows root plus partition/disk stable IDs and SYSTEM/SOFTWARE presence.
5. Any missing device, blank identity, BitLocker/access error or startup error.
6. The complete `Time` object, including both runtime clock observations,
   runtime/offline timezone and DST context, RTC interpretation, source,
   confidence, timestamp trust, and all correction fields.

EFI type is `c12a7328-f81f-11d2-ba4b-00a0c93ec93b`; MSR is
`e3c9e316-0b5c-4db8-817d-f92df00215ae`; Microsoft recovery is
`de94bba4-06d1-4d40-a16a-bfd50179d6ac`. These explain inventory, never select a
target. Keep disk/partition IDs intact for review; do not send recovery keys,
credentials, personal files or a transcript containing them.

For the menu workflow, send back the displayed `recovery-analytics-*.json`
file. Its `Discovery` property contains the same bounded discovery evidence;
`CommandOutputs` contains the additional read-only command results.

## Capture procedure — only after explicit authorization

This section is deliberately separate. After review, use the exact approved
identities and access path from the returned discovery data. If anything changes
(device reconnect, reboot, missing path), repeat discovery and review first.
The source and destination are explicitly selected independently; no array
position, disk number, label, or drive letter chooses a device.

```powershell
$sourceDiskId = Read-Host 'Approved source DISK stable ID'
$sourcePartitionId = Read-Host 'Approved source PARTITION stable ID'
$sourceRoot = Read-Host 'Approved offline Windows volume root access path'
$destinationDiskId = Read-Host 'Approved destination DISK stable ID'
$destinationPartitionId = Read-Host 'Approved destination PARTITION stable ID'
$repositoryPath = Read-Host 'Approved existing RecoveryImages path'
$sourceSizeText = Read-Host 'Approved source partition size in bytes'
[UInt64]$sourceSizeBytes = $sourceSizeText
$repositoryIdText = Read-Host 'Approved repository UUID from repository discovery'
[Guid]$repositoryId = $repositoryIdText
Import-Module (Join-Path $platformRoot 'src/Repositories/Recovery.Repositories.psd1')
Find-RecoveryImageRepository -SearchRoot $repositoryPath | ConvertTo-Json -Depth 12

$simulation = Invoke-RecoveryCommand -Name capture.simulate -Context $PlatformContext -Parameters @{
    CaptureType = 'WindowsVolumeCapture'
    SourceRoot = $sourceRoot
    SourcePartitionStableId = $sourcePartitionId
    SourceDiskStableId = $sourceDiskId
    SourceSizeBytes = $sourceSizeBytes
    DestinationDiskStableId = $destinationDiskId
    DestinationPartitionStableId = $destinationPartitionId
    RepositoryId = $repositoryId
    RepositoryPath = $repositoryPath
    ProviderId = 'microsoft.dism'
    FriendlyName = 'Disposable laptop phase 1'
}
$simulation | ConvertTo-Json -Depth 30
if ($simulation.Status -ne 'Succeeded') { throw 'Stop: capture planning failed.' }
$capturePlan = $simulation.Data
$challengeResult = Invoke-RecoveryCommand -Name operation.confirmation `
    -Context $PlatformContext -Parameters @{ Plan = $capturePlan }
if ($challengeResult.Status -ne 'Succeeded') { throw 'Stop: confirmation request failed.' }
$captureChallenge = $challengeResult.Data
$captureChallenge | ConvertTo-Json -Depth 30
```

Review the entire actual plan, both physical identities, source path, destination
repository and all three staging mutations. Only then type the exact challenge
phrase immediately before execution. Do not assign the phrase from the object.

```powershell
$capture = Invoke-RecoveryCommand -Name capture.execute -Context $PlatformContext -Parameters @{
    Plan = $capturePlan; Challenge = $captureChallenge
    ConfirmedPlanId = $capturePlan.OperationId
    ConfirmationText = (Read-Host 'Type the displayed capture confirmation phrase')
}
$capture | ConvertTo-Json -Depth 30
if ($capture.Status -notin @('Succeeded', 'SucceededWithWarnings')) { throw 'Stop: inspect retained capture evidence.' }
$verification = Invoke-RecoveryCommand -Name capture.verify -Context $PlatformContext `
    -Parameters @{ VerificationPlan = $capture.Data.VerificationPlan }
$verification | ConvertTo-Json -Depth 30
if ($verification.Status -notin @('Succeeded', 'SucceededWithWarnings') -or -not $verification.Data.Passed) { throw 'Stop: verification failed; do not publish.' }

$evidenceSimulation = Invoke-RecoveryCommand -Name capture.evidence.simulate -Context $PlatformContext `
    -Parameters @{ VerificationPlan = $capture.Data.VerificationPlan; VerificationResult = $verification }
$evidenceSimulation | ConvertTo-Json -Depth 30
if ($evidenceSimulation.Status -ne 'Succeeded') { throw 'Stop: evidence planning failed.' }
$evidencePlan = $evidenceSimulation.Data
$challengeResult = Invoke-RecoveryCommand -Name operation.confirmation `
    -Context $PlatformContext -Parameters @{ Plan = $evidencePlan }
if ($challengeResult.Status -ne 'Succeeded') { throw 'Stop: evidence challenge failed.' }
$evidenceChallenge = $challengeResult.Data
$evidenceChallenge | ConvertTo-Json -Depth 30
```

Review the checksum/manifest mutations before the next confirmation.

```powershell
$evidence = Invoke-RecoveryCommand -Name capture.evidence.execute -Context $PlatformContext -Parameters @{
    Plan = $evidencePlan; Challenge = $evidenceChallenge
    ConfirmedPlanId = $evidencePlan.OperationId
    ConfirmationText = (Read-Host 'Type the displayed evidence confirmation phrase')
}
$evidence | ConvertTo-Json -Depth 30
if ($evidence.Status -notin @('Succeeded', 'SucceededWithWarnings')) { throw 'Stop: evidence failed; do not publish.' }
$publicationSimulation = Invoke-RecoveryCommand -Name capture.publish.simulate -Context $PlatformContext `
    -Parameters @{ RepositoryPath = $repositoryPath; StagingOperationId = $capturePlan.OperationId }
$publicationSimulation | ConvertTo-Json -Depth 30
if ($publicationSimulation.Status -ne 'Succeeded') { throw 'Stop: publication planning failed.' }
$publicationPlan = $publicationSimulation.Data
if ($publicationPlan.Parameters.PublicationMode -ne 'AtomicRename') { throw 'Phase 1 requires AtomicRename.' }
$challengeResult = Invoke-RecoveryCommand -Name operation.confirmation `
    -Context $PlatformContext -Parameters @{ Plan = $publicationPlan }
if ($challengeResult.Status -ne 'Succeeded') { throw 'Stop: publication challenge failed.' }
$publicationChallenge = $challengeResult.Data
$publicationChallenge | ConvertTo-Json -Depth 30
```

Review the exact atomic publication source/destination before confirming.

```powershell
$publication = Invoke-RecoveryCommand -Name capture.publish.execute -Context $PlatformContext -Parameters @{
    Plan = $publicationPlan; Challenge = $publicationChallenge
    ConfirmedPlanId = $publicationPlan.OperationId
    ConfirmationText = (Read-Host 'Type the displayed publication confirmation phrase')
}
$publication | ConvertTo-Json -Depth 30
if ($publication.Status -ne 'Succeeded') { throw 'Stop: publication failed; preserve all evidence.' }
$catalog = Get-RecoveryImageCatalog -RepositoryPath $repositoryPath
$catalog | ConvertTo-Json -Depth 30
$entry = @($catalog.Entries | Where-Object { $_.ImageSetId -eq [string]$capturePlan.Parameters.ImageSetId })
if ($entry.Count -ne 1 -or $entry[0].State -ne 'Available') { throw 'Stop: published Image Set was not rediscovered as Available.' }
```

The published UUID directory contains `images/windows.wim`, `manifest.json`,
`metadata.json`, `layout.json`, `checksums.json`, capture marker and `.journal`.
Capture journal paths in earlier results refer to staging; AtomicRename moves
them into the published directory. Verification/evidence/publication reports
and the evidence journal are also returned in memory. For exact retention,
after separately reviewing the additional output directory
on the approved destination, these commands save the returned objects without
overwriting earlier evidence. This is outside discovery and is an explicit
evidence-export action following capture.

```powershell
$evidenceRoot = Join-Path $repositoryPath ('.qualification-' + $capturePlan.OperationId)
Write-Host "Create evidence directory and results.json: $evidenceRoot"
if ((Read-Host 'Type SAVE EVIDENCE to authorize these additional file writes') -cne 'SAVE EVIDENCE') { throw 'Evidence export not authorized.' }
if (Test-Path -LiteralPath $evidenceRoot) { throw 'Evidence path already exists; stop.' }
[void][IO.Directory]::CreateDirectory($evidenceRoot)
$record = [pscustomobject]@{
    Runtime = $PlatformContext.RuntimeIdentity
    Discovery = $inventory; Windows = $windows
    CapturePlan = $capturePlan; Capture = $capture; Verification = $verification
    Evidence = $evidence; Publication = $publication; Catalog = $catalog
}
$stream = [IO.File]::Open((Join-Path $evidenceRoot 'results.json'), [IO.FileMode]::CreateNew)
try {
    $bytes = [Text.Encoding]::UTF8.GetBytes(($record | ConvertTo-Json -Depth 50))
    $stream.Write($bytes, 0, $bytes.Length)
} finally { $stream.Dispose() }
Get-FileHash -LiteralPath (Join-Path $evidenceRoot 'results.json') -Algorithm SHA256
```

Send the results JSON, its checksum, and the catalog entry back. On failure,
retain the reported staging path; never delete it or retry over it. No
verification result authorizes a wipe or restore.

STOP after successful real capture. WindowsVolumeCapture is a volume backup,
not an independently proven whole-machine recovery image. The later deliberate
wipe/layout/apply/boot milestone requires a new inventory, gap review and
explicit destructive authorization.
