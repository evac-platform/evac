# Whole-disk VHDX capture candidate -- 2026-11-04

Requested for offline migration of the Windows Server 2022 Pathfinder instance.
No real server or physical source disk was captured or modified.

## Implementation and automated checks

- Final runtime source: `38530ba`, including native-job startup cleanup,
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

## Built artifact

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

## Native qualification remains blocked

The fixed disposable `WinPE-Qualification` VM was Off. New RAW fixture VHDXs
were created through the scoped SYSTEM broker and attached at explicit SCSI
locations; neither was initialized:

| Fixture | Capacity | Attachment |
| --- | --- | --- |
| `vhdx-p2v-gpt-20261104-r1.vhdx` | 512 MiB | SCSI 0:4 |
| `vhdx-p2v-mbr-20261104-r1.vhdx` | 256 MiB | SCSI 0:5 |

VM start failed with `0x80070070`: Hyper-V could not allocate its 6144 MiB
VMRS runtime file on C:. The release ISO is now attached for the next attempt.
An earlier diagnostic ISO used the initial candidate WIM plus the qualification
script; it never booted. Automatic approval review blocked removal of its two
generated scratch copies with `blocked by policy`; manual removal was requested:

- `work/vhdx-native-qual-media-20261104-r1/media/sources/boot.wim`
- `work/WinPE-VhdxQualification-20261104-r1.iso`

No WinPE boot or native clone/read-back success is claimed. The marked
[qualification harness](../../tests/qualification/Invoke-RecoveryVhdxCaptureQualification.ps1)
requires explicit source identities, separate destination identities, disposable
Hyper-V/WinPE infrastructure and affirmative fixture/capture switches. It will
create GPT EFI/MSR/NTFS/recovery and MBR/active-NTFS fixtures, seed file and
unallocated-sector canaries, then run production capture and full logical
comparison. Capture publication and source flag restoration must succeed before
recording native qualification.

The candidate has not been delivered to Desktop/Ventoy or qualified physically.
Release retention cleanup remains pending the replacement's boot gate; older
releases, captures, analytics and qualification records were preserved.
Actual Server 2022 VM boot, disk mappings, networking, activation and Pathfinder
health/data checks must follow native fixture qualification before cutover.
