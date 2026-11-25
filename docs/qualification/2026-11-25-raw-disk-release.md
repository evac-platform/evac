# RAW-disk restore fix release -- 2026-11-25

`WinPE-Recovery-20261125-r3` was built from clean source
`8960662b5d9c5860b5dbbae1a1d0a3de22e79264`, including fix `b84cc0f`.

The physical r2 test selected the cleaned laptop disk successfully, then failed
when native Clear-Disk rejected the already-uninitialized disk. The Storage
provider now inspects the explicitly selected disk and skips native clearing
only when it is RAW with zero reported partitions. GPT initialization and the
remaining reviewed layout mutations still execute. GPT/MBR disks retain native
clearing; ambiguous, inconsistent or unknown state stops. Native Clear-Disk
progress repaint is suppressed locally.

All 39 focused Windows PowerShell 5.1 provider, layout execution and restore
preparation tests passed, using mocked mutations. Source-only policy/link and
diff checks passed. All 18 artifact checks passed against the local ADK source
and build profile. The source WIM was unchanged and the completed build's marked
workspace was removed. The exact ISO reached the reorganized recovery menu in
the Generation 2 qualification VM with platform status Succeeded.

## Native RAW-disk regression

A new broker-owned dynamic VHDX, `raw-restore-regression-20261125-r3.vhdx`,
was created with capacity 2 GiB and attached at SCSI 0:6. Guest read-only discovery
identified it as Disk 5, RAW, zero partitions, at the corresponding LUN 6.
The test asserted that exact location, capacity, empty RAW state and non-boot,
non-system status before planning. Fresh runtime inventory required an explicit
safe stable identity. No existing guest disk was selected for mutation.

Using the exact r3 runtime, the real guarded GPT layout executor completed with
`SucceededWithWarnings` (the expected warning that no image was deployed).
Separate `Test-RecoveryGptDiskLayout` passed all six checks: stable identity,
GPT style, partition roles/order/sizes, partition type GUIDs, filesystems and
WinRE attributes. The resulting partition sizes were EFI 272629760 bytes,
MSR 16777216 bytes and Windows 1855979520 bytes. Guest UpdateBootInfo reported
`Ramdisk:OpticalDrive`, confirming ISO boot rather than the old VHDX fixture.

Screenshots and the bounded native test script remain under ignored `work/`:
`recovery-20261125-r3-native-discovery.png`,
`recovery-20261125-r3-native-layout.png`,
`recovery-20261125-r3-optical-source.png` and
`recovery-r3-native-layout.ps1`. Remote text entry did not reach the diagnostic
PowerShell console; the test was run through Command Prompt using the same
in-image modules. The VM was stopped and the new test disk detached afterward;
its marked VHDX is retained as qualification evidence.

| Artifact | SHA-256 |
| --- | --- |
| WIM | `f64c7bde56d7ec47c33c2399e70a9ef8c4858972bc57900d0558ead2b18ce20a` |
| ISO | `85a3800154f3a952fea454782131c35f94679e96026b5cc2dc48d5c90307d12b` |

Delivered to `\\TRUENAS\home-server\WinPE-Recovery-20261125-r3.iso` using
the verified Z: mapping. The copied SHA-256 matches the local ISO. Superseded
share ISOs were archived under `WinPE Recovery - Old Builds`. Local r2 remains
the immediately preceding fallback and older r1 artifacts were removed.
Subsequently, on explicit request, r3 was copied to
`E:\WinPE\WinPE-Recovery-20261125-r3.iso` on the identified SanDisk Ventoy USB
and its SHA-256 verified. USB r2 remains the fallback and r1 was removed.

## Physical restore and Windows boot -- user report

After r3 USB delivery, the user reported that the image captured with no
compression restored over the laptop's empty Windows partition and Windows
booted successfully. The user subsequently confirmed being signed into Windows
after this uncompressed-image restore. The user then clarified that the successful
attempt used whole-disk rebuild on the physical laptop: the platform prepared
the disk layout, restored Windows and the user signed in. The empty Windows
partition was the result of that preparation, not a separately prepared target.
This records a successful physical whole-disk rebuild, restore and boot test
as reported by the operator. No new analytics, image identifier or explicit
booted-build identity accompanied the report, so those details have not been
independently verified. Earlier context identifies the test laptop as Framework.

This result covers whole-disk rebuild with the uncompressed image. It does
not establish compressed-image restore or the separate missing-EFI creation/shrink
branch for preserving an existing Windows target. The disposable
RAW-to-GPT layout result above remains separately evidenced.

## Physical browser test -- user report

On November 25, after the restore-and-boot report, the user also reported that
the browser was properly tested and works. This records successful browser use
in the ongoing physical laptop test sequence. No specific sites, download cases,
browser version or exact booted-build identity were supplied, so those scenarios
are not individually claimed as qualified.

The operator plans Maximum-compression capture/restore next; no result for that
test has been reported yet.
