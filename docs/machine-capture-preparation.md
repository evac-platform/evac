# Repository-bound machine capture preparation

## Implemented contract -- 2026-10-28

`Recovery.MachinePreparation` exports `Get-RecoveryMachineCapturePreparation`.
The shared `machine.capture.prepare` command requires six explicit inputs:
source disk stable identity, Windows partition stable identity, repository UUID,
exact absolute repository directory, repository disk stable identity and
repository partition stable identity. It accepts no caller-supplied assessment,
layout, capacity override, operation plan or execution approval.

```powershell
$repositoryId = Read-Host 'Repository UUID from discovery'
$repositoryRoot = Read-Host 'Exact absolute RecoveryImages directory'
$repositoryDiskId = Read-Host 'Stable repository disk identity'
$repositoryPartitionId = Read-Host 'Stable repository partition identity'
$preparation = Invoke-RecoveryCommand -Name machine.capture.prepare `
    -Context $PlatformContext -Parameters @{
        SourceDiskStableId = $sourceDiskId
        WindowsPartitionStableId = $windowsPartitionId
        RepositoryId = $repositoryId
        RepositoryPath = $repositoryRoot
        RepositoryDiskStableId = $repositoryDiskId
        RepositoryPartitionStableId = $repositoryPartitionId
    }
$preparation.Data
```

The source identities above must come from the operator's explicit selection;
see [machine source assessment](machine-recovery.md). No target or repository is
selected automatically, even if discovery finds one candidate. Existing TUI
repository selection still searches automatically and requires numbered choice.
This new command is a CLI/service surface; no new technician TUI action is added.

## Binding sequence

1. Take fresh storage inventory with protection assessment and fresh Windows
   discovery. Recompute the machine source assessment and reject blockers.
2. Resolve the selected repository disk and partition uniquely in that snapshot,
   require a different discovered disk from the source, and bind the exact path
   to its most specific discovered volume access root. Reject a conflicting or
   ambiguous nested mount rather than select a destination from the path.
3. Require a healthy, online, writable local NTFS destination with known capacity
   and unencrypted state. Reject unknown/unsafe flags and technician protection.
   Read the exact repository marker, validate UUID/publication mode through the
   repository service, and require matching hashes around marker inspection.
4. Read Windows-reported GPT metadata through the existing stable-identity-bound
   storage service. Re-read protected storage and Windows discovery afterwards.
   Require unchanged source assessment, disk identity/number, Windows root and
   complete partition coverage. Bind native GUID/type/number/geometry to both
   preparation snapshots and verify the native record's fingerprint.
5. Revalidate repository safety, geometry, path ownership, marker hash and
   capacity. Reject changed bindings. Available space may change if the new
   value still meets the requirement; the returned record uses that fresh value.

The root must be the exact `RecoveryImages` directory, not a parent that would
cause repository discovery to choose a child. Repository ancestry beneath the
discovered volume root and the marker must not traverse reparse redirects. The
marker must be a regular file of at most 64 KiB at inspection. Source paths and
repository ancestry must be independent; placing the destination under a source
mount is rejected. Inspection does not mount, unlock, assign paths or test-write.

## Capacity and returned blueprint

Required repository space is the sum of all source assessment payload estimates
plus **1 GiB for scratch and metadata**. Per-volume estimates use occupied bytes
plus margin, falling back to full partition capacity when free-space data is
missing. No WIM compression savings are assumed. These remain estimates, not a
native provider space guarantee; execution must repeat checks and meet its own
scratch/output requirements.

The [preparation schema](../schemas/machine-capture-preparation.schema.json)
binds the source assessment fingerprint, GPT layout fingerprint, original disk
and partition metadata, repository UUID/path/marker hash, destination identities
and capacity. Every source partition remains represented. EFI, Windows and
existing WinRE have deterministic candidate payload names; MSR has no payload.
Native partition numbers are retained separately from geometric order and
candidate image names. Original GUIDs are provenance, not authorization to clone
them to a restore target; restore identity policy remains a separate contract.

`PreparationFingerprint` hashes the ordered record as compressed UTF-8 PowerShell
JSON before that property is added. It detects changed preparation content; it
is not a signature, continuous lock or saved approval. Returned data is detached
from service discovery objects. No file, directory, Image Set, staging marker,
confirmation challenge, image or publication record is created.

`PrerequisitesBound=true` describes this successful binding only. The scope flags
`AuthorizesMutation`, `ExecutionSupported`, `ReadyForCapture` and `ContentVerified`
are always false. Existing mutating services must reject this schema as an
operation plan. Failures return a normalized command error, never a volume-only
capture fallback or a silently substituted repository. Bindings identify
discovered disks; virtual backing is not proof of separate physical failure domains.

## Remaining gates

Tests use disposable directory markers, synthetic storage snapshots and mocked
native GPT queries. No real disk is mutated. Native GPT disposable-VM
qualification remains pending; these tests do not qualify machine capture or a
new WIM/ISO. Physical testing remains deferred by the user.

Source validation on 2026-10-28 passed 836 tests in the full PowerShell 7 suite
and 172 affected preparation, command, assessment and GPT tests under Windows
PowerShell 5.1, with zero failed tests or containers. Schema serialization,
repository policy/link checks and PowerShell syntax validation also passed.

Next are qualified EFI/WinRE content provider capabilities, confirmed multi-payload
capture into operation-owned staging, complete verification/evidence, atomic
publication and guarded reconstruction. Each mutation workflow must keep one
complete review and affirmative confirmation, fresh identity validation, failure
reporting and preserved staging. See [machine recovery](machine-recovery.md),
[GPT inspection](gpt-layout-inspection.md), [safety](safety.md) and [roadmap](roadmap.md).
