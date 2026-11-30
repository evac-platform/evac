# Project context

This is the canonical summary of EVAC's purpose, current state and priorities.
EVAC's environments are **Scout** (WinPE) and planned **Ranger** (Tiny11-based
full Windows, formerly Voyager). **Prime / Prime TUI** is the recovery engine
and current interface. Ranger implementation has not started.

Status reconciled 2026-11-30: the rename is complete; the last verified media is
`EVAC-Scout-1.1.0-20261128.iso` (artifact and VM boot checked, server copy
hash-verified). The operator confirms successful Maximum-compression capture
and restore, reports Wi-Fi still failing, and is testing VHDX capture. The 1.1.1
offline-option attempt reached verification, but its folder remains `.partial`
without completion evidence. The operator reports passing structural checks
on another computer and subsequently confirms successful Hyper-V boot of that
capture. Full source-byte comparison, source restoration and publication remain
unconfirmed. Laptop power loss during verification is suspected, not established;
the operator plans to repeat capture with the new logging build.
Exact build and restored-Windows boot
were not supplied for the Maximum-compression test. See the
[operator update](qualification/2026-11-29-operator-status.md) and
[current roadmap](roadmap.md).

Latest experimental build is `EVAC-Scout-1.1.2.iso` on `feature/vhdx`: the VHDX
capture menu has one mode (offline used space, Windows NTFS disks), saved
browser profiles create their `EvacBrowser` folder on demand, and the full unit
suite and 18 artifact checks passed. See the
[1.1.2 test-media record](qualification/2026-11-30-scout-1.1.2.md). The earlier
1.1.1.2 build added `EvacEvidence` grouping; see its
[record](qualification/2026-11-30-evidence-folder-layout.md) and
[storage layout](evidence-storage.md).
The ISO copy in the server's `EVAC Test Builds` folder is hash-verified. The VM
menu was observed, but optical-source qualification remains incomplete. Ventoy
was disconnected; no USB delivery or old-folder migration is pending.
The destination-local journal, early read-back result and source-restoration
record added in 1.1.1.1 remain. Native capture on these newer builds awaits retest.
The prior capture's missing results cannot be reconstructed by this fix.

The 1.0 release focuses on offline Windows-volume WIM capture and restore. The user
reports successful physical whole-disk rebuild, restore of an uncompressed image,
Windows boot and sign-in. The preceding r3 ISO passed
artifact and VM boot checks plus native disposable RAW-disk layout verification.
See the [1.0 release notes](releases/v1.0.0.md) for scope and evidence boundaries.

The foundation survey below was recorded on 2026-10-28 against `14a444f`.
Its earlier pending physical Windows-boot statements are superseded by the
November 25 operator report, not by newly supplied analytics or a build-identity
audit. Other workflow limitations remain in effect. Historical investigations
remain in dated qualification documents without changing their recorded results.

## Purpose and boundaries

An open-source, portable Windows PE environment for native WIM imaging, recovery,
deployment, diagnostics, repair, networking, driver loading and future technician
tools. WIM is the primary artifact; bootable ISO generation is implemented and
opt-in. Generated media and Microsoft/OEM inputs are never committed.

Bootstrap, launcher, shared runtime capabilities, providers, plugins and build
tooling have independent ownership. The console TUI and CLI use shared commands;
runtime code does not import build tooling. Windows PowerShell 5.1 remains the
runtime baseline. The console launcher does not introduce a GUI framework.

## Status vocabulary

- **Implemented:** present in source with automated coverage; this alone makes
  no native-integration, boot or hardware claim.
- **Planned:** a non-executing plan or accepted design exists, but execution is
  unavailable in the stated surface.
- **Experimental:** available for bounded evaluation without a support claim.
- **Future:** not implemented or not part of a qualified surface.

Qualification is always tied to exact artifacts, environments and retained
evidence. Artifact checks, WinPE boot, structural verification and restored
Windows boot are different results.

## Implemented foundation

- Modular PowerShell runtime, configuration, redacted logging, fresh storage and
  Windows-installation discovery, networking, diagnostics, driver inventory and
  confirmed INF loading/network recovery.
- Provider-neutral imaging, native DISM inspection/capture/apply, immutable plans,
  content-bound confirmation, stable-identity revalidation and checkpoint journals.
- Image Set catalogs, explicit repository identities, staged verification,
  evidence, publication, recoverable trash and restoration.
- Pinned AMD64/en-US ADK `10.1.26100.2454` build profile with mandatory WMI,
  NetFX, Scripting, PowerShell, DismCmdlets, StorageWMI and language packages.
  Staged assembly, provenance, checksums and opt-in ISO generation are implemented.
- Separate allowlisted SYSTEM brokers for host DISM operations and the fixed
  Hyper-V qualification VM; neither is a runtime dependency inside WinPE.
- Mocked Pester tests, Linux-safe policy/syntax checks, marked Windows integration
  harnesses, embedded WinPE runtime self-tests and qualification comparison.
- Console TUI inventory, capture, deployment, restore, time controls, analytics,
  diagnostic shells, boot diagnosis/repair planning and standalone layout planning.
  CLI fallback remains available with `-NoTui` or on TUI initialization failure.

## Current technician workflows

Repository selectors search connected partitions on entry for known repository
marker locations. S-to-search is retired. Discovery never recursively crawls,
mounts, unlocks or creates storage. Numbered selection remains explicit even for
one result; manual paths and cancellation remain available. Fresh repository
identity and stable disk/partition bindings are validated before operations.

Capture and Boot Repair use fresh numbered offline Windows-installation
discovery. The running recovery environment is ineligible; inaccessible/locked
volumes are not claimed to contain confirmed installations. Boot Repair also
requires an explicit eligible EFI partition on the selected disk.

Capture collects the source, repository, image name and compression priority
(Speed by default), presents one complete mutation review and accepts one Y/N
approval. Capture, read-only verification, evidence writes and publication then
run automatically, with publication gated on verification and evidence success.
Service challenges remain content-bound internally. Failures preserve staging
and native diagnostics; no automatic retry is performed.

Restore Windows Volume is a separate `WindowsVolumeCapture` workflow. It offers:

1. An existing empty prepared NTFS Windows target and accessible FAT32 EFI
   partition on a GPT/UEFI disk; no erase or format.
2. Replacement of one explicitly selected Windows partition; format that
   partition and preserve other partitions.
3. Whole-disk wipe and EFI 260 MiB/MSR 16 MiB/Windows reconstruction, using the
   existing guarded layout executor.

Options 2 and 3 inspect/hash the image and check expanded capacity before erase.
Candidate discovery explains exclusions and never selects a target. One review
lists every planned mutation and one affirmative confirmation approves preparation
and restore. Services revalidate source and stable target identities; drive
letters are assigned through checked access-path commands. Apply, BCDBoot,
evidence and offline verification follow, with logs/journals retained outside
published images. Inherited evidence from an earlier restore is preserved before
new evidence is written, including unreadable files. Failure after erase reports
the changed target and directs inspection before retry.

Generalized Deployment remains separate and rejects WindowsVolumeCapture images.
Its TUI can execute guarded empty-target deployment with its own exact
confirmation and structural verification. Boot Repair and the standalone
Bare-Metal Layout page remain planning-only; their shared service executors and
marked harnesses exist. Restore's approved wipe mode is the TUI path that uses
the layout executor. No workflow may infer a target from drive letters or order.

Automatic network UTC sync, offline-Windows timezone selection and the Eastern
default are implemented. Network-derived timezone fallback when no unambiguous
offline Windows installation exists was added October 14; its distinct behavior
needs retained qualification evidence. TUI/storage startup optimizations and
read-only-page load-time reporting are also in current source.

## Current qualification

- **Physical capture:** Framework/Ventoy Windows-Test2 capture published and
  Available; verification Passed, full 22,861,691,145-byte WIM checksum matched,
  and 48 runtime checks passed. Scope is the Windows NTFS volume only.
- **Prepared restore:** CaptureRestore-20261012-r2 passed 18 artifact checks,
  native UEFI WinPE boot, image apply, BCDBoot and structural/BCD verification
  using a synthetic WinPE source on a fresh disposable VM target.
- **Latest candidate:** OverwriteRestore-20261020-r3, built from clean `12dd4fd`,
  passed 18 artifact checks and native VM tests of both overwrite modes. Canary
  recovery, boot-file presence and offline verification passed; replacement
  preserved EFI/MSR identities. The record reports 707 tests passing on both
  PowerShell 7 and Windows PowerShell 5.1.
- **Release limit:** no recorded successful boot of a restored genuine Windows
  installation. `BootTested` remains false for these fixture restores. Physical
  overwrite qualification, broader hardware coverage and full-machine recovery
  are outstanding. Genuine generalized deployment and standalone boot repair
  also need their own native/boot qualification.
- **Source validation:** `14a444f` enables manual CI; its safe repository checks
  passed. CI does not perform ADK assembly or disk/boot qualification.

See [physical capture](qualification/2026-10-11-physical-capture.md),
[CaptureReady](qualification/2026-10-11-capture-ready.md),
[prepared restore](qualification/2026-10-12-capture-restore.md),
[rehearsal](qualification/2026-10-20-vm-capture-restore-rehearsal.md), and
[overwrite restore](qualification/2026-10-20-restore-overwrite-vm.md).

## Next work and retention

Full-machine development began 2026-10-28 with the read-only
`machine.capture.assess` shared command, a source assessment schema and tests.
It accounts for every partition on an explicitly selected GPT Windows disk,
records EFI/MSR/Windows/WinRE content requirements and reports unsupported or
inaccessible content. It creates no backup and offers no mutation executor.
Native GPT metadata, repository binding, multi-partition capture/verification,
publication and guarded recovery remain to implement. Physical testing is
deferred by the user; see [full-machine recovery](machine-recovery.md).

The subsequent `storage.gpt-layout` command reads Windows-reported GPT disk and
partition GUIDs, usable bounds, Unicode names and complete 64-bit attributes.
It binds discovery before/after the read-only native query and fingerprints the
record. `machine.capture.prepare` now binds that metadata and fresh source
assessment to an explicit repository UUID/root/disk/partition, with aggregate
capacity and before/after marker/discovery checks. It creates no staging or
capture approval. Native VM qualification and confirmed multi-payload capture
remain pending; see [capture preparation](machine-capture-preparation.md).

The next gate is restore of a genuine Windows capture to explicitly selected
disposable storage, successful Windows boot and expected installation identity,
then physical qualification of both overwrite modes. The Windows-Test2 VM
rehearsal was constrained by host capacity; its WinPE replacement fixture cannot
prove this gate. Full-machine EFI/MSR/WinRE recovery, broader hardware/encryption
coverage and explicit interrupted-operation resume policy follow.

Test only the latest build. After replacement artifact and boot qualification,
keep the current build and exactly one previous fallback. Locally retain WIM/ISO
and checksum/provenance sidecars under ignored `dist/`; deliver only ISO files to
Desktop and Ventoy, hash-checking each against `dist/`. Verify USB identity and
replacement hash before cleaning older builds. Preserve recovery images,
analytics, qualification records, failed staging and other rescue tools.
At survey time latest/fallback files are present locally and on Desktop; latest
Ventoy delivery/cleanup is not established by the retained record. Do not infer
fresh checksum verification from file presence.

## Engineering and safety constraints

- Keep runtime/build/plugin boundaries and Windows PowerShell 5.1 compatibility.
- Require explicit stable targets, complete mutation review and affirmative
  confirmation immediately before destructive work. Discovery/planning are
  read-only and never silently select Disk 0 or derive targets from heuristics.
- Mock storage mutations in unit tests; real disk/boot tests require marked,
  disposable, isolated infrastructure. Passing Linux CI does not replace Windows
  5.1 native-binding and strict-mode tests.
- Do not log credentials, recovery keys, secrets or unnecessary personal data.
- Do not add/fetch proprietary Windows/ADK/OEM binaries or generated media.
  Project contributions are GPL-3.0-or-later; dependencies require provenance and rights
  review. A public plugin API remains undecided.

The [architecture](architecture.md), [safety](safety.md), [build](build.md),
[restore contract](volume-restore.md), [qualification guide](testing-and-qualification.md)
and [roadmap](roadmap.md) provide detailed contracts. Repository instructions and
accepted architecture decisions remain authoritative.
