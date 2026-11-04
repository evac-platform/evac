# Whole-disk VHDX capture candidate -- 2026-11-04

Requested for offline migration of the Windows Server 2022 Pathfinder instance.
No real server or physical source disk was captured or modified.

## Implementation and automated checks

- Source implementation: `c48251c`; additional WinPE package build guard:
  `98fe803`. Native interop compiles under Windows PowerShell 5.1 and PowerShell 7.
- PowerShell 7 full run: 930 passed, zero failed; the subsequently added build
  baseline regression also passed (931 total checked). Windows PowerShell 5.1
  full run: 931 passed, zero failed. New whole-disk behavior has 20 mocked tests,
  plus TUI/command and BitLocker-provider tests. No unit test mutates storage.
- Source-only repository/link policy, PowerShell syntax and diff checks passed.
- [GitHub safe checks for 98fe803](https://github.com/conoaks/winpe-recovery-platform/actions/runs/41910593602)
  passed. CI does not assemble or boot WinPE.

## Built artifact

The initial artifact below is being replaced with a rebuild of the same
unqualified candidate to include native-job startup cleanup and FAT-data
encryption guards. Final hashes/source identity will be recorded after rebuild.

Candidate: `WinPE-Recovery-VHDX-20261104-r1`, clean source `98fe803`.
The build used the locally installed ADK and 14 base/language CABs, including
WinPE-SecureStartup, with the existing prepared Chromium and WLAN bundles.
The input WIM remained unchanged; the marked build workspace was removed.

| Artifact | SHA-256 |
| --- | --- |
| WIM | `deb8beff7a0022c23e48a5407e36100a10946c8bac34ce595b3e1504247c6828` |
| ISO | `29b9e40e13935b95cf443cf184d72e6e1496b7b827aaad0bb1db8b99df014e55` |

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
An earlier diagnostic ISO used the exact candidate WIM plus the qualification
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
