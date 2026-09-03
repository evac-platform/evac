# Testing and qualification

Passing source tests does not establish that a generated WIM boots or that a
recovery workflow is safe. Release notes must state the exact levels completed.

## Level 1: source validation

Runs on Linux where practical: repository policy, prohibited-artifact checks,
PowerShell parsing, Pester with mocked host mutation, schema and contract tests,
planning/safety logic, bounded repository discovery, disposable catalog-state
classification, confirmed repository lifecycle behavior in disposable test
directories, and documentation links. This is the only level available in the
current environment.

## Level 2: Windows and ADK build

On a supported elevated Windows host with legitimate local ADK/WinPE inputs:
assemble the real WIM, validate every CAB before servicing, query the mounted
image for every installed mandatory package, validate offline PowerShell files,
exercise mount/unmount and
failure cleanup, inspect the final image, verify provenance/SHA-256, and check
for abandoned mounts. Never publish Microsoft-derived test artifacts.

## Level 3: VM boot and functional qualification

Boot the actual candidate WIM in a disposable UEFI VM. Run the embedded
`src/Qualification/Test-RecoveryPlatform.ps1` self-test to verify Windows
PowerShell startup/version, Storage and DISM modules/cmdlets, WMI/CIM queries,
and core platform-module imports. Also verify `wpeinit`, bootstrap,
context/command host, shell fallback, storage, networking, logging,
and recovery UI. Later imaging releases require a disposable capture, verify,
blank-disk restore, offline verify, and successful restored-Windows boot.

## Level 4: physical qualification

Exercise representative UEFI/GPT hardware, NVMe, SATA, USB repositories,
Ethernet, BitLocker, and different-size disks. Ventoy compatibility is claimed
only after that exact release WIM boots through Ventoy.

Real disk and boot tests require marked disposable isolated infrastructure.
Tests must never infer Disk 0 or a drive-letter target. Failures, environment,
qualification evidence, and unrun levels belong in release notes.
