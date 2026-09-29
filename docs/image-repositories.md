# Image repositories and catalogs

## Repository marker

An image repository is rooted at `RecoveryImages/` and identified by
`RecoveryImages/repository.json`. The marker carries an immutable repository
UUID and declares one publication mode:

- `AtomicRename` publishes a fully validated staging directory by renaming it
  into the repository root.
- `CommitMarker` publishes only after a `COMMITTED` marker is present in the
  final UUID-named directory.

`Find-RecoveryImageRepository` accepts explicit search roots. For each root it
checks only the known marker location. It does not recursively search a disk,
infer a repository from a volume label, connect network storage, or select one
repository when several are found.

```powershell
Import-Module ./src/Repositories/Recovery.Repositories.psd1
$repositories = @(Find-RecoveryImageRepository -SearchRoot @('D:\', 'E:\'))
$catalog = Get-RecoveryImageCatalog `
    -RepositoryPath $repositories[0].RepositoryPath
```

The caller must explicitly choose among multiple results before requesting a
catalog; discovery does not make that selection.

## Image Set contracts

Each immediate UUID-named directory is an Image Set whose source-of-truth files
are independently versioned:

| File | Schema ID | Ownership |
| --- | --- | --- |
| `manifest.json` | `winpe-recovery.image-set-manifest` | Immutable capture and verification provenance |
| `metadata.json` | `winpe-recovery.image-set-metadata` | Editable friendly name, version, description, and tags |
| `checksums.json` | `winpe-recovery.image-set-checksums` | SHA-256 and size records |
| `layout.json` | `winpe-recovery.image-set-layout` | Semantic recovery layout, not future target identity |

The manifest supports `GeneralizedDeployment`, `RecoverySnapshot`, and
`WindowsVolumeCapture`. A generalized deployment manifest requires an explicit
technician declaration; offline evidence alone is not treated as proof that
Sysprep `/generalize` ran. Platform-created sets declare WIM, ESD, or split-WIM
files below `images/`. Absolute and traversal paths are rejected.

Schemas live under `schemas/`. An unsupported version is never rewritten or
silently migrated. Any future transformation creates a new ImageSetId and may
record the old set as its parent.

## Disposable catalog

`Get-RecoveryImageCatalog` enumerates only immediate Image Set directories in
one explicit repository. It skips `.staging`, `.trash`, and reparse-point
directories. In `CommitMarker` mode, directories without `COMMITTED` are not
discoverable. The returned catalog has schema ID
`winpe-recovery.image-catalog`, is explicitly marked disposable, and can always
be rebuilt from Image Sets.

Catalog states are:

| State | Meaning |
| --- | --- |
| `Available` | Required documents, image files, recorded sizes, checksums, and prior verification status are structurally usable |
| `Incomplete` | A required document or declared image is absent |
| `Corrupt` | JSON, identity, path, format consistency, or prior verification is invalid |
| `UnsupportedFormat` | A schema, checksum algorithm, or image format is unsupported |
| `Unverified` | Required integrity evidence has not passed or recorded size/checksum evidence is incomplete |
| `Quarantined` | An explicit `QUARANTINED` marker prevents normal use |

Catalog generation deliberately does not calculate file hashes, open WIMs, or
recursively inventory content. Explicit integrity verification is a separate,
potentially expensive operation.

`Get-RecoveryImageSetLayout` resolves one explicit UUID only through that
bounded catalog and returns its validated `layout.json` contract only while the
Image Set is `Available`. The shared `images.layout` command exposes the same
read-only boundary to presentation clients; it never searches for another set
or mutates repository content.

## Guarded lifecycle operations

`Recovery.RepositoryLifecycle` isolates mutations from read-only discovery and
advertises the `builtin.repository-filesystem` provider. Publication, trash,
and restoration
begin with JSON-friendly `winpe-recovery.operation-plan` records. Plans bind the
repository UUID, ImageSetId, publication mode, exact source/destination paths,
and every planned filesystem mutation. Execution uses high-impact
`ShouldProcess` and requires `ConfirmedPlanId` to exactly match the displayed
plan.

Publication accepts only
`RecoveryImages/.staging/<CaptureOperationId>`. The staging directory must agree
with manifest provenance, its Image Set must have passed verification, and its
actual files must match `checksums.json`. A plan snapshots every staged file;
execution recalculates the snapshot immediately before publication.

- `AtomicRename` moves the complete staging directory to its permanent UUID.
- `CommitMarker` copies the snapshot, verifies the copy, and creates
  `COMMITTED` last. The source staging directory is preserved. If copying or
  verification fails, the uncommitted destination is preserved and remains
  invisible to the normal catalog for technician inspection.

Normal deletion is `New-RecoveryImageSetTrashPlan` followed by a confirmed
`Invoke-RecoveryImageSetTrash`. It revalidates repository and manifest identity,
then atomically moves the exact UUID directory to
`RecoveryImages/.trash/<ImageSetId>`. The result is explicitly recoverable.

Restoration uses `New-RecoveryImageSetRestorePlan` followed by a confirmed
`Invoke-RecoveryImageSetRestore`. It binds the same UUID to the exact trash and
canonical paths, snapshots and verifies the trashed content, refuses any
destination collision, and revalidates everything immediately before its
same-repository atomic move. Commit-marker repositories retain and require the
original `COMMITTED` marker.

Repository creation, permanent deletion, and automatic staging cleanup/resume
remain deferred. Permanent deletion is explicitly absent from the provider
capabilities. Plans for the three capture modes are described in
[offline capture planning](capture-planning.md); only the bounded single-WIM
`WindowsVolumeCapture` path currently has confirmation-gated execution,
verification, evidence persistence, and publication command orchestration.
