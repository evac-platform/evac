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
publication, confirmation, or journal responsibility. No capture workflow
execution command is exposed or qualified yet.

`Recovery.CaptureExecution` implements the first service-level execution
envelope for `WindowsVolumeCapture` with single-WIM output. Before any mutation,
it validates the exact confirmation challenge, embedded runtime identity,
repository UUID/state, offline Windows source, fresh stable partition identity
and size, empty operation staging path, and fixed provider capability. It owns
the three planned stages: create marked staging, invoke provider capture, and
write unverified Image Set metadata. It returns a separate verification plan
and never publishes the result. Failed owned staging is preserved for explicit
inspection and future marker-bound rollback.

`GeneralizedDeployment`, `RecoverySnapshot`, and split-WIM execution remain
blocked until their execution metadata and staging contracts are implemented.
