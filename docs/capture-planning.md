# Offline capture planning

`Prime.CapturePlanning` defines read-only planning contracts used by offline
Windows capture. This planning module does not execute DISM or create repository content.
Every mutating capture plan binds an explicit provider, source root, stable
partition identity, repository UUID/path, operation UUID, and Image Set UUID.
Disk numbers and drive letters are rejected as stable identities.

The supported planning modes are:

- `GeneralizedDeployment`: requires an affirmative technician declaration.
  Conflicting evidence requires a separate explicit override.
- `PrimeSnapshot`: requires an explicit stable disk identity and semantic
  partition-layout snapshot in addition to the captured Windows volume.
- `WindowsVolumeCapture`: captures an explicitly selected offline Windows
  volume without claiming generalization or whole-disk reconstruction data.

Plans stage beneath `EvacImages/.staging/<OperationId>` and never publish
directly. The planning API defaults to Balanced and one WIM; the TUI explicitly
selects Speed by default as described in [capture priority](capture-priority.md). When a repository
advertises a maximum file size smaller than the conservative source-size input,
the plan selects split-WIM output. Capture and verification are separate
operation plans. Verification alone grants no publication authority. The TUI's
single review can approve the complete sequence; its orchestrator publishes
automatically only after verification and evidence succeed under that approval.

Example planning flow:

```powershell
$sourceRoot = Read-Host 'Explicit offline Windows root'
$partitionId = Read-Host 'Stable source partition identity'
$repositoryPath = Read-Host 'Explicit EvacImages repository path'
$repositoryId = Read-Host 'Repository UUID shown by discovery'

Import-Module ./src/Capture/Prime.CapturePlanning.psd1
$capture = New-PrimeOfflineCapturePlan `
    -CaptureType WindowsVolumeCapture `
    -SourceRoot $sourceRoot `
    -SourcePartitionStableId $partitionId `
    -SourceSizeBytes 100000000000 `
    -RepositoryId $repositoryId `
    -RepositoryPath $repositoryPath `
    -ProviderId microsoft.dism `
    -FriendlyName 'Explicitly selected Windows volume'

$verification = New-PrimeCaptureVerificationPlan -CapturePlan $capture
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

`Prime.CaptureExecution` implements the first service-level execution
envelope for `WindowsVolumeCapture` with single-WIM output. Before any mutation,
it validates the exact confirmation challenge, embedded runtime identity,
repository UUID/state, offline Windows source, fresh source and destination
disk/partition identity and access-path binding, different physical disks,
source size, empty operation staging path, and fixed provider capability. It owns
the three planned stages: create marked staging, invoke provider capture, and
write unverified Image Set metadata. It returns a separate verification plan
and never publishes the result. Failed owned staging is preserved for explicit
inspection and future marker-bound rollback.

`Prime.CaptureVerification` implements the corresponding read-only
verification service for the initial single-WIM `WindowsVolumeCapture` path.
It requires the exact verification plan returned by capture execution,
revalidates the repository UUID and staging location, checks the capture marker
against the canonical capture-plan fingerprint, validates all staged document
identities and source-layout evidence, opens the WIM through the provider fixed
by the plan, and calculates its SHA-256 hash. The result uses the versioned
`evac.capture-verification-report` contract and contains proposed
`checksums.json` and passed-manifest documents.

Verification deliberately does not write those proposed documents or publish
the Image Set. Persisting verification evidence changes staging and therefore
uses `Prime.CaptureEvidence`: a separate two-stage mutation plan, exact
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

The technician TUI collects an explicit offline Windows source, a discovered
repository, image name and compression priority. One review/Y approves capture,
verification, evidence and gated publication. Shared commands execute the bound
plans and challenges internally; the TUI does not implement imaging or storage
mutations. Failure preserves staging and diagnostics without automatic retry.

`GeneralizedDeployment`, `PrimeSnapshot`, and split-WIM execution remain
blocked until their execution metadata, staging, and verification contracts
are implemented.
