# Whole-disk VHDX capture candidate -- 2026-11-04

Requested for offline migration of the Windows Server 2022 Pathfinder instance.
No real server or physical source disk was captured or modified.

## Implementation and automated checks

- Initial r1 runtime source: `38530ba`, including native-job startup cleanup,
  FAT-data encryption checks and exact-volume BitLocker assessment. Native
  interop compiles under Windows PowerShell 5.1 and PowerShell 7.
- PowerShell 7 full run: 930 passed, zero failed; the subsequently added build
  baseline regression also passed (931 total checked). Windows PowerShell 5.1
  full run: 931 passed, zero failed before hardening. The latest focused run
  passed 28 tests (21 whole-disk, 3 BitLocker-provider and 4 TUI); the revised
  build-validator suite passed all 30 tests. No unit test mutates storage.
- Source-only repository/link policy, PowerShell syntax and diff checks passed.
- [GitHub safe checks for 38530ba](https://github.com/conoaks/winpe-recovery-platform/actions/runs/41915868123)
  passed. CI does not assemble or boot WinPE.

## r5 used-space capture

The initial r4 capture failed on a physical-disk read near the final sectors.
Its partial image and failure record remain on the fixture destination. A RAM
patch confirmed that disabling managed read-ahead corrected the failure.

The exact `WinPE-Recovery-VHDX-20261106-r5` ISO from clean `ec7a563` passed
18 artifact checks and booted the disposable VM. Option 18 Used space published
operation `d3f817a6-a0fb-4d01-a4c4-58186c6b61fd` from a four-partition GPT
fixture. The image occupied 367001600 bytes (350 MiB). Read-back verified all
536870912 logical bytes against the preserved source bytes and omitted zeros.
The manifest passed schema validation and reported restored source flags.
All 100 focused Windows PowerShell 5.1 tests and source CI passed.

The broker exported the manifest to
`C:\ProgramData\CodexQualificationVM\ExportedLogs\90872c34-06db-4dfa-85a1-6f89330a252b`.
Manifest SHA-256 is
`502fc4b47d5b86880b08b00a5ede9aff7f0ecd71b40f010d2d80d2b746003dfd`.

| Artifact | SHA-256 |
| --- | --- |
| WIM | `2166806cafae48216a07ed39beff522c6e0c2a74b99040178beb0dd4acf35208` |
| ISO | `ec8d596c759dffbb5767ccd3aed9c88e1b385e215dab532e906d38c944a3da34` |

The home-server ISO copy matched the build hash. r3 is the fallback because
r4 failed capture. Ventoy delivery is pending reconnection. Boot of a captured
Server 2022 disk and Pathfinder application checks remain pending.

## r3 large-disk planning fix

A physical r2 test reported an Int32 overflow in `Math.Max` while planning
capture of a roughly 500 GB disk. The regression reproduced the same
`5001078621`-byte reserve. Commit `11d286a` uses UInt64 operands and preserves
the greater-of-1-GiB-or-one-percent rule. All 26 VHDX tests passed in Windows
PowerShell 5.1 and GitHub checks passed.

`WinPE-Recovery-VHDX-20261105-r3` was assembled from clean `11d286a` and
passed all 18 artifact checks. The exact ISO booted to the recovery menu in
the disposable VM. The embedded module hash matched the fixed source, and
WinPE PowerShell returned the expected reserve for the reported value.
The Desktop ISO was moved to the user's home-server mount after the share copy
matched the build hash. The filename date was corrected to the build computer's
local date. The image hashes are unchanged. Physical r3 capture is pending.

| Artifact | SHA-256 |
| --- | --- |
| WIM | `ef57bfd3e3b38980b8aa42fa1b573a777dd1559296a8067f9c6010a7dde12335` |
| ISO | `0a40064033cc3d53b152f67f720b6009411389f6d5934aa0f599553ff759f0ec` |

## Corrected r2 artifact

`WinPE-Recovery-VHDX-20261104-r2` was built from clean
`6a0e25759474244e6c2fde21b4278793f7f25b19`. All 18 artifact checks pass;
the input WIM is unchanged and the marked assembly workspace was removed.
The exact ISO booted to the TUI, and option 18 displayed the explicit source and
destination selectors and complete review. Native capture through that TUI used
both marked fixtures and the existing log destination, with one Y. Operation
`4aa91627-41bc-478f-8c1a-fe5e35ec9cbc` reached full logical read-back on disk 1.
The host's C: then reached zero free bytes, and the VM entered `PausedCritical`
with `Disk(s) encountered critical IO errors`. It was stopped to release the
6144 MiB runtime allocation. This run did not establish successful publication
or source-flag restoration. Its `.partial` staging and captured files are preserved
on the log disk; the previously successful diagnostic capture is preserved too.

The November 5 retry from the same verified ISO succeeded through option 18.
Operation `dac4baee-482b-4b0f-9395-6b37839ade9a` published two VHDXs after
comparing all 805306368 logical bytes. Both source/image SHA-256 pairs matched.
The manifest reported `Verified` and `SourceFlagsRestored=true`. A fresh disk
query confirmed both fixtures were online and writable, matching the review.
The manifest passed schema validation and identified clean runtime `6a0e257`.
The VM was stopped after capturing the evidence.

The broker exported `discovery-qualification-vhdx-r2-capture-set.json` under
`C:\ProgramData\CodexQualificationVM\ExportedLogs\c6235d81-2033-4174-8835-68622783036d`.
Its SHA-256 is `f489b6bf59380b0d13e1ce63df590e5b725178a26d642a2c89439f3f037432f6`.
Captured OS boot and application verification remain pending for the real server.

| Artifact | SHA-256 |
| --- | --- |
| WIM | `196de20123311a60ecb23fa95b8cc182ca854be6d42f4d028a12e30a3f4d7382` |
| ISO | `51ee2db5c067df883baccb5f725459397ee14329c602fc491bdf2af6af389c87` |

## Initial r1 artifact

Candidate: `WinPE-Recovery-VHDX-20261104-r1`, clean source `38530ba`.
The build used the locally installed ADK and 14 base/language CABs, including
WinPE-SecureStartup, with the existing prepared Chromium and WLAN bundles.
The input WIM remained unchanged; the marked build workspace was removed.

| Artifact | SHA-256 |
| --- | --- |
| WIM | `dd2e983c05e606ec414ee325e56d76e950d0491b8be23a564a289f91d83693e6` |
| ISO | `7bde8496755bd253e796d565ea5822b9da279abcdd0115ae41def6d1be20eddf` |

All 18 artifact checks pass. Artifact validation was updated to accept declared
packages after the full ordered PowerShell baseline while still checking their
identities/hashes and rejecting missing baseline packages. No runtime payload
changed for that validator correction.

## Native qualification -- passed with corrected source

Storage cleanup by the user unblocked VM startup. The exact r1 ISO booted and
showed option 18; source selection opened and cancellation returned to the TUI.
Native testing then found two compatibility issues: treating WinRE content as a
running recovery environment, and requiring WMI encryptable-volume instances for
non-encryptable system/recovery partitions. Both were corrected, with 25 focused
PowerShell 5.1 tests passing and
[source CI passing](https://github.com/conoaks/winpe-recovery-platform/actions/runs/41939259605).

The diagnostic ISO used the unchanged r1 WIM plus corrected source matching
`6a0e257`. Its runner selected the fixture source IDs and existing log destination
by explicit stable identities, displayed the complete plan and affirmed capture.
The actual inbox VirtDisk clone, read-only attachment, full logical byte/SHA-256
comparison, detach, file hashing, restoration and publication all succeeded.
The file and unallocated-sector canaries were included in the full comparison.

| Source | Layout | Verified logical bytes | Logical SHA-256 |
| --- | --- | --- | --- |
| 512 MiB | GPT EFI/MSR/NTFS/WinRE | 536870912 | `916d588678ac238126032e307d801bf3f577fb7c3820cabcb3919cb1bf7d7da5` |
| 256 MiB | Active MBR NTFS | 268435456 | `3fd133904687926a0879c38bcdd20e156606560927728fc2dd05f3e05cab9e8b` |

Both source and image logical hashes matched. Publication operation
`c07ddc97-2f8c-435b-a423-c862a553e7c9` returned `Succeeded`, with two VHDXs and
`SourceFlagsRestored=true`. A separate fresh Get-Disk view confirmed both sources
online and writable, matching their original flags. `BootTested` and
`ApplicationTested` remain false for the captured synthetic disks. PowerShell 7
`Test-Json` validated the published metadata against
`schemas/vhdx-capture-set.schema.json` successfully.

Evidence was exported read-only through the VM broker to
`C:\ProgramData\CodexQualificationVM\ExportedLogs\b8df1cb8-b96d-4b46-b394-e4aa7267ff0b`.
The native report SHA-256 is
`7ec629537acd5c0fdcd08ebc0525b71df34e9f0efe75e1e45fc3190cc70596e7`;
the capture-set metadata SHA-256 is
`bcd782121f2e4764306e3daaeb348f3e04f1c2185fa982e635dde14e1c1303ed`.
Tested module SHA-256:
`a596c7355bc4d93a1658cdc4bf2032bf8d343522db5d2e5c86b4407dfcd81691`;
tested C# SHA-256:
`214d8a13249803dcd7d88dbaba3da770516bfcc351aa1abba92b09193ba70e2a`.

The corrected release candidate r2 includes these exact tested source files.
Its artifact verification, exact-ISO boot, native TUI workflow and delivery are
recorded separately above.

## Initial blocked attempt and fixture identities

The fixed disposable `WinPE-Qualification` VM was Off. New RAW fixture VHDXs
were created through the scoped SYSTEM broker and attached at explicit SCSI
locations. They were subsequently initialized by the marked qualification harness:

| Fixture | Capacity | Attachment |
| --- | --- | --- |
| `vhdx-p2v-gpt-20261104-r1.vhdx` | 512 MiB | SCSI 0:4 |
| `vhdx-p2v-mbr-20261104-r1.vhdx` | 256 MiB | SCSI 0:5 |

VM start failed with `0x80070070`: Hyper-V could not allocate its 6144 MiB
VMRS runtime file on C:. The release ISO was attached for the next attempt.
An earlier diagnostic ISO used the initial candidate WIM plus the qualification
script; it never booted. Automatic approval review blocked removal of its two
generated scratch copies with `blocked by policy`; manual removal was requested:

- `work/vhdx-native-qual-media-20261104-r1/media/sources/boot.wim`
- `work/WinPE-VhdxQualification-20261104-r1.iso`

At the initial blocked attempt no boot/clone success was claimed. The marked
[qualification harness](../../tests/qualification/Invoke-RecoveryVhdxCaptureQualification.ps1)
requires explicit source identities, separate destination identities, disposable
Hyper-V/WinPE infrastructure and affirmative fixture/capture switches. It will
create GPT EFI/MSR/NTFS/recovery and MBR/active-NTFS fixtures, seed file and
unallocated-sector canaries, then run production capture and full logical
comparison. Capture publication and source flag restoration must succeed before
recording native qualification.

The r2 ISO and immediately previous r1 ISO were copied to the Desktop, with each
copy's SHA-256 compared against `dist/`. Both match the tabled hashes; no checksum
sidecars were copied. Physical qualification remains with the user.
Automatic approval review again rejected obsolete `dist/` build deletion with
`blocked by policy`. No deletion occurred in that attempt. A read-only inventory of the original 22 obsolete
artifact/sidecar/Desktop paths is recorded locally in
`work/vhdx-retention-pending-20261104.json`. Manual cleanup should retain current
r2 and immediately previous r1, plus captures, analytics, qualification records
and other rescue tools. The r1 fallback predates the WinRE/system-partition fixes.
No removable/Ventoy volume was connected during discovery; USB delivery and
cleanup remain pending verified reconnection.
Actual Server 2022 VM boot, disk mappings, networking, activation and Pathfinder
health/data checks must follow native fixture qualification before cutover.
