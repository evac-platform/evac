# Disposable VHD GPT layout qualification — 2026-09-04

## Scope

The guarded `microsoft.storage` layout executor was exercised against a newly
created, separately marked 2 GiB dynamic VHDX on host `WS01`. The fixture was
resolved through its exact disk-image path and stable disk identity; disk number
was display-only. No physical disk, image deployment, or boot test was in scope.

## Safety binding

- VHDX: `C:\WinPE-Recovery-Integration\layout-disposable\layout-target.vhdx`
- stable disk ID: `60022480E3F283294CE733A42066681F`
- size: `2147483648` bytes
- boot disk: false
- system disk: false
- confirmation: exact `ERASE <stable-id>` phrase supplied for each destructive
  attempt

The retained fixture and generated evidence remain outside the repository.

## Initial finding and correction

The first integration attempt reached verification but failed because Windows
Storage automatically created an MSR during `Initialize-Disk`; the provider
then created the separately planned MSR, producing four partitions. No retry was
performed until the result was inspected read-only and a new plan was confirmed.

Commit `4433f45` added an explicit `NormalizeInitializedDisk` mutation. It
accepts an empty initialized disk or exactly one automatic MSR, removes only
that partition object, and fails closed for any other state. This preserves the
fully displayed EFI/MSR/Windows mutation sequence.

## Windows PowerShell 5.1 result

Commit `c35c1c7` was executed through Windows PowerShell `5.1.26100.9168`.
Operation `43a1fea0-2e82-433e-80e2-469027105e8b` completed all eight planned
mutations. Journal `5a491fb7-8822-466d-b5dc-c31d4f6bc799` ended `Completed`
with last completed mutation sequence 8 and no operation errors.

Read-only verification operation `f6f7bb6f-d271-4678-8e23-4a88da4ebfa4`
returned `DiskLayoutVerification: Passed` for stable identity, GPT style,
partition order/sizes, GPT type GUIDs, filesystems, and WinRE visibility. The
resulting exact layout was:

| Order | Role | Size bytes | GPT type | Filesystem |
| --- | --- | ---: | --- | --- |
| 1 | EFI | 104857600 | `c12a7328-f81f-11d2-ba4b-00a0c93ec93b` | FAT32 |
| 2 | MSR | 16777216 | `e3c9e316-0b5c-4db8-817d-f92df00215ae` | none |
| 3 | Windows | 1073741824 | `ebd0a0a2-b9e5-4433-87c0-68b6b72699c7` | NTFS |

Retained evidence:

- path: `C:\WinPE-Recovery-Integration\layout-disposable\layout-qualification-powershell51.json`
- SHA-256: `c9d52461c33c9491737fb74f8a7ece7c53eac7b6aa5eb35c52de1ee9b94488f5`

## Claim boundary

This establishes one Windows PowerShell 5.1 host-side execution against one
marked disposable virtual disk. It does not establish WinPE execution, physical
disk safety, image deployment, bootability, WinRE creation, or representative
hardware compatibility. The VHDX remains attached for inspection.
