# Capture evidence and publication TUI qualification — October 6, 2026

The Capture TUI now offers separately confirmed recording of verification evidence and publication after a successful staged capture and read-only verification. `R` starts evidence review; `P` starts publication review only after evidence is recorded. Each displays all planned mutations and requires the exact case-sensitive content-bound phrase. Declining either preserves unpublished staging. Errors stop the sequence without automatic retry. Plans and challenges stay local to the interaction; shared services perform validation and mutation.

## Candidate

- Base commit: 5a34648866eccd8448ef2e00d72ea6a70d1aca84, with uncommitted changes recorded in provenance.
- WIM: WinPE-Recovery-CapturePublish-20261006.wim
- WIM SHA-256: f31cbf890eb2ff50a3499d83ad3dd694d3bfbb59288bdb79808aea936b411d24
- Standard ISO: WinPE-Recovery-CapturePublish-20261006.iso
- ISO SHA-256: 1a61c65a1b689b84dbea6e41d66eb529b14432447f2bfbe1a9cbeafd2fd8d850
- Build plan: c18d840f-a45a-4ee2-96a3-635fa08037b7
- Profile: winpe-recovery-amd64-26100 v1.0.0, AMD64, en-US, installed ADK 10.1.26100.2454.

The source ADK WIM was unchanged, the marked build workspace was removed, and previous candidates were preserved. Deliverable copies were verified against their original hashes. The standard ISO contains no qualification fixture script.

## Validation

- Windows PowerShell 5.1: all 515 unit tests passed, including 66 focused TUI tests.
- Source snapshot: repository policy and PowerShell syntax checks passed. Final repository syntax validation and git diff whitespace checks passed.
- Independent artifact verification: all 18 checks passed.
- The standard ISO booted separately; all 48 embedded runtime checks, preflight, and discovery passed. Analytics export completed successfully and all five collected commands returned Succeeded.
- The VM was left Off with both disposable disks attached, the log disk restored at SCSI 0:2, and the normal ISO selected.
- Disposable Hyper-V Generation 2 VM: 6 GiB assigned RAM, Secure Boot off, two explicitly identified disposable disks.
- Test ISO used the exact candidate WIM; test ISO SHA-256: a0e518b2a90f4768492c75b5105dd00c3912eade4a4a453d91cc61b38e68e675.
- A cancelled capture returned Cancelled and created no staging directory.
- The production TUI handler and shared command services completed native DISM capture, read-only verification, separately confirmed evidence persistence, atomic publication, and read-only catalog discovery.
- The published manifest has VerificationStatus Passed; the catalog shows the image as Available; atomic publication left no staged image directory.
- Captured synthetic WIM SHA-256: 516ce858bd68f9808ea99ebd2e3b99def22c9a11a36ff006a18bb8636ee0a789.
- Published ImageSetId: 96fecfed-b2cb-455f-8b43-63d38bcbefd3.

The test used D:\ as the source and a new marked C:\CapturePublishQualification-20261006\RecoveryImages repository. Source disk 60022480F327721DA88633673BB801AD and partition {2a3e5b2c-8ccb-491d-ac8d-802b4be3532b} were bound to destination disk 60022480620C979CAB51449D431984E5 and partition {a8b24596-d8d3-403f-8d8f-7a4ce0033f2c}. The temporary SYSTEM file held a synthetic fixture string, not a Windows registry hive, and was removed after the test. Published qualification content remains on the disposable test disk.

## Scope

This qualifies the bounded synthetic WinPE capture-to-publication path. Real offline Windows content will be tested separately by the user. Deployment, boot repair, and layout execution remain unavailable from the TUI. This is an uncommitted qualification candidate, not a signed release.
