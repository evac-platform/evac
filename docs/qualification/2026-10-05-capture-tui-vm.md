# Guarded Capture TUI build and qualification — October 5, 2026

## Feature

Capture preserves plan-only use by default. Entering E after the simulation opens complete mutation review and exact content-bound confirmation. Blank or mismatched confirmation cancels without execution. Successful guarded capture runs separate read-only staged WIM verification. The result displays preserved staging and explicitly distinguishes verification from evidence persistence and publication. Publication, deployment, boot repair, and layout execution remain separate from this interaction.

No plan or challenge is retained in TUI state. Native capture, fresh source/destination binding, and plan fingerprint enforcement remain owned by the existing shared command/service layer.

## Candidate

- Base commit: 5a34648866eccd8448ef2e00d72ea6a70d1aca84 plus the eight tracked edits and new test file recorded in provenance. This is an uncommitted qualification candidate.
- WIM: WinPE-Recovery-CaptureTui-20261005.wim
- WIM SHA-256: bd9c0a4dbb8a71b1944cb23f12f5f2acb6cf2bfb49001d8c58f999edcf01219c
- Standard ISO: WinPE-Recovery-CaptureTui-20261005.iso
- ISO SHA-256: 16737b70d323277b9f62c2dad635b95daeff140740b1c0e997f3f98e44eb0001
- Build plan: e70a2391-2b0c-40ff-a232-e943b87ff3ab
- Profile: winpe-recovery-amd64-26100 v1.0.0, AMD64, en-US, ADK 10.1.26100.2454

The source ADK WIM was unchanged and the marked build workspace was removed. Existing candidates were preserved.

## Validation

- Focused Pester suite: 52 passed, 0 failed.
- Complete Windows PowerShell 5.1 / Pester 6.1.0 suite: 501 passed, 0 failed, 0 skipped.
- PowerShell syntax and git diff whitespace checks passed.
- Repository policy/link checks passed on an isolated source snapshot. Running the checker in the full local checkout encountered pre-existing ignored provenance files without final newlines; those generated artifacts were excluded from the source snapshot.
- Independent artifact verifier: all 18 checks passed.

## WinPE execution test

The fixed disposable Generation 2 VM WinPE-Qualification used 6 GiB and Secure Boot disabled. A separate qualification ISO contained the exact verified WIM plus a technician-authored test script. The standard output ISO was not modified.

The script bound the pre-provisioned log partition on disk identity 60022480F327721DA88633673BB801AD, partition {2a3e5b2c-8ccb-491d-ac8d-802b4be3532b}, as the explicit source. Its size was 5,350,883,328 bytes. The pre-provisioned test partition on disk identity 60022480620C979CAB51449D431984E5, partition {a8b24596-d8d3-403f-8d8f-7a4ce0033f2c}, held a new marked repository at C:\CaptureTuiQualification-20261005-v3\RecoveryImages.

Temporary synthetic SYSTEM-hive content made the source a bounded capture fixture; it was not a real Windows installation. Fixed identities and native access paths were revalidated before setup. No partition, format, or boot mutation was performed.

The test drove the production TUI handler through scripted answers, without mocking capture or verification:

1. A mismatched phrase returned Cancelled and created no .staging directory.
2. A fresh plan plus the exact displayed phrase ran native DISM capture through capture.execute.
3. capture.verify passed its separate read-only checks.
4. The result reported SucceededWithWarnings and correctly stated that verification evidence was not recorded and the Image Set was not published.

Captured test WIM: C:\CaptureTuiQualification-20261005-v3\RecoveryImages\.staging\33a9a575-bafe-4db5-b113-963faeb8cd32\images\windows.wim
Captured WIM SHA-256: cf4bdd5a4c83a27bae6f9e54de049336c2f5a352b247d83e277493020c30049f

Temporary synthetic source files were removed by the test; owned staging remains for inspection. Earlier failed test-setup attempts left empty marked repositories on the disposable test disk. The successful run's evidence is recovery-analytics-capture-tui-20261005.json and its console log.

## Standard ISO boot

The unmodified standard ISO then booted directly to Home / Platform Status with Succeeded, wired Internet connectivity, and trusted network time. All 48 embedded runtime checks passed; preflight and discovery passed with zero errors. Dump Analytics succeeded, and all five collected inventory/status commands succeeded.

Evidence: capture-standard-home.png, capture-standard-analytics.png, discovery-qualification-20261005T180631Z.json, and recovery-analytics-20261005T180632532Z.json.

## Final state and limits

The VM is off, with its test disk at SCSI 0:1 and log disk restored at SCSI 0:2. The standard ISO remains attached. Evidence export mounted only the log VHDX read-only and restored the attachment.

This qualifies the new TUI flow, exact confirmation cancellation, native synthetic capture, and read-only verification in one disposable WinPE VM. Real offline Windows content, publication from the TUI, Secure Boot, physical hardware, and other destructive workflows are not qualified by this run.
