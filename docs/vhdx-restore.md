# Restore a VHDX capture to disk

Status: first implementation on the feature branch; not released or qualified for
physical use yet. Open **Deployment > Restore VHDX to Disk**, or run
`evac rollout -Mode Vhdx` from Scout/WinPE.

## Supported scope

- Published, verified EVAC capture sets on a separately inventoried local NTFS
  partition, using standalone fixed/dynamic VHDX files.
- One explicitly selected captured disk and one explicitly selected destination.
- Destination capacity must exactly equal the captured virtual disk capacity,
  with the same logical sector size (512 or 4096 bytes). No resizing or GPT
  relocation is performed. Smaller and larger disks are both refused.
- Internal SATA/ATA/SAS/SCSI/RAID/NVMe destinations. USB/removable destinations,
  source storage, running system/recovery media, ambiguous identities and
  unknown health/state are refused. Readable source storage may be on USB.
- Runtime writes require WinPE. The existing Builder DISM broker is not used.

## Operation

Discovery lists capture sets, captured files and eligible disks. Manual capture
folder entry is available when automatic discovery finds no sets. The review
names the selected source/target and every existing destination partition, and
requires one affirmative Y bound to the exact plan.

Execution revalidates the plan, holds read-only source file identity leases,
checks the complete VHDX SHA-256 once, and attaches the image read-only without
letters. It checks source storage and destination hardware again, takes the
destination offline and verifies the opened raw handle's number, geometry and
offline/writable state before writing.

The entire logical disk is restored, including zero-filled sparse ranges. The
primary boot/table prefix is invalidated first and committed only after the
source logical digest matches the capture manifest. Destination read-back must
match the complete captured logical SHA-256. Progress uses measured bytes and
elapsed time; a per-attempt JSONL report is kept beside the capture set.

The destination stays offline after success, cancellation or failure. There is
no automatic rollback, resume, boot repair or online transition. Reboot/bring it
online deliberately for a separate Windows boot test. Restore all required disks
of a multi-disk capture separately; a verified single-disk write does not certify
whole-machine recovery. Ordinary/generalized WIM workflows remain independent.

## Qualification and host broker

Mocks and file/stream fixtures cover refusal, confirmation, changing identities,
corrupt input, sparse zeros, short reads, write/read-back failure and cancellation.
The native reader fixture creates a small marked VHDX file and attaches it only
read-only; it never opens a raw destination. It needs administrator privileges.
An elevated attempt reached the reader but its test probe used an invalid
single-byte raw read. The probe is corrected to a full sector. Its SYSTEM broker
rerun passed on Windows on 2026-12-01; real WinPE destination-write and Windows
boot tests remain pending.

The separate [host-side qualification-only broker](../broker/Host/README.md) is
implemented on its stacked feature branch. It runs one fixed disposable reader
fixture from a protected payload and accepts no caller script, path, image or
disk. Hardened setup rejects unsafe existing paths/ACLs and deploys fresh secured
scripts. The existing DISM allowlist is unchanged. On 2026-12-01, upgrading the
existing broker and repeating installation passed, as did unelevated access
checks, SYSTEM reader execution, extra-property rejection and replay handling.
All eight reader checks passed, including a full-sector read, blocked source
writes, unchanged source hash and released source handle. A clean first-time
installation remains unqualified. Installation needs a reviewed administrator
action. The broker never grants permission to restore host disks.

See [implementation/qualification milestones](vhdx-restore-planning.md).
