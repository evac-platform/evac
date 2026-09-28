# Offline capture planning

`Recovery.CapturePlanning` defines read-only planning contracts for future
offline Windows capture. It does not execute DISM or create repository content.
Every mutating capture plan binds an explicit provider, source root, stable
partition identity, repository UUID/path, operation UUID, and Image Set UUID.
Disk numbers and drive letters are rejected as stable identities.

The supported planning modes are:

- `GeneralizedDeployment`: requires an affirmative technician declaration.
  Conflicting evidence requires a separate explicit override.
- `RecoverySnapshot`: requires an explicit stable disk identity and semantic
  partition-layout snapshot in addition to the captured Windows volume.
- `WindowsVolumeCapture`: captures an explicitly selected offline Windows
  volume without claiming generalization or whole-disk reconstruction data.

Plans stage beneath `RecoveryImages/.staging/<OperationId>` and never publish
directly. Balanced compression and a single WIM are defaults. When a repository
advertises a maximum file size smaller than the conservative source-size input,
the plan selects split-WIM output. Capture and verification are separate
operation plans; even successful verification must not automatically publish.

Example planning flow:

```powershell
$sourceRoot = Read-Host 'Explicit offline Windows root'
$partitionId = Read-Host 'Stable source partition identity'
$repositoryPath = Read-Host 'Explicit RecoveryImages repository path'
$repositoryId = Read-Host 'Repository UUID shown by discovery'

Import-Module ./src/Capture/Recovery.CapturePlanning.psd1
$capture = New-RecoveryOfflineCapturePlan `
    -CaptureType WindowsVolumeCapture `
    -SourceRoot $sourceRoot `
    -SourcePartitionStableId $partitionId `
    -SourceSizeBytes 100000000000 `
    -RepositoryId $repositoryId `
    -RepositoryPath $repositoryPath `
    -ProviderId microsoft.dism `
    -FriendlyName 'Explicitly selected Windows volume'

$verification = New-RecoveryCaptureVerificationPlan -CapturePlan $capture
```

The byte count in this example is deliberately supplied rather than inferred;
the command layer obtains it from the technician-selected partition record.

The DISM provider now implements the low-level `CaptureOfflineWindows`
capability for one explicit source root and one explicit new `.wim` path. It
requires the destination directory to exist, enables DISM integrity checking
and verification, and refuses split-WIM output. It has no repository, metadata,
publication, confirmation, or journal responsibility. Capture execution is
exposed through the shared command layer described below; physical qualification
is still pending.

`Recovery.CaptureExecution` implements the first service-level execution
envelope for `WindowsVolumeCapture` with single-WIM output. Before any mutation,
it validates the exact confirmation challenge, embedded runtime identity,
repository UUID/state, offline Windows source, fresh source and destination
disk/partition identity and access-path binding, different physical disks,
source size, empty operation staging path, and fixed provider capability. It owns
the three planned stages: create marked staging, invoke provider capture, and
write unverified Image Set metadata. It returns a separate verification plan
and never publishes the result. Failed owned staging is preserved for explicit
inspection and future marker-bound rollback.

`Recovery.CaptureVerification` implements the corresponding read-only
verification service for the initial single-WIM `WindowsVolumeCapture` path.
It requires the exact verification plan returned by capture execution,
revalidates the repository UUID and staging location, checks the capture marker
against the canonical capture-plan fingerprint, validates all staged document
identities and source-layout evidence, opens the WIM through the provider fixed
by the plan, and calculates its SHA-256 hash. The result uses the versioned
`winpe-recovery.capture-verification-report` contract and contains proposed
`checksums.json` and passed-manifest documents.

Verification deliberately does not write those proposed documents or publish
the Image Set. Persisting verification evidence changes staging and therefore
uses `Recovery.CaptureEvidence`: a separate two-stage mutation plan, exact
content-bound confirmation, fresh provider verification, immediate manifest
and image-hash revalidation, and an in-memory checkpoint journal. It writes
`checksums.json` first and records `VerificationStatus: Passed` last. A partial
failure remains unpublished for explicit inspection. Success returns a
separate repository publication plan; it does not publish automatically.

The shared command surface now exposes the complete bounded sequence as
`capture.simulate`, `capture.execute`, `capture.verify`,
`capture.evidence.simulate`, `capture.evidence.execute`,
`capture.publish.simulate`, and `capture.publish.execute`. Each mutating command
requires the exact plan, its content-bound challenge, matching plan UUID, and
case-sensitive confirmation phrase. Capture and evidence execution also repeat
their workflow-specific identity and content checks immediately before their
first write. Capture provenance comes only from the bootstrap-owned embedded
WIM build identity in `PlatformContext`; clients cannot supply or replace it.
Publication delegates to the existing repository lifecycle service after the
command boundary validates the same shared challenge.

The technician TUI exposes only the first, non-executing step. It collects an
explicit offline Windows root, stable source and repository disk/partition
identities, byte size, and friendly name; resolves the repository UUID through
the read-only catalog command; and displays the returned mutation summary and
warnings. The presentation layer retains only rendered text, never the plan or
a confirmation challenge, and does not invoke `capture.execute`.

`GeneralizedDeployment`, `RecoverySnapshot`, and split-WIM execution remain
blocked until their execution metadata, staging, and verification contracts
are implemented.
