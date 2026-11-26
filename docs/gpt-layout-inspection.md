# Read-only GPT metadata inspection

## Implemented source contract -- 2026-10-28

`src/Storage/Recovery.GptLayout` exports `Get-RecoveryGptDiskLayout`. The shared
command `storage.gpt-layout` accepts only an explicit `DiskStableId`, never a
drive letter, path, disk-number override or default disk. It obtains fresh
Storage discovery before and after one bounded native layout query. The selected
stable identity must bind uniquely to a disk number, and the native GPT disk GUID
and every partition must match both discovery snapshots.

```powershell
$diskId = Read-Host 'Explicit stable disk identity from discovery'
$result = Invoke-RecoveryCommand -Name storage.gpt-layout `
    -Context $PlatformContext -Parameters @{DiskStableId = $diskId}
$result.Data
```

The service returns the versioned
[GPT layout record](../schemas/gpt-disk-layout.schema.json): disk GUID, disk and
sector sizes, usable bounds, maximum partition count, partition GUID/type,
number, offset, size, Unicode name and all 64 GPT attribute bits. Attributes are
fixed-width strings such as `0x8000000000000001`, avoiding JSON numeric precision
loss. Unknown attribute bits are preserved. Partition names are necessary
reconstruction metadata, not log messages.

`LayoutFingerprint` is SHA-256 of UTF-8 compressed PowerShell JSON for the
ordered returned record before the fingerprint property is added. Partitions are
ordered by their native partition numbers. It binds identities, geometry, names,
attributes and scope flags. It is a change-detection value, not a signature,
continuous lock or authorization. Future executors must repeat native inspection
and source validation immediately before writes.

## Native boundary and failure handling

An original, dependency-free C# interop helper opens only the resolved
`PhysicalDrive` with `GENERIC_READ`, sharing read/write access so inspection does
not request exclusive ownership. `OPEN_EXISTING` prevents file creation. It sends
only `IOCTL_DISK_GET_DRIVE_LAYOUT_EX` with no input buffer. There is no write
access, arbitrary caller-selected IOCTL, layout-setting API, mount, drive-letter
assignment or unlock operation. The native call is behind the mockable private
`Invoke-RecoveryGptLayoutQuery` boundary.

The buffer grows from 64 KiB to at most 1 MiB only for native buffer-size errors.
Other failures, including access denial, propagate. The decoder rejects invalid
style/counts, missing GUIDs, duplicate numbers/identities, malformed UTF-16,
negative or overlapping geometry and bounds inconsistent with fresh discovery.
At most 4096 GPT entries are supported. A slot is omitted only when its type GUID
and all content-identifying fields are demonstrably empty. Unsupported entries
never become silently empty content. Numeric native hardware IDs remain valid
when explicitly and uniquely discovered; a disk number is never substituted.

Read access to a physical device can require elevation on a normal Windows host.
WinPE normally supplies the required privileges. The service never elevates,
falls back to inferred attributes or broadens its access after a failure. The
query itself does not require an offline source: it can inspect metadata of an
explicit disk read-only, while machine capture eligibility remains governed by
the separate offline source assessment.

`AuthorizesMutation=false` and `ContentVerified=false` are permanent scope flags
for this record. This is Windows-reported GPT reconstruction metadata, not a raw
sector backup, primary/backup GPT-header CRC audit, filesystem/content check,
recovery image or executable operation plan. No capture/restore executor or
technician TUI write action is enabled by this increment.

## Provenance and qualification

The interop declarations and decoder are project-authored GPL-3.0-or-later source.
No SDK headers, Microsoft code or proprietary binaries are bundled. ABI offsets
were checked against the locally installed Windows SDK 10.0.26100.0 declarations
and Microsoft's public API contracts:

- [IOCTL_DISK_GET_DRIVE_LAYOUT_EX](https://learn.microsoft.com/en-us/windows/win32/api/winioctl/ni-winioctl-ioctl_disk_get_drive_layout_ex)
- [DRIVE_LAYOUT_INFORMATION_EX](https://learn.microsoft.com/en-us/windows/win32/api/winioctl/ns-winioctl-drive_layout_information_ex)
- [DRIVE_LAYOUT_INFORMATION_GPT](https://learn.microsoft.com/en-us/windows/win32/api/winioctl/ns-winioctl-drive_layout_information_gpt)
- [PARTITION_INFORMATION_EX](https://learn.microsoft.com/en-us/windows/win32/api/winioctl/ns-winioctl-partition_information_ex)
- [PARTITION_INFORMATION_GPT](https://learn.microsoft.com/en-us/windows/win32/api/winioctl/ns-winioctl-partition_information_gpt)
- [CreateFile device access](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-createfilew)

Unit tests use synthetic binary buffers and mocked discovery/native calls.
Interop compilation is tested without opening any device. These tests do not
establish native-device integration or WinPE boot qualification. Native inspection
of marked disposable VM storage, followed by physical qualification later,
remains required. No new WIM/ISO is qualified by this source increment.

Source validation on 2026-10-28: the full PowerShell 7 suite passed 797 tests;
the affected GPT, command, machine-assessment and storage suites passed 153 tests
under Windows PowerShell 5.1, with zero failed tests or containers. The native
interop declarations compiled under both runtimes without opening a device.
Repository policy/link checks and PowerShell syntax validation also passed.

The [repository-bound preparation service](machine-capture-preparation.md) now
binds this metadata to fresh machine assessment and an explicitly selected
repository on a different discovered disk. Next: native disposable-VM
qualification, verified multi-partition capture and guarded reconstruction.
Existing Windows-volume images remain volume-only.
