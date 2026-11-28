# Roadmap

## EVAC naming and planned components

The project is being renamed EVAC (see [rebrand progress](rebrand/PROGRESS.md)).
Prime is the recovery engine and its console interface (Prime TUI); a Prime GUI
is planned. Scout is the disposable WinPE environment. **Voyager**, a future
persistent VHDX workstation delivered through Ventoy, is planned and not
started; it is documented here only.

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

Next development priorities are real-Windows VHDX capture/VM-boot qualification,
a guarded VHDX-to-physical-disk restore workflow, then a persistent Windows VHDX
workstation alongside WinPE. Shared recovery engines and provider contracts stay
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
restore and plans Maximum-compression capture/restore next; its result is pending.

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
The latest delivered ISO is r3, checksum-verified on the home-server share.
r2 is the local fallback; superseded share builds are archived.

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
The ISO is checksum-verified on the home-server share as the latest delivered
build. November 24 r2 is archived on the share and retained as the local fallback.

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
Physical option-1 retry and restored Windows boot remain pending. See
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
restore retry and restored Windows boot remain pending. See the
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
| Partition replacement and whole-disk restore | Native VM tests of both modes; November 25 operator-reported physical whole-disk rebuild, uncompressed-image restore, Windows boot and sign-in | Physical partition-replacement boot, compressed-image restore and broader hardware remain separate cases |
| Generalized deployment | Guarded empty-target execution and separate verification; TUI cancellation/boot checks and dedicated harness exist | Genuine generalized-image application and Windows boot unqualified |
| Boot repair and layout | Guarded shared services and marked harnesses; host VHDX layout test and Restore wipe-mode VM layout execution recorded | Standalone TUI pages remain planning-only; broader repair/layout qualification outstanding |

Evidence: [physical capture audit](qualification/2026-10-11-physical-capture.md),
[CaptureReady](qualification/2026-10-11-capture-ready.md),
[prepared-target restore](qualification/2026-10-12-capture-restore.md),
[capture/wipe/restore rehearsal](qualification/2026-10-20-vm-capture-restore-rehearsal.md),
[overwrite restore](qualification/2026-10-20-restore-overwrite-vm.md), and
[deployment TUI](qualification/2026-10-06-deployment-tui-vm.md).

## Latest build and validation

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
The r2 and r1 Desktop ISO copies are hash-verified. Old-build cleanup and
Ventoy delivery and cleanup remain pending.
See the [VHDX qualification record](qualification/2026-11-04-vhdx-capture.md).
The paragraphs below preserve earlier qualified-browser and restore evidence.

Updated 2026-11-02: qualified browser candidate is `WinPE-Recovery-Chromium-20261102-r1`, built from
clean `766a101`. All 18 artifact checks passed; the exact ISO booted, opened
Chromium through option 17, rendered HTTPS and returned with profile cleanup
successful. All 869 Windows unit tests passed. The Desktop ISO copy is
hash-verified, and OverwriteRestore-20261020-r3 is the retained fallback.
RestoreGuide-20261020-r2 was removed from `dist/` and Desktop. USB delivery and
cleanup are pending reconnection. See the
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
  the retained October 20 record and must be checked on reconnection.

## Immediate priority -- server to VM migration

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

Next: capture the cleanly shut down real server, create a VM with matching
firmware generation and all captured disks, boot it on an isolated network and
validate applications and data before cutover. Real-server and physical tests remain
with the user. Live/VSS capture, resizing, automated VM creation and VHDX-to-disk
restore are not implemented. This raises P2V capture ahead of the WIM restore
milestone below without marking full-machine WIM recovery complete.

## Following milestone -- genuine Windows restore and boot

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

Test only the latest build. After a replacement passes artifact verification and
boot testing, retain locally the current build, the immediately preceding build
as a rollback, and the last major release build (the rollback may be that
release). The connected Ventoy USB mirrors the same set. Test revisions such as
`-r2` are referred to by file name only and get no Ventoy menu alias; aliases
are for long-term releases. Keep local WIM/ISO
artifacts and their checksum/provenance sidecars under ignored `dist/`. Copy only
ISOs to the verified home-server mount and Ventoy. Compare each copy's hash
against `dist/` before reporting delivery.
Keep only the latest verified recovery ISO in the home-server root. Move
superseded ISOs into `WinPE Recovery - Old Builds` after verifying the
replacement copy.

Verify USB identity and the replacement hash before cleaning older platform
builds. If disconnected, report delivery/cleanup as pending until reconnection.
Preserve other rescue tools, captured recovery images, analytics, qualification
records and failed staging. These are retention instructions, not evidence that
any destination was freshly verified during this documentation survey.

## Experimental Wi-Fi package -- added 2026-11-02

Prototype only: `tools/Prepare-ScoutWlan.ps1`, `-WlanRoot` planning and build
inclusion, and runtime injection (`Prime.Wlan`) are implemented and unit
tested. No image has been built or booted with it. Pending: VM service start,
hardware association with a real adapter, WifiCx driver packaging, and
host/WinPE build-skew findings. See [Wi-Fi support](wlan-support.md).

## Portable Chromium -- updated 2026-11-02

Optional package preparation, pinned provenance, runtime integrity checks,
build payload inclusion and the console browser action are implemented.
The browser uses a separate temporary recovery profile, or an explicitly
selected saved profile (unbuilt and unqualified), and retains sandbox/TLS
protections. Pending: rebuild and VM boot test, saved-profile persistence and
DPAPI behavior on hardware, and a decision on WinPE scratch space. The October 30 candidate passed artifact checks and booted, but
Chromium exited 255 during graphics startup; CPU/SwiftShader probes also failed.
Resolve graphics/runtime compatibility before a replacement image is promoted.
Follow-up native probes proved headless HTML/pixel output but not desktop
presentation, and confirmed missing Direct3D/DXGI/WARP/DirectComposition support.
The [first-chance trace](qualification/2026-11-02-chromium-first-chance-trace.md)
now identifies fatal delayed loads of `dxgi.dll` in GPU children and `pdh.dll`
in the browser parent, both with error 126. The
[software compatibility follow-up](qualification/2026-11-02-chromium-software-compatibility.md)
identified the importing calls and rendered an interactive browser with explicit
GL-disabled software output and an independent PDH adapter reporting unsupported
counters. Source integration, pinned preparation and regression tests are
implemented. The integrated image passed artifact, boot, menu and cleanup
qualification. Download verification and physical testing remain. See the earlier
[graphics investigation](qualification/2026-10-30-chromium-graphics-investigation.md).
Network/TLS and physical testing remain outstanding. See [browser status](portable-chromium.md).
