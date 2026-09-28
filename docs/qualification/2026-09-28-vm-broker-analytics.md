# 2026-09-28 qualification VM analytics run

## Scope

This run qualified the current dirty working tree at Git commit
`95acbce260a5e6ad085e30099eedf029eb5aebbf`. It specifically exercised:

- the fixed-VM Hyper-V qualification broker;
- explicit UTC construction for the SNTP/NTP epoch;
- analytics destination discovery on a non-system Hyper-V SCSI disk; and
- drive-letter preference when a partition also exposes a volume-GUID path.

No physical disk or production VM was used. The fixed Generation 2 VM
`WinPE-Qualification` contained its pre-provisioned test disk at SCSI 0:1 and
qualification log disk at SCSI 0:2.

## Pre-boot validation

- Windows PowerShell 5.1 / Pester 6.1.0: 451 passed, 0 failed, 0 skipped.
- All repository PowerShell source files parsed successfully.
- The guarded build dry run resolved the ADK 26100 base WIM and all twelve
  required neutral/language optional-component packages.
- The independent artifact verifier passed every required WIM, provenance,
  checksum, source-hash, build-profile, payload-hash, package-baseline, and
  image-index check.

## Candidate

- WIM: `dist/WinPE-Recovery-95acbce-qualification-20260928.wim`
- WIM SHA-256: `1f068fab5be4a457383a9a236df72748bf29c411dd26fd12bbca93f113b088ba`
- ISO: `dist/WinPE-Recovery-95acbce-qualification-20260928.iso`
- ISO SHA-256: `1efa89ae66ab37ebe1d962db35cd22d247998611125a6799a79b983962877a7d`
- ISO size: 559,886,336 bytes
- ADK/profile: amd64, ADK `10.1.26100.2454`, WinPE `10.0.26100`, en-US

Generated WIM/ISO files remain ignored local build artifacts and are not part
of the repository.

## Runtime result

The broker attached the candidate ISO, selected DVD-first firmware boot, and
started the VM from DVD. The TUI reached `Home / Platform Status` with wired
networking and all required modules initialized. The runtime reported a trusted
SNTP sample while retaining Pacific Standard Time with a UTC-08:00 offset.

The `Dump Analytics` workflow discovered both non-system SCSI destinations.
The operator explicitly selected the fixed log disk, exposed in this boot as
`D:\`. The operation succeeded and wrote:

- `D:\RecoveryAnalytics\discovery-qualification-20260928T161323Z.json`
- `D:\RecoveryAnalytics\discovery-qualification-20260928T161323Z.txt`
- `D:\RecoveryAnalytics\recovery-analytics-20260928T161324396Z.json`
- `D:\RecoveryAnalytics\recovery-analytics-20260928T161324396Z.txt`

The discovery JSON reports `QualificationPassed=true`,
`PreflightPassed=true`, `DiscoveryPassed=true`, `Passed=true`, and zero errors.
The runtime identity reports Windows PowerShell `5.1.26100.1`, WinPE, amd64,
profile `winpe-recovery-amd64-26100`, and the expected Git commit.

After the run, the broker powered the VM off, temporarily detached and mounted
the log VHDX read-only, exported the bounded evidence set, dismounted it, and
restored it at SCSI 0:2. A final broker query confirmed that the VM was off and
the log disk was attached at the fixed slot.
