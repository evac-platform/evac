# Roadmap

## Current status - 2026-12-02

The [branch and PR snapshot](branches.md) distinguishes current GitHub branches,
merged work and retained local topics. Product-model documentation (#20) and
development-tool speedups (#21) are merged into `main`. The former VHDX stack
(#17-#19), this session's fix and roadmap notes are consolidated in
`feature/vhdx-restore` for one draft review. Production `main` is unchanged by
that consolidation. The speedups concern checks/tests, not runtime pages.

- Builder **1.2.6** is released with native startup without the initial PowerShell
  console and a quiet healthy-prerequisite header. Scout scripts remain 1.2.1.2.
  Installed upgrade/UI qualification and all 1,305 Windows tests passed. See the
  [Builder release](releases/builder-v1.2.6.md) and
  [qualification](qualification/2026-12-01-builder-native-launcher.md).

- Builder **1.2.4** and independent Scout scripts **1.2.1.2** were released.
  Legacy writable-data migration and the first live Apply/Later activation
  passed; all 164 applied files and protected ACLs were verified. The Windows
  suite passed 1,298 tests. These are Builder/script results, not new ISO boot
  evidence. See [Builder release](releases/builder-v1.2.4.md) and
  [qualification](qualification/builder-script-roots.md).
- The Scout source line is 1.2, selected after the owner's VHDX capture
  confirmation. The retained exact-media records below keep their original
  versions and limits. The Builder 1.2.6 release above addresses console-free startup.

- Latest qualification media: **Scout 1.2.2.1**, from local
  `fix/vhdx-restore-large-disk`, fixes the reported VHDX progress overflow.
  All 18 artifact checks, exact-ISO optical boot and native-counter progress
  checks passed; the home-server ISO copy was hash-verified. This is not a
  tagged public release or a completed physical Windows restore qualification.
  See [qualification and limits](qualification/2026-12-02-vhdx-progress-overflow.md).
  Scout 1.2.2 remains the preceding fallback with separate
  [synthetic write/read-back evidence](qualification/2026-12-01-vhdx-disk-restore-synthetic-vm.md).
  Earlier [1.1.2](qualification/2026-11-30-scout-1.1.2.md) and
  [evidence-folder](qualification/2026-11-30-evidence-folder-layout.md) records
  retain their original versions and qualification limits.
- Operator confirms successful Maximum-compression capture and restore.
  The exact build, restore mode and subsequent Windows boot were not supplied.
- Wi-Fi still fails on the operator's hardware.
- The owner confirms VHDX capture completed successfully; it was slow but worked
  correctly. **VHDX-to-physical-disk restore is the active development priority.**
  Generalized Windows capture/deployment is a separate, untested end-to-end
  workflow to qualify next. See the [current implementation and test plan](vhdx-restore-planning.md)
  and [owner report](qualification/2026-12-01-vhdx-capture-success.md).
  The older 1.1.1 `.partial` attempt remains historical evidence and does not
  override this later capture-success report.
- Historical checkpoints below describe their original builds. Their delivery,
  pending-test and priority statements do not override this current status.
  The server migration was completed separately; VHDX is now a general recovery
  workflow. USB delivery is only performed on explicit request; disconnected
  media does not create a pending delivery task.

## VHDX-to-disk restore -- initial feature implementation

The feature branch implements a guarded same-capacity/same-sector restore of one
verified EVAC VHDX capture to an explicitly selected disk, with full logical
read-back, source custody, review/Y confirmation and an offline destination.
Smaller/larger targets, resizing and raw host-Windows restores are refused.
The TUI and `evac rollout -Mode Vhdx` share the service. Mock/file tests are not
physical Windows boot qualification. A [synthetic WinPE VM restore](qualification/2026-12-01-vhdx-disk-restore-synthetic-vm.md)
passed complete 1 GiB overwrite/read-back and offline-state checks. A real Windows
capture/restore round trip, Windows boot and physical-hardware qualification remain
pending. The separate host-only fixed-fixture broker passed
upgrade/reinstall, unelevated access and SYSTEM reader qualification; clean first-time
installation remains unqualified.
The existing DISM broker is unchanged. See the [restore scope](vhdx-restore.md).

## Direct deployment from a reference VM VHDX -- future idea

Prepare and generalize Windows inside a reference VM, shut it down, copy its
existing standalone VHDX to a deployment drive, and use that disk image to image
other computers without a separate EVAC capture step. This is a future workflow
to investigate after the existing VHDX restore works reliably; no implementation
or successful cross-hardware deployment is claimed.

It would need a reviewed import/validation path for VM disks without an EVAC
capture manifest, source integrity and custody, explicit checkpoint/parent-chain
handling, supported capacity/sector rules, and UEFI/GPT, drivers and Windows
first-boot qualification. Generalization metadata alone must not count as proof
of successful Sysprep. See the
[future workflow and test gates](vhdx-restore-planning.md#future-option-deploy-an-existing-reference-vm-vhdx).

## Linux disk capture and restore -- future provider extension

Future idea recorded 2026-12-02: support capturing and restoring Linux disks
through additional imaging providers behind Prime's shared capability and
command boundaries. This is a reason to preserve the modular design: Linux
support should extend the recovery engine without coupling it to the existing
Windows imaging implementations. No Linux capture/restore provider is currently
implemented or qualified, and this work follows current restore reliability.

- Define the first supported disk layouts, filesystems, boot arrangements and
  encryption/volume-management cases. Detect and clearly refuse unsupported
  configurations; do not imply support for every Linux installation.
- Evaluate provider tools, dependencies, licensing and host requirements before
  choosing an implementation. Whether execution can use the existing host or
  needs a Linux recovery host remains an open design decision.
- Reuse explicit source/destination discovery, reviewed plans, target-bound
  confirmation, source protection, integrity checks, progress and failure
  evidence. Keep provider-specific behavior behind documented internal contracts.
- Qualify capture-to-restore round trips, complete data verification, boot and
  interruption/refusal behavior using disposable fixtures and then explicitly
  selected physical hardware.

This plans an internal provider extension, not a claim that a stable public
third-party imaging-provider SDK already exists. See the
[architecture boundaries](architecture.md).

## User-configurable Ranger VHDX builder -- planned

Goal: let each user build a portable Ranger VHDX from their own Windows source,
choose optional components to remove, and include drivers for the computers they
plan to use. These are roadmap requirements; implementation has not started.
This supersedes the earlier Tiny11-based description of Ranger.

### Requirements

- The user supplies their own official Windows ISO. EVAC distributes the builder,
  not Windows media or a prebuilt Windows image.
- EVAC implements its own Windows image trimmer using Microsoft DISM tools.
  Do not package Tiny11 scripts unless the exact source license or permission
  allows redistribution.
- Before modifying an image, inventory its Windows edition, release, apps,
  capabilities and optional features. Let the user select removals and record
  anything EVAC skips.
- Remove selected optional apps and features while preserving Windows Update,
  servicing, Defender, recovery, and core boot and device support. Use supported
  offline servicing operations for provisioned apps, capabilities and optional
  features; a removable item is not automatically safe for Ranger to remove.
  See Microsoft's [DISM app servicing](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/preinstall-apps-using-dism?view=windows-11),
  [capability servicing](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/dism-capabilities-package-servicing-command-line-options?view=windows-11)
  and [feature servicing](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/enable-or-disable-windows-features-using-dism?view=windows-11)
  documentation. Preservation must be validated on the generated image.
- Let the user select extracted, signed INF driver packages to stage in the
  image. Do not require one OEM's drivers or accept vendor `.exe` installers as
  INF packages.
- Include the same Chromium browser used in the EVAC WinPE image once its
  package and update method are confirmed for Ranger.
- Make Edge removal a separate, validated option. Preserve WebView2 Runtime,
  which is separate from the Edge browser. Validate Windows features that depend
  on Edge before enabling removal. See Microsoft's
  [WebView2 distribution guidance](https://learn.microsoft.com/en-us/microsoft-edge/webview2/concepts/distribution).
- Save a build report with the Windows source version, selected removals,
  included drivers and any skipped items.

### Capture and Prime hosting -- planned

Ranger runs the same Prime engine as Scout; see the
[product model](product-model.md). It will offer standard and pre-generalized
capture as Scout defines them, plus **automatic generalized capture**: Prime
copies the explicitly selected source into an isolated staged copy and runs
Sysprep `/generalize` only inside that copy, so the source is never booted,
modified or generalized. Verification gates publication and a failure preserves
the staged copy and the untouched source. None of this is designed in detail or
implemented; the boot method, schema representation and edge cases are open
decisions for an ADR.

### Validation target

Confirm that the generated VHDX boots, the included browser works, Windows Update
and Defender remain functional, recovery tools are present, and selected drivers
work on supported hardware, including the 13th Gen Intel Framework Laptop 13.
These are acceptance targets, not claims of existing hardware qualification.

Qualification is a set of separate gates, each with its own dated record (see
the [product model](product-model.md#qualification-gates-for-ranger)):
Hyper-V Generation 2 boot, native VHDX boot on disposable physical hardware,
persistence across shutdown and reboot, source preservation, explicit
destination validation by stable identity, and injected-failure validation.
Automatic generalized capture additionally requires proof that Sysprep touched
only the staged copy. None of these gates has been run for Ranger.

## EVAC naming and planned components

The EVAC rename is complete (see [rebrand progress](rebrand/PROGRESS.md)).
Prime is the shared, capability-driven recovery engine and its console
interface (Prime TUI); a Prime GUI is planned. Scout is the lightweight,
disposable WinPE host. **Ranger** is EVAC's planned custom trimmed full Windows
host, a persistent VHDX workstation delivered through Ventoy. Both hosts run
Prime; see the [product model](product-model.md). Implementation of Ranger has
not started; it is documented here only. The Ranger name replaces Voyager as of November 30, 2026.

> **Mode regression checks:** the local-only `.mrimg` fixture test is
> [`tests/integration/Prime.MacriumFixture.Tests.ps1`](../tests/integration/Prime.MacriumFixture.Tests.ps1).
> Point `EVAC_MRIMG_FIXTURE` at a small real image; it reads and fully verifies
> it read-only and confirms the file is unchanged. It is skipped when no fixture
> is named and never runs in CI. Run it before accepting outside contributions
> to Prime or the Macrium mode. It reads and verifies only; it does not restore.

The 1.1.0 source release adds MRIMG restore, quick disk clearing and terminal
polish to the existing WIM workflows; see the
[release scope and limits](releases/v1.1.0.md). The operator reports both MRIMG
restore paths successful and candidate r5 booted on the laptop. Versioned 1.1
media receives separate artifact/VM checks before delivery. Additional capabilities
below retain their documented qualification boundaries.

Next development priorities are guarded VHDX-to-physical-disk restore, genuine
generalized-image capture/deployment qualification, then Ranger's persistent
Windows VHDX workstation alongside WinPE. Shared recovery engines and provider contracts stay
independent of the disposable and persistent host builds. The earlier server-migration
priority below records its original motivation; the user completed that migration
by another method. Current planning treats VHDX as a general recovery workflow.

The local preview adds [Wipe Disk](disk-wipe.md) under Maintenance & Tools for
reviewed quick partition clearing before blank-disk restore tests. It is
independent of the existing DISM/WIM and MRIMG restore engines. It does not add
full zero-fill or SSD secure erase.

November 25 browser follow-up: the user reports successful proper testing of
the browser during the physical laptop sequence. Specific sites, downloads and
build identity were not supplied. This supplements the earlier exact-ISO VM
browser evidence; it does not establish all browser scenarios or hardware.

November 25 physical milestone: the user reports that the uncompressed capture
restored after whole-disk rebuild on the laptop and the restored Windows
installation booted successfully. The operator clarified that the platform
performed disk preparation; this was not merely a separately prepared partition.
Specifically, the operator ran DiskPart clean and created nothing else by hand;
the successful restore therefore also covers automatic EFI creation and boot
setup in the whole-disk rebuild path.
This is the first reported successful
physical restore-and-Windows-boot result in this test sequence, following r3
delivery. Analytics and an exact booted-build identity were not supplied with
the report. Compressed captures and missing-EFI creation/shrink remain separate
qualification cases; do not infer them from this successful empty-target test.
The operator subsequently confirmed Windows sign-in after the uncompressed
restore. On November 29 the operator confirmed successful Maximum-compression
capture and restore; Windows boot for that test was not separately reported.

November 25 physical r2 follow-up: the cleaned disk reached wipe execution but
`Clear-Disk` rejected its already-uninitialized RAW state. The Microsoft Storage
provider now freshly inspects the explicit disk and skips native clearing only
for RAW media reporting zero partitions, then proceeds to GPT initialization.
GPT/MBR clearing and native failures retain their existing behavior; inconsistent
RAW state stops. All 39 focused Windows PowerShell 5.1 provider, layout execution
and restore preparation tests pass with mocked storage mutations.
`WinPE-Recovery-20261125-r3` includes the fix, passes all 18 artifact checks and
boots to the TUI. On that exact ISO, guarded native RAW-to-GPT layout execution
and all six separate layout checks passed on a newly created disposable 2 GiB
VHDX. The subsequent physical whole-disk rebuild, restore and Windows boot are
user-reported successes as recorded above. See the
[r3 qualification](qualification/2026-11-25-raw-disk-release.md).
At that November 25 checkpoint, r3 was the latest delivered ISO and r2 was
the fallback. The current delivery is listed at the top of this roadmap.

November 25 blank-disk restore follow-up: physical testing after DiskPart clean
exposed mandatory-array binding rejecting a disk with zero partitions during
target discovery. The snapshot helper now accepts an empty partition list.
A regression test checks RAW-disk discovery and guarded EFI/MSR/Windows layout
planning. All 22 preparation tests pass under Windows PowerShell 5.1. This fix
is included in `WinPE-Recovery-20261125-r2`, which passed all 18 artifact checks
and two explicit DVD boots to the reorganized TUI. An apparent PowerShell
side-by-side failure was reproduced in the old virtual-disk WinPE fixture after
the DVD prompt timed out, rather than in r2. See the
[boot investigation](qualification/2026-11-25-r2-boot-investigation.md).
The delivered November 25 r1 remains unchanged; r2 delivery is not recorded here.

November 25 EFI preparation: restore detects an existing EFI partition and
assigns letters; when missing, it reviews creation in free space or a supported
shrink of the selected empty Windows partition. It preserves restore capacity,
other partitions and the external image repository. Option 2 performs creation
after its approved format; option 3 retains its existing complete GPT layout.
Source tests cover creation, shrinking, cancellation, geometry changes and
partial failures. Native missing-EFI creation qualification remains pending.
Included in `WinPE-Recovery-20261125-r1`, built from clean `1a5f00f`.
All 18 artifact checks passed and the exact ISO booted to the recovery TUI in
the disposable Generation 2 VM. See the
[release qualification](qualification/2026-11-25-restore-usability-release.md).
At that checkpoint, the ISO was checksum-verified as the latest share build
and November 24 r2 was the fallback; newer Scout media supersedes that status.

November 25 restore validation optimization: one full image hash and one native WIM
inspection per protected TUI attempt, reused through target preparation,
planning and application. Fresh metadata/target checks and a pre-erase source
recheck remain. Read custody is released on all exit paths; unsupported or lost
custody falls back to full validation. New captures persist `VerifiedAtUtc` for
display; dates never authorize reuse. Focused Windows PowerShell 5.1 tests and
native DISM read-sharing checks pass. Artifact assembly and boot passed;
native WinPE restore qualification remains pending.

November 25 restore progress update: single-line measured/activity bars replace
scrolling heartbeat output; WIM application uses that display with native
progress repaint suppressed locally. DISM logs, integrity checks and errors
are preserved. Artifact assembly and boot passed; native WinPE restore progress
display qualification remains pending.

Post-r2 physical retry: the existing EFI partition lacked a drive letter after
reboot, and option 1 excluded it. Source now lists safe unlettered EFI partitions
and assigns a letter after explicit selection using the existing guarded
access-path service. All 40 focused Windows PowerShell 5.1 restore-TUI and
preparation tests pass. This change is included in the November 25 build; r2 can proceed
using the exact access-path command shown in its full error details.

November 24 follow-up: a physical r1 wipe/rebuild succeeded, then restore
planning rejected the repository's numeric USB serial as a disk number.
The planner now permits numeric disk stable IDs only when fresh inventory
contains exactly one matching disk, preserving disk-number and partition-ID
rejection. Windows PowerShell 5.1 restore tests pass, including execution from
a numeric-serial repository. The r2 build passed all 18 artifact checks, booted
the disposable VM to the TUI and was checksum-verified on the home-server share.
At that checkpoint, physical option-1 retry and Windows boot were pending.
Later whole-disk restore/boot succeeded; option-1 remains a separate case. See
[r2 qualification](qualification/2026-11-24-numeric-repository-restore.md).

Surveyed 2026-10-28 against pushed `main` at `14a444f` (2026-10-21), runtime
source, build provenance and retained qualification records. Implementation,
artifact checks, WinPE boot, offline verification and restored-Windows boot are
separate milestones.

Source update 2026-11-24: Deployment and Bare-Metal Layout now use numbered
catalog image selection instead of UUID entry. Deployment still accepts only
generalized images and directs ordinary captures to Restore Windows Volume.
Focused TUI tests passed under PowerShell 7 and Windows PowerShell 5.1. These
selector changes are included in `WinPE-Recovery-20261124-r1`.

That build also includes wrapped result text and a D full-details pager to
keep complete failure messages accessible in small WinPE consoles. Source tests
cover paging, long paths and viewing errors without rerunning operations; native
native pager qualification remains pending. Complete November 24 analytics identified the
physical restore inspection failure as Int32 overload selection in the expanded
image margin calculation (6,887,114,770 bytes). Both Max operands now use UInt64;
the one-GiB/ten-percent policy is unchanged. Capture reported success and restore
stopped before erase. The rebuilt artifact passed all 18 artifact checks and
booted to the TUI; it was checksum-verified on the home-server share. Physical
restore retry and Windows boot were pending at that checkpoint; the later
November 25 whole-disk restore/boot report supersedes that blanket status. See the
[release qualification](qualification/2026-11-24-restore-overflow-release.md)
for evidence and the remote-keyboard limitation on native interaction testing.

## Implemented and qualified within recorded scope

| Capability | Current evidence | Remaining boundary |
| --- | --- | --- |
| Modular PowerShell 5.1 runtime and console TUI | Windows/ADK builds, physical Ventoy runtime tests and disposable UEFI VM ISO boots | Exact candidates only; broader hardware coverage remains |
| Offline Windows-volume capture | Physical Framework/Ventoy Windows-Test2 capture published and Available; full WIM hash matched; 48 runtime checks passed | Windows NTFS volume only; no original EFI/MSR/WinRE backup |
| Capture interaction | One review/Y approval runs capture, verification, evidence and publication; CaptureReady native VM test passed | Newer builds require their own physical workflow qualification |
| Repository selection | Automatic search on entry, explicit numbered choice, manual paths and cancellation | No automatic selection; creation remains outside the TUI |
| Prepared-target volume restore | CaptureRestore-20261012-r2 passed native apply, BCDBoot and structural/BCD verification in the disposable VM | Synthetic WinPE fixture; restored real Windows not boot-tested |
| Partition replacement and whole-disk restore | Native VM tests of both modes; November 25 operator-reported physical whole-disk rebuild, uncompressed-image restore, Windows boot and sign-in | Maximum-compression capture/restore reported successful November 29; its Windows boot, physical partition-replacement boot and broader hardware remain separate cases |
| Generalized deployment | Guarded empty-target execution and separate verification; TUI cancellation/boot checks and dedicated harness exist | Genuine generalized-image application and Windows boot unqualified |
| Boot repair and layout | Guarded shared services and marked harnesses; host VHDX layout test and Restore wipe-mode VM layout execution recorded | Standalone TUI pages remain planning-only; broader repair/layout qualification outstanding |

Evidence: [physical capture audit](qualification/2026-10-11-physical-capture.md),
[CaptureReady](qualification/2026-10-11-capture-ready.md),
[prepared-target restore](qualification/2026-10-12-capture-restore.md),
[capture/wipe/restore rehearsal](qualification/2026-10-20-vm-capture-restore-rehearsal.md),
[overwrite restore](qualification/2026-10-20-restore-overwrite-vm.md), and
[deployment TUI](qualification/2026-10-06-deployment-tui-vm.md).

## Historical build and validation checkpoints

Updated 2026-11-04: corrected candidate `WinPE-Recovery-VHDX-20261104-r2`
was built from clean `6a0e257` and passes 18 artifact checks and exact-ISO
boot/selection/review checks. The r1 ISO also passed menu/cancellation checks.
Native GPT/MBR fixture capture with
corrected source passed full logical byte/hash comparison, source restoration
and publication. It exposed and resolved WinRE protection and non-encryptable
system-partition assessment issues. The PowerShell 5.1 full suite passed 931
tests before hardening, followed by 28 focused checks and 25 final VHDX checks.
On November 5, option 18 on the exact r2 ISO completed capture of both
disposable disks, full logical comparison, source restoration and publication.
The earlier host storage interruption left partial staging that is preserved.
The r2 and r1 Desktop copies were hash-verified at that checkpoint. These
historical delivery/cleanup entries are superseded by the current server-first
delivery policy; they do not create pending USB work.
See the [VHDX qualification record](qualification/2026-11-04-vhdx-capture.md).
The paragraphs below preserve earlier qualified-browser and restore evidence.

Updated 2026-11-02: qualified browser candidate is `WinPE-Recovery-Chromium-20261102-r1`, built from
clean `766a101`. All 18 artifact checks passed; the exact ISO booted, opened
Chromium through option 17, rendered HTTPS and returned with profile cleanup
successful. All 869 Windows unit tests passed. The Desktop ISO copy is
hash-verified, and OverwriteRestore-20261020-r3 is the retained fallback.
RestoreGuide-20261020-r2 was removed from `dist/` and Desktop. USB delivery and
cleanup were pending at that checkpoint; there is no current USB task without
an explicit request. See the
[qualification record](qualification/2026-11-02-chromium-software-compatibility.md).
The following bullets preserve the earlier survey evidence.

- Latest recorded candidate: `WinPE-Recovery-OverwriteRestore-20261020-r3`,
  built from clean source `12dd4fd`. All 18 artifact checks passed and the exact
  ISO booted in the fixed Generation 2 qualification VM.
- The qualification record reports 707 unit tests passing under PowerShell 7
  and Windows PowerShell 5.1. Strict-mode scalar `.Count` handling and empty-disk
  normalization defects found during native testing were fixed before the final
  successful runs. Inherited restore evidence is preserved under a previous
  filename before fresh evidence is written, including unreadable markers.
- The surveyed baseline `14a444f` enables manual CI dispatch; its
  [safe repository checks passed](https://github.com/conoaks/winpe-recovery-platform/actions/runs/39624616136).
  CI covers repository policy, syntax and platform-independent mocked tests; it
  does not assemble ADK media or boot Windows.
- At survey time local `dist/` and Desktop contain the latest candidate and
  `RestoreGuide-20261020-r2` fallback. Presence is not a fresh delivery checksum
  audit. Ventoy delivery/cleanup for the latest candidate is not established by
  the retained October 20 record. This is historical evidence, not a current
USB delivery or cleanup obligation.

## Historical priority -- server to VM migration

Option 18 now includes an opt-in used-space path for NTFS sources. It preserves
the virtual size and layout and verifies the preserved data and omitted zeros
before publication. Physical capture and a boot of the captured server
installation remain qualification gates.

Raised 2026-11-04 at the user's request. The separate
[whole-disk VHDX workflow](vhdx-capture.md) implements explicit multi-disk
selection, offline native clones, full logical byte/hash comparison, source
flag restoration and capture-set publication under one review/Y. The inbox
provider requires no bundled third-party tool. Native fixture and exact-media
qualification remain distinct from mocked implementation.

The original next step was to capture the cleanly shut down server and create
a VM with matching
firmware generation and all captured disks, boot it on an isolated network and
validate applications and data before cutover. The server migration was later
completed another way. The owner now confirms successful VHDX capture; the earlier
read-back failure is historical. Live/VSS capture, resizing, automated VM creation and VHDX-to-disk
restore remain separate; the initial matching-capacity restore is implemented on
the feature branch but is not physically qualified. This raises P2V capture ahead of the WIM restore
milestone below without marking full-machine WIM recovery complete.

## Restore qualification beyond the reported successes

The November 25 whole-disk uncompressed restore, Windows boot and sign-in
supersede the older blanket Windows-boot-pending statements. Maximum-compression
capture/restore is also reported successful as of November 29. Exact-build
retained evidence, compressed-image Windows boot, prepared-target and partition-
replacement boot remain separate qualification cases. The procedure below is
for those remaining cases.


1. Select a genuine captured Windows installation and an explicitly identified,
   marked disposable target with sufficient expanded capacity. Windows-Test2 is
   an available audited capture; its earlier VM rehearsal was blocked by host
   capacity, and the VM broker cannot attach a physical drive. Resolve that
   infrastructure constraint without treating a synthetic fixture as proof.
2. Use the latest build to restore, retaining exact build/image hashes, reviewed
   target identities, native logs, journals, evidence and structural/BCD results.
   Any erase requires a complete mutation review and affirmative confirmation
   immediately before execution.
3. Boot the restored Windows installation and verify expected installation
   identity and canary/content. Record an actual boot result; successful image
   application or BCDBoot alone cannot satisfy this gate.
4. Qualify partition-replacement and whole-disk restore on separately selected
   disposable physical storage. Verify repository/boot-media exclusions,
   preservation of other partitions in replacement mode, cancellation and
   actionable failure reporting. No live Windows disk is implicitly authorized.

Restore already implements image inspection, expanded-size checks, target
discovery with exclusion reasons, preparation, drive-letter assignment, guarded
apply/boot/evidence stages and automatic offline verification. Its three choices
are an empty prepared target (default), replacement of one Windows partition,
or whole-disk EFI 260 MiB/MSR 16 MiB/Windows reconstruction. Keep
`WindowsVolumeCapture` separate from `GeneralizedDeployment`; never relabel an
image to bypass that boundary. See the [restore contract](volume-restore.md) and
[accepted target-preparation decision](decisions/0010-restore-target-preparation.md).

## Later recovery and release milestones

- Finish discovered numbered target choices in the generalized-deployment and
  standalone layout planning fields that still request stable identities by
  hand. Repository/image and Restore selectors already use discovered choices;
  this is a remaining usability gap, not a claim of completed implementation.
- Full-machine development started 2026-10-28: `machine.capture.assess` now
  returns a versioned read-only source blueprint with complete partition
  accounting, geometry, content estimates and blockers. It does not capture or
  restore a machine. `storage.gpt-layout` now provides Windows-reported native
  GPT reconstruction fields, full attributes and a layout fingerprint after
  before/after discovery binding; native VM qualification is pending.
  `machine.capture.prepare` now combines source/native metadata with exact
  repository UUID/root/disk/partition binding and aggregate capacity checks,
  rejecting changed discovery or marker contents. It creates no staging and
  authorizes no capture. Next: EFI/WinRE content providers, confirmed multi-payload
  capture, verified publication and
  guarded reconstruction. See [full-machine recovery](machine-recovery.md).
  Physical tests are deferred at the user's request; VM qualification and genuine
  restored-Windows boot remain separate gates. Recreating partitions does not
  restore original EFI/WinRE contents or turn a volume image into a machine backup.
- Genuine generalized-image deployment and standalone boot-repair qualification,
  broader layout coverage and WinRE attribute mutation.
- Broader physical UEFI/GPT, NVMe/SATA/USB, network, storage and encryption
  coverage. Exercise interactive time controls and analytics on the next physical
  boot; network-derived timezone behavior needs its own retained evidence.
- Define an explicit resume/reinspect policy before implementing automatic
  continuation of interrupted writes. Reduce repeated image hashing only if
  source-integrity and fresh-identity guarantees can be preserved.
- Signed reproducible release qualification, dependency provenance/licensing
  review and future public plugin contracts. Keep bootstrap, launcher, runtime,
  build and plugin boundaries independent.

## Retention and delivery

Operators explicitly choose delivery destinations, verify copied hashes and
preserve unrelated recovery content. EVAC has no required home-server share,
Ventoy layout or automatic move policy for other users. Runtime protection of
detected boot/recovery media is a separate safety boundary.

The following is the owner's personal test setup only, clarified 2026-11-30:

- Test the latest build. After replacement artifact checks and boot testing,
  keep current plus exactly one preceding local fallback and their sidecars.
- Deliver recovery ISOs to the owner's home-server share. Keep the latest
  verified ISO in its root; after verifying a replacement copy, move superseded
  ISOs into `WinPE Recovery - Old Builds`. The designated stable Ventoy media
  remains exempt until an owner-approved stable replacement.
- Copy to USB/Ventoy only on explicit request after checking device identity.
  Disconnected media creates no pending delivery or cleanup task. Copy only the
  ISO and compare its hash; preserve other rescue tools, captures and evidence.
- Dates and `-rN` names in old records remain historical identities. New media
  use the configured Scout version; old test revisions do not gain menu aliases.

These instructions govern work on that personal lab. They are not implemented
as product delivery rules, nor evidence that a destination was freshly checked.
The script store's current/previous/baseline retention is a separate product
feature for installed Builders; this subsection concerns personal test-media files.

## Packaging the Builder -- implemented

Builder 1.2.6 ships as a Windows x64 setup EXE and Builder-only MSI, built from
a clean release tag on main. It installs the shell, baseline scripts, Start Menu
shortcut, protected script storage and writable data subfolders. The setup EXE
offers separate helper and ADK/WinPE choices. It verifies Microsoft bootstrapper
hashes/signatures, presents licenses and obtains installation consent. A version
mismatch requires an explicit replacement decision; declining keeps the existing
ADK. The raw MSI performs no nested prerequisite installation.

The installer includes the prepared redistributable Chromium bundle and its
notices, never Windows/ADK, wireless packages or recovery media. Wireless inputs
are prepared from each user's Windows installation. See
[unified setup](unified-setup.md), [prerequisite setup](adk-prerequisite-setup.md)
and [Builder release](releases/builder-v1.2.6.md). Code signing remains a separate
future decision. Publishing still requires the owner's approval.

## Builder startup without a console -- released in 1.2.6

Owner request (2026-11-30): opening Builder should show the application directly,
without a PowerShell console appearing first. Builder 1.2.4 retains that known
startup limitation. The 1.2.6 release implements a small Windows-subsystem
launcher for the installed shortcut and setup's Open Builder action. It starts
the existing UI without requesting elevation or showing a console, and
surfaces startup failures. It is not a Prime GUI framework decision. Native
fixture tests cover console absence, paths, lifecycle and readable failures;
installed shortcut/upgrade qualification passed. Builder 1.2.6
also hides healthy prerequisite details while retaining errors and setup actions.

## Builder script updates from release tags -- implemented; first live activation verified

The original work was split into PRs #8 and #9 (both merged with owner approval):

- PR A separates `BuilderRoot` and `ScriptSetRoot`, with the installed baseline
  as the only set. Payload inspection and builds run in separate unelevated
  processes. Bundle and writable data paths remain independent of the script
  root. Windows build equivalence is a merge gate.
- PR B adds release discovery, verification, staging, atomic activation, ACLs
  and Apply/Later on top of A. Windows qualification must include an upgrade
  from 1.1.x with existing writable `C:\ProgramData\EVAC` work and output
  folders, preserving their content and usability while protecting scripts.
  The legacy 1.1.7 writable-folder migration and first live scripts 1.2.1.2
  activation are now verified on Builder 1.2.4. Follow-up fixes corrected WinPS
  release-array enumeration and modal-timer re-entry. All 1,298 Windows tests
  passed. The defective local 1.2.3 installers were removed and Scout 1.2.1.1
  was unpublished. A second downloaded-set rollback and extended interruption,
  concurrency, multi-account and new-media build qualification remain separate.
  See [the qualification record](qualification/builder-script-roots.md).

Goal (owner, 2026-11-30): installed Builders keep their build scripts current
without a new MSI for every script change. Implemented contract:

- The Builder app (`build/BuilderVersion.psd1`) and the scripts it runs
  (Scout, `launcher/config.psd1` Platform.Version) are versioned separately.
- The Builder keeps the latest scripts it has locally and builds from them.
  It contacts GitHub only to check whether a newer `scout-v*` release exists
  (when it opens and before a build) and downloads only when one does. With
  no network it builds with the local copy and shows which version that is.
- Source is a published `scout-v<version>` release attachment on `main`,
  never a branch tip. The download is checked against the GitHub SHA-256
  digest before use, as Builder MSI updates already are.

- Each script release declares the minimum Builder version it needs. A
  Builder older than that skips the update and keeps its local scripts.
- Updates are downloaded to a staging folder, verified, then swapped in whole,
  so a failed or interrupted update never leaves a half-updated script set.
  The previous set is kept as a fallback (current plus one previous).
- The Builder asks before applying a script update (for example "Scripts 1.2.1
  available"); it never applies one silently.
- Downloaded scripts live under `C:\ProgramData\EVAC` with permissions
  explicitly restricted to Administrators/SYSTEM full control and Users read
  and execute only. The scripts run in the user's Builder session and must
  not be swappable by other users. The elevation broker does not run build
  scripts; it performs only its ten fixed DISM operations.

## Optional native Wi-Fi Builder integration

Implemented on the feature branch, pending Windows qualification: default-off
WinRE-based Builder source selection, a compiled MSI source helper pinned to the enrolled Scout broker,
protected source staging, signed native WLAN checks and copied-image startup
suppression through the existing servicing operation. The Framework all-user
profile join was operator-confirmed; it does not qualify this new build flow.
No source-helper UAC, MSI installation, actual build or boot qualification was
performed for this integration. See [Wi-Fi support](wlan-support.md).

## Portable Chromium -- status reconciled 2026-11-29

The integrated browser passed exact-image VM launch, rendering, HTTPS and
profile-cleanup checks on November 2. The operator reported successful physical
browser testing November 25. The October graphics/startup failures were resolved
for the qualified software-mode/PDH-adapter bundle; the unmodified package's
failure remains historical evidence. The adapter was rebuilt and its binary pin
verified during the EVAC rebrand.

Downloads, saved-profile persistence, DPAPI behavior across boots and broader
hardware coverage still need specific results. Browser inclusion and ISO boot
in newer Scout builds do not establish fresh interactive browser qualification.
See [browser status](portable-chromium.md).
