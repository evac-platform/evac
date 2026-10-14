# Guarded Deployment TUI build and qualification — October 6, 2026

Deployment now preserves plan-only use by default and offers an explicit E choice for execution review. Review shows the exact generalized image and index, repository and target stable identities, Windows/EFI roots, every mutation, and warnings. The exact content-bound target phrase is required before shared-service execution. The executor continues to require a prepared empty Windows root and never clears or formats it. Successful execution passes its returned plan to separate read-only structural verification. The result never equates structural verification with successful Windows boot.

Capture, evidence recording, and publication remain available. The common confirmation-review helper is shared between those operations and deployment. Plans and challenges remain local to the interaction. Failed execution stops without verification or automatic retry; cancellation after execution starts warns about possible partial target changes.

## Candidate and validation

- Base commit: 5a34648866eccd8448ef2e00d72ea6a70d1aca84 plus uncommitted source changes recorded in provenance.
- Build plan: e30e27c0-643a-483a-bcad-ca357676bf7c
- WIM: WinPE-Recovery-DeploymentTui-20261006.wim
- WIM SHA-256: 21fdb8b8fd18854d1048dd7bfead8cb4b862080915d4e3d1814a4bf6e1c3c5b1
- Standard ISO: WinPE-Recovery-DeploymentTui-20261006.iso
- ISO SHA-256: 3e03c18ad05b6f62f2810e5552d691eecd017517f4284b81d5c770c514418822
- All 528 unit tests passed under Windows PowerShell 5.1, including 79 focused TUI tests. Coverage includes the opt-in gate, exact plan/challenge binding, confirmation mismatches, execution failures, partial cancellation, missing verification plans, verification failures, and no Windows-boot claim.
- PowerShell syntax, source-only repository policy, and git diff whitespace checks passed. Cross-platform source checks ran on this Windows host; no separate Linux-host run is claimed.
- All 18 independent artifact checks passed. Deliverable copies matched their source hashes.
- The installed pinned AMD64 en-US ADK source WIM remained unchanged; the marked build workspace was removed. Prior candidates were preserved.
- A test ISO carrying the exact final WIM booted in the disposable Generation 2 VM with 6 GiB RAM and Secure Boot off. Test ISO SHA-256: 6b4b23a09952630ff3dbff4622142f0c31bc62fc976c6e0bbfb14f6d7d92bb6e.
- The standard ISO booted separately. All 48 runtime checks, preflight, and discovery passed. Analytics export succeeded and all five collected command results were Succeeded.
- Final VM state: Off, normal ISO selected, both disposable disks attached, log disk restored at SCSI 0:2.
- The production deployment handler and confirmation command cancelled blank, lowercase, and trailing-space phrases before execution. Synthetic review paths on both disposable disks remained absent.

## Qualification scope

The native test used an explicitly synthetic review-only plan, not a valid generalized deployment source or prepared EFI target. It deliberately cancelled before image application and BCDBoot. Native generalized-image application and subsequent Windows boot remain unqualified. The existing WindowsVolumeCapture fixture is correctly ineligible for deployment. Actual deployment requires an available verified GeneralizedDeployment Image Set.

Boot repair and layout execution remain unavailable from the TUI. This is an uncommitted qualification candidate, not a signed release.
