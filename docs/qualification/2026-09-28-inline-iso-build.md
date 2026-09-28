# 2026-09-28 integrated ISO build and UEFI boot qualification

## Scope

This run qualified the new opt-in ISO output path built on Git commit
`ae55824` plus the documented working-tree changes that implement integrated
ISO assembly. It exercised the guarded Windows/ADK executor, atomic WIM and ISO
publication, independent WIM artifact verification, and direct ISO boot in the
fixed disposable Hyper-V qualification VM.

No physical disk or production VM was used. The Generation 2 VM
`WinPE-Qualification` retained its pre-provisioned disposable test disk at
SCSI 0:1 and qualification log disk at SCSI 0:2.

## Validation

- Windows PowerShell 5.1 / Pester 6.1.0: 453 passed, 0 failed, 0 skipped.
- All repository PowerShell source files parsed successfully.
- `git diff --check` reported no whitespace errors.
- The independent WIM artifact verifier returned `IsValid=true`.

## Candidate

- WIM: `dist/WinPE-Recovery-ae55824-inline-iso-v1.wim`
- WIM SHA-256: `25e542dda3ed7af0935449ba9f74cd63fe19d7d9366f96e2d8755e417a6cf47b`
- WIM size: 501,532,768 bytes
- ISO: `dist/WinPE-Recovery-ae55824-inline-iso-v1.iso`
- ISO SHA-256: `9d106dacf3b4e5af499619f881cdcf52a3f580e72e04d38def26e21c4fb5746e`
- ISO size: 559,888,384 bytes
- ADK/profile: amd64, ADK `10.1.26100.2454`, WinPE `10.0.26100`, en-US

Generated WIM/ISO files remain ignored local build artifacts and are not part
of the repository.

## Build result

The public `Invoke-RecoveryBuild.ps1` entry point was invoked with
`-IncludeIso`, an explicit output ISO, and `-ConfirmBuild`. The executor:

1. repeated the pinned ADK and package preflight;
2. created and serviced only the isolated staged WIM;
3. staged ADK media and candidate-specific EFI boot files while mounted;
4. committed and independently hashed the staged WIM;
5. generated the ISO with the resolved local `MakeWinPEMedia.cmd`;
6. atomically published both requested outputs; and
7. removed its marked workspace while leaving the source WIM unchanged.

The independent artifact verifier passed the published WIM, provenance,
checksum, source hash, profile, payload, package baseline, and image index.

## Boot result

The qualification broker attached the new ISO, selected DVD-first firmware
boot, and started the fixed VM from DVD. The recovery TUI reached
`Home / Platform Status` with status `Succeeded`, wired networking, a trusted
SNTP sample, and the expected PowerShell, Storage, Networking, and Driver
Loading modules initialized.

The retained console screenshot is
`outputs/winpe-inline-iso-console.png` in the associated Codex task workspace.
After capture, the broker powered the VM off. A final disk query confirmed the
disposable test disk at SCSI 0:1 and the qualification log disk at SCSI 0:2.

This establishes one exact-candidate integrated ISO build and disposable UEFI
boot result. It does not establish representative physical-hardware support,
signed release readiness, or qualification of destructive recovery workflows.
