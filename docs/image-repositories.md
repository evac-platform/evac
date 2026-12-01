# Image repositories and catalogs

## Repository marker

An image repository is rooted at `EvacImages/` and identified by
`EvacImages/repository.json`. The marker carries an immutable repository
UUID and declares one publication mode:

- `AtomicRename` publishes a fully validated staging directory by renaming it
  into the repository root.
- `CommitMarker` publishes only after a `COMMITTED` marker is present in the
  final UUID-named directory.

`Find-PrimeImageRepository` accepts explicit search roots. For each root it
checks only the known marker location. It does not recursively search a disk,
infer a repository from a volume label, connect network storage, or select one
repository when several are found.

```powershell
Import-Module ./src/Repositories/Prime.Repositories.psd1
$repositories = @(Find-PrimeImageRepository -SearchRoot @('D:\', 'E:\'))
for ($i = 0; $i -lt $repositories.Count; $i++) {
    "{0}. {1}" -f ($i + 1), $repositories[$i].RepositoryPath
}
[int]$choice = Read-Host 'Repository number'
if ($choice -lt 1 -or $choice -gt $repositories.Count) { throw 'Invalid selection.' }
$catalog = Get-PrimeImageCatalog `
    -RepositoryPath $repositories[$choice - 1].RepositoryPath
```

The caller must explicitly choose among multiple results before requesting a
catalog; discovery does not make that selection.

## Image Set contracts

Each immediate UUID-named directory is an Image Set whose source-of-truth files
are independently versioned:

| File | Schema ID | Ownership |
| --- | --- | --- |
| `manifest.json` | `evac.image-set-manifest` | Immutable capture and verification provenance |
| `metadata.json` | `evac.image-set-metadata` | Editable friendly name, version, description, and tags |
| `checksums.json` | `evac.image-set-checksums` | SHA-256 and size records |
| `layout.json` | `evac.image-set-layout` | Semantic recovery layout, not future target identity |

The manifest supports `GeneralizedDeployment`, `PrimeSnapshot`, and
`WindowsVolumeCapture`. A generalized deployment manifest requires an explicit
technician declaration; offline evidence alone is not treated as proof that
Sysprep `/generalize` ran. Platform-created sets declare WIM, ESD, or split-WIM
files below `images/`. Absolute and traversal paths are rejected.

Schemas live under `schemas/`. An unsupported version is never rewritten or
silently migrated. Any future transformation creates a new ImageSetId and may
record the old set as its parent.

## Disposable catalog

`Get-PrimeImageCatalog` enumerates only immediate Image Set directories in
one explicit repository. It skips `.staging`, `.trash`, and reparse-point
directories. In `CommitMarker` mode, directories without `COMMITTED` are not
discoverable. The returned catalog has schema ID
`evac.image-catalog`, is explicitly marked disposable, and can always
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

`Get-PrimeImageSetLayout` resolves one explicit UUID only through that
bounded catalog and returns its validated `layout.json` contract only while the
Image Set is `Available`. The shared `images.layout` command exposes the same
read-only boundary to presentation clients; it never searches for another set
or mutates repository content.

## Guarded lifecycle operations

`Prime.RepositoryLifecycle` isolates mutations from read-only discovery and
advertises the `builtin.repository-filesystem` provider. Publication, trash,
and restoration
begin with JSON-friendly `evac.operation-plan` records. Plans bind the
repository UUID, ImageSetId, publication mode, exact source/destination paths,
and every planned filesystem mutation. Execution uses high-impact
`ShouldProcess` and requires `ConfirmedPlanId` to exactly match the displayed
plan.

Publication accepts only
`EvacImages/.staging/<CaptureOperationId>`. The staging directory must agree
with manifest provenance, its Image Set must have passed verification, and its
actual files must match `checksums.json`. A plan snapshots every staged file;
execution recalculates the snapshot immediately before publication.

- `AtomicRename` moves the complete staging directory to its permanent UUID.
- `CommitMarker` copies the snapshot, verifies the copy, and creates
  `COMMITTED` last. The source staging directory is preserved. If copying or
  verification fails, the uncommitted destination is preserved and remains
  invisible to the normal catalog for technician inspection.

Normal deletion is `New-PrimeImageSetTrashPlan` followed by a confirmed
`Invoke-PrimeImageSetTrash`. It revalidates repository and manifest identity,
then atomically moves the exact UUID directory to
`EvacImages/.trash/<ImageSetId>`. The result is explicitly recoverable.

Restoration uses `New-PrimeImageSetRestorePlan` followed by a confirmed
`Invoke-PrimeImageSetRestore`. It binds the same UUID to the exact trash and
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

## Connected repository search

Images, Capture, Deployment, and Bare-Metal Layout repository prompts accept
`S` to search connected local partitions for `EvacImages/repository.json`.
The shared read-only `images.repositories` command uses fresh storage inventory,
checks only known marker locations, prefers drive-letter access paths, and
avoids duplicate entries for aliases of the same partition. It neither crawls
files recursively nor creates, unlocks, mounts, or connects storage.

The numbered list shows repository friendly names, current paths, disks, and
partitions. Invalid markers and missing stable identities are not selectable;
unreadable roots are reported while other roots remain searchable. There is
no automatic selection, including when only one repository is found. Blank
selection cancels, and arbitrary repository path entry remains available.

A searched Capture or Deployment selection carries its stable disk/partition
identities into planning, removing the manual repository identity prompts.
The fresh catalog must retain the selected repository UUID. Service-level
source/destination revalidation and exact execution confirmation still apply.
Capture planning through search takes four inputs: Windows choice, S, repository
choice, and image name, followed by the existing separate execution review.
Typed paths and previously remembered paths retain manual identity entry.
Repository creation remains outside the TUI; a repository must be provisioned
before search can discover it.

## Capture space estimate and failure export (2026-10-10)

Physical capture uses fresh source occupied bytes (partition capacity minus
reported free bytes) plus the larger of ten percent or 256 MiB for destination
space preflight. It assumes no compression savings. If source free-space data
is absent or invalid, preflight retains the partition-capacity fallback.
This is an estimate, not a guarantee of WIM size: sparse/compressed files can
expand, and an eventual provider failure preserves staging for inspection.
Source partition capacity remains the unchanged identity check. Execution
repeats storage binding and space assessment immediately before mutation.
The capture review displays the estimate and basis. Analytics exports retain
up to ten capture outcomes and the displayed error lines for failed captures;
plans, confirmation phrases, and successful plan details are not retained.

### Capture update (2026-10-11)

The Capture page displays one review of the selected Windows source and stable
identities, repository, staging writes (including disk-backed DISM scratch and
diagnostics), verification/checksum/evidence writes, and final publication path.
One affirmative `Y` or `yes` starts the sequence; other input cancels before
capture. No exact phrase needs to be typed by the technician.

Shared services still enforce content-bound challenges, fresh storage identity
validation, immutable plans and checkpoint journals. The TUI uses those service
challenges internally only within the approved capture sequence. Verification,
evidence and publication plans must match the approved capture operation,
ImageSetId, repository and paths. Verification must pass before evidence is
recorded, and evidence must succeed before publication. Failures stop the
sequence and preserve staging without retry. No approval or challenge is saved
in TUI state. DISM uses scratch storage and a persistent native log beneath the
owned staging directory. Capture failures also retain `capture-failure.json`
and show technical details in the result and analytics history.


## Combined capture and restore candidate (2026-10-12)

Repository selectors now search automatically on entry. Select a displayed number, P for a manual path, or blank to cancel. Previous selections are not silently reused. The S search action is retired.
