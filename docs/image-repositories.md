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

## Deferred mutations

This foundation does not create repositories, publish staging directories,
resume interrupted work, quarantine sets, move sets to `.trash`, or permanently
delete content. Those operations require immutable plans, explicit mutation
summaries, confirmation, identity revalidation, and isolated tests before they
are added.
