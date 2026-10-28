# Full-machine backup and recovery

## Current increment -- 2026-10-28

`src/MachineRecovery/Recovery.MachineAssessment` implements read-only source
assessment through `machine.capture.assess`. The command uses fresh storage
inventory with protection assessment and fresh Windows discovery, requiring
explicit stable source-disk and Windows-partition identities. Results follow the
[machine capture assessment schema](../schemas/machine-capture-assessment.schema.json).

This increment produces a source blueprint and blockers. It does not create a
backup, mount hidden partitions, assign letters, unlock storage, select a
repository, run DISM, change attributes or authorize restore. Machine capture
and restore execution and TUI integration remain unimplemented. Existing volume
capture and restore keep their current contracts.

From an initialized CLI session with an explicit `PlatformContext`:

```powershell
$sourceDiskId = Read-Host 'Stable source disk identity from fresh discovery'
$windowsPartitionId = Read-Host 'Native Windows partition identity from discovery'
$result = Invoke-RecoveryCommand -Name machine.capture.assess `
    -Context $PlatformContext -Parameters @{
        SourceDiskStableId = $sourceDiskId
        WindowsPartitionStableId = $windowsPartitionId
    }
$result.Data
```

`Succeeded` means assessment completed, including when blockers are present;
check `Data.SourceLayoutSupported` and `Data.Blockers`. Missing/ambiguous selected
identities or malformed geometry return a normalized failure. No source is
selected by default. Numeric native hardware IDs are accepted only when uniquely
bound by discovery; a disk number cannot substitute for `StableId`.

## Repository-bound preparation

`machine.capture.prepare` now combines fresh source assessment, GPT metadata and
an explicitly selected repository UUID/root/disk/partition. It checks complete
native partition bindings, aggregate payload space plus 1 GiB scratch/metadata
allowance, repository health/encryption and marker hashes, then repeats discovery
and rejects changed bindings. The returned preparation record creates no staging
and authorizes no capture. See [capture preparation](machine-capture-preparation.md)
for parameters, schema and remaining execution gates.

## Source coverage and limits

The next source increment adds `storage.gpt-layout`, a separate read-only native
query for reconstruction metadata: disk/partition GUIDs, usable bounds, names
and all 64 GPT attribute bits, with discovery binding before and after the query.
It returns a fingerprinted record and no execution authority. See
[GPT metadata inspection](gpt-layout-inspection.md) for the contract and pending
native qualification. Repository-bound preparation now consumes this metadata;
confirmed multi-payload capture planning/execution remains next.

The initial scope is an offline GPT/UEFI disk with one EFI, one MSR, one
explicitly selected Windows partition and zero or one WinRE partition. Roles
bind native GPT types, not labels, drive letters or ordering. Every partition
retains its native identity, offset, size, type, discovered access paths and
available hidden/default-letter/read-only flags. Normalized disk discovery now
exposes logical and physical sector sizes.

- EFI, Windows and existing WinRE need captured contents. Empty partitions or
  newly written boot files cannot substitute for original EFI/WinRE contents.
  MSR has no filesystem payload and is marked for reconstruction.
- Extra data/OEM/unknown partitions, duplicate roles, malformed/overlapping
  geometry, ambiguous/non-native identities and unsupported filesystems block
  the initial scope. Every partition remains visible; none is silently omitted.
- Unknown, locked, unlocked encrypted and suspended BitLocker states block
  content capture pending an explicit encryption-preservation policy.
- Missing EFI/WinRE access paths are reported without mounting or assigning
  letters. Inaccessible content is never treated as empty.
- Running/system/offline or unknown-state sources and technician-protected
  storage are blocked. Structural EFI/MSR/WinRE protection does not authorize
  modifying them during assessment.
- Aggregate space is estimated from occupied bytes plus per-volume margin,
  falling back to full partition capacity when free-space data is unavailable.
  No compression savings or destination approval are assumed.

`SourceLayoutSupported=true` means only that the source meets this initial
scope. `ReadyForCapture`, `ExecutionSupported`, `AuthorizesMutation` and
`BootQualified` are always false. A blueprint is neither an Image Set nor an
operation plan. Existing confirmation/execution services must not accept it as
one. Snapshot flags are not complete raw GPT attributes or proof of current
filesystem access; native metadata/content checks remain necessary.

## Remaining implementation sequence

The source-level increment has 46 assessment tests, including failure cases for
partition coverage, identity ambiguity, encryption, access paths, geometry,
aggregate space estimates and Windows 5.1 scalar behavior. Command tests cover
fresh protected discovery, exact input binding, normalized failure and absence
of a machine mutation command. Storage tests cover known/unknown sector sizes.
Schema serialization is checked under PowerShell 7. This is source-level
validation only; no new WIM/ISO or machine backup is qualified by these tests.

1. Implemented: read-only GPT metadata inspection and repository-bound machine
   preparation. Native GUID/type/number/geometry bind source discovery before and
   after inspection; the exact repository, marker and aggregate capacity are
   revalidated. Native disposable-VM qualification remains pending. Keep secrets
   and recovery keys out of metadata/logs.
2. Qualify capture/apply of EFI and WinRE contents behind public provider
   capabilities, separate from Windows-only imaging assumptions.
3. Add one operation-owned multi-payload `RecoverySnapshot` staging set with
   exact partition-to-image bindings. Existing semantic-layout planning alone
   does not prove full content coverage. Verify every payload, preserve failed
   staging and publish atomically only after complete verification.
4. Add restore inspection and immutable target-bound reconstruction plans.
   Preserve supported layout semantics, sector constraints and recovery
   attributes. Initially reject incompatible/smaller targets rather than resize.
5. Add guarded reconstruction, all-content apply, boot provisioning, WinRE
   registration and separate offline verification. One full review and one
   affirmative approval cover every mutation in each capture/recovery sequence,
   including evidence and publication where applicable.
6. Qualify on marked disposable VM storage: cancellation, changed identities or
   content, partial failure, restored Windows boot and recovery availability.
   The user deferred physical testing; retain that as a separate outstanding gate.

This is file-based machine recovery work, not a sector-for-sector clone.
MBR/BIOS, arbitrary data/OEM partitions, encrypted-volume preservation, resizing
and interrupted-write resume need additional contracts and qualification.
WindowsVolumeCapture remains volume-only and cannot satisfy a future machine
backup contract. No image generalization relabeling is permitted.

See [roadmap](roadmap.md), [volume restore](volume-restore.md),
[architecture](architecture.md), [safety](safety.md), and
[qualification levels](testing-and-qualification.md).
