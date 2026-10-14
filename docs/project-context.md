# Project context

This document is the canonical summary of the WinPE Recovery Platform's
purpose, current state, engineering priorities, and constraints. Detailed
contracts and decisions remain in their linked architecture, safety, build,
testing, and architecture-decision documents.

## Purpose

WinPE Recovery Platform is an open-source, portable Windows PE environment for
native WIM imaging, deployment, recovery, diagnostics, repair, networking,
driver loading, and future technician tools. The primary release artifact is
`dist/WinPE-Recovery.wim`; bootable ISO generation is implemented as an
explicit opt-in output.

## Status vocabulary

Project documentation and release notes use these terms deliberately:

- **Implemented**: present in the repository with appropriate automated tests.
  This does not imply Windows integration, boot, or hardware qualification.
- **Planned**: represented by immutable, non-executing operation plans or by
  accepted design documentation, but not available as an executing workflow.
- **Experimental**: available for bounded evaluation without a support or
  qualification claim.
- **Future**: not implemented and not yet part of a qualified surface.

No functionality is considered complete merely because its code exists. Claims
must be limited to the qualification level supported by retained evidence.

## Implemented foundation

The repository currently includes:

- Windows PowerShell 5.1-compatible runtime modules;
- safe discovery for disks, partitions, networking, drivers, diagnostics, and
  explicitly rooted image repositories;
- installed-driver packages separated from detected devices and confirmed
  runtime INF loading, with an explicit post-load NIC/DHCP/time-sync workflow;
- storage addressability separated from protection reasons, structural
  partition semantics, and derived MBR correlation identities;
- configuration, redacted logging, versioned operation contracts,
  content-bound confirmation challenges, and checkpoint journals;
- read-only WIM inspection and hashing;
- a provider-neutral imaging engine with DISM inspection plus bounded
  provider-level single-WIM capture and empty-target apply primitives;
- guarded build planning and staged WIM assembly;
- opt-in bootable ISO assembly from the committed WIM and matching local ADK
  media;
- a pinned AMD64, `en-US` WinPE build profile for ADK `10.1.26100.2454`;
- build provenance, checksums, payload hashing, and atomic artifact
  publication;
- confirmation-gated repository publication, recoverable trash, and exact
  restoration;
- Pester unit tests, cross-platform repository validation, a marked Windows/ADK
  integration harness, and an embedded WinPE runtime qualification test;
- structured qualification comparison for capability, warning, provider,
  timing, safety-state, and timestamp-trust regressions;
- a product-facing, framework-neutral command catalog over retained platform
  context, including read-only inventory/status, cached runtime preflight, and
  workflow-specific simulation plus the guarded capture execution sequence;
- canonical shared plan custody across client-neutral confirmation challenges
  and operation journals;
- confirmation-gated existing-layout deployment to an explicitly selected
  empty Windows partition, with fresh fail-closed disk and partition safety
  revalidation, target-bound deployment evidence, and separate read-only
  structural verification with mocked coverage; and
- confirmation-gated one-stage UEFI boot repair with fresh diagnosis, target
  identity, fail-closed storage safety, and data/EFI role revalidation, a
  standalone read-only diagnosis command, and separate BCD loader-reference
  verification; and
- confirmation-gated EFI/MSR/Windows GPT layout reconstruction with complete
  target-snapshot revalidation, mocked native mutation, and separate read-only
  verification.

The DISM capture primitive owns no repository staging, metadata, journaling,
or publication behavior and is not directly exposed as a command.
The separate initial capture execution service owns those workflow concerns for
single-WIM `WindowsVolumeCapture`; only that guarded service is reachable from
the command layer after exact content-bound confirmation. Capture execution
persists immutable checkpoint history inside operation-owned staging and can
honor cancellation at safe stage boundaries while preserving inspection
evidence.

The build executor has mocked coverage and has passed its first real
Windows/ADK integration run. That exact candidate subsequently booted through
Ventoy on physical hardware and passed all embedded runtime qualification
checks. This evidence applies only to the recorded candidate and tested
machine; it is not a general hardware-support claim.

Windows-side read-only prerequisite validation now passes against the installed
pinned ADK/WinPE environment and its AMD64 `en-US` base image. This confirms
Windows PowerShell 5.1, DISM, required package metadata, source image metadata,
and the canonical ADK tools and paths. A staged build from that exact source
subsequently passed Level 2 integration and artifact verification; see the
[retained qualification record](qualification/2026-09-03-windows-adk-build.md).

## Planned and partially implemented workflows

Immutable, provider-bound planning exists for the following workflows:

- offline Windows capture has guarded single-WIM Windows-volume execution,
  immutable journal snapshots, bounded stage-boundary cancellation,
  command-exposed read-only staged verification, separately confirmed evidence
  persistence, and repository publication orchestration; broader capture modes
  and disposable integration qualification remain;
- existing-layout GPT/UEFI deployment has bounded empty-target execution and
  separate structural offline verification plus a marked prepare/execute/verify
  VHDX harness; its first generalized-image run, clearing an existing Windows
  installation, and disposable UEFI boot qualification remain planned;
- bounded GPT/UEFI boot repair has a one-stage executor and separate
  verification plus a marked copied-VHDX prepare/execute/verify harness; its
  first real BCDBoot run, disposable UEFI boot qualification, and broader BCD
  semantics remain; and
- exact bare-metal GPT/UEFI disk layout planning, initial EFI/MSR/Windows
  execution, and implemented read-only verification. WinRE attribute mutation
  remains planned.

The selected technician launcher is a PowerShell-driven, console-hosted TUI.
Its initial presentation foundation implements fixed-width ASCII rendering,
keyboard navigation, view models, command dispatch, and host handoff as
separate concerns. Existing cached status and inventory commands are wired;
the Images page now browses one explicitly entered repository through the
read-only command catalog. The Capture page collects explicit stable
identities and displays a plan. Blank input preserves plan-only use; an explicit
execution-review choice opens every planned mutation and requires the exact
content-bound phrase immediately before guarded capture. Successful capture
runs separate read-only staged verification. Evidence persistence and publication
are offered by the TUI as separate opt-in reviews with exact confirmation.
Plans and challenges are local to the interaction and are not retained in TUI state.
The exact candidate passed cancellation and native synthetic capture,
read-only verification, evidence recording, publication, and catalog discovery
in the disposable WinPE VM; see the
[qualification record](qualification/2026-10-06-capture-publish-tui-vm.md).
Real offline Windows content remains to be qualified separately.
The Deploy page binds one available generalized
Image Set plus explicit repository and target identities to a fresh storage
snapshot, derives target sizes from that snapshot, rejects active boot/system
targets, and displays an existing-layout plan. An explicit execution-review
choice opens exact confirmation before empty-target deployment and separate
read-only structural verification. Real generalized-image deployment remains
unqualified. The Boot Repair
page takes a fresh storage snapshot, requires exact stable disk and partition
identities, performs bounded read-only diagnosis, and displays either the
diagnosis or a simulation-only repair plan. Boot Repair cannot confirm or execute
mutation. Neither page retains its plan. The Bare-Metal Layout page reads one validated
Image Set layout through the shared command surface, binds an explicit safe
disk to fresh inventory, and displays every destructive mutation without
retaining or authorizing the plan. Boot-repair and layout execution remain unavailable from
the TUI. The TUI does not
affect shared command or service contracts or invoke native tooling directly. A
basic PowerShell/CLI fallback remains available.

## Current qualification status

The first candidate has passed Level 2 assembly and a bounded physical Ventoy
boot/runtime test. A later candidate also passed direct ISO boot qualification
in the fixed disposable Generation 2 UEFI VM. Remaining qualification work is:

1. exercise additional hardware, storage, and network configurations without
   enabling destructive workflows; and
2. retain exact hashes and evidence for every candidate tested.

Only the recorded candidate may claim the observed Ventoy boot result.
Representative hardware compatibility remains unqualified.

A later rebuild containing the guarded capture workflow was attempted on host
build `10.0.26200`, but the installed `10.1.26100.2454` DISM/WinPE provider
could not attach for offline package servicing. No replacement artifact was
published and the prior candidate remained unchanged. See the
[bounded rebuild record](qualification/2026-09-04-capture-workflow-rebuild-attempt.md).

The initial EFI/MSR/Windows layout executor subsequently passed a guarded
Windows PowerShell 5.1 run against one marked disposable VHDX, including exact
post-mutation verification. The first attempt exposed Windows Storage's
automatic MSR creation and led to the explicit normalization mutation. See the
[retained layout qualification record](qualification/2026-09-04-layout-vhd-integration.md).
This does not establish WinPE, physical-disk, deployment, or boot qualification.

## Work after the qualification gate

After the qualification evidence is accepted as the foundation gate:

1. qualify the TUI's required console and PowerShell runtime behavior in the
   built WinPE image;
2. qualify the TUI capture execution and verification path against real offline
   Windows content; the initial guarded staged-capture interaction is implemented;
3. qualify deployment and restored-Windows verification using disposable VM
   disks; and
4. qualify boot-repair and bare-metal layout execution only on marked,
   disposable, isolated UEFI infrastructure.

Optional ISO output now follows the reliable primary WIM pipeline and has one
retained disposable-VM boot result. Representative physical-hardware
qualification still requires broader testing.

## Engineering principles

- Target Windows PowerShell 5.1 compatibility unless an accepted architecture
  decision changes the runtime baseline.
- PowerShell and its required WinPE optional components are mandatory runtime
  infrastructure.
- Prefer deterministic, reproducible builds over convenience.
- Keep runtime modules independent from build tooling.
- Preserve independent bootstrap, launcher, shared-capability, and plugin
  boundaries without hidden global state.
- Favor provider-neutral contracts over vendor-specific coupling.
- Use a safety-first, evidence-gated process: design and test bounded plans and
  safeguards before implementing destructive execution.
- Make every destructive workflow testable with mocked mutation and disposable
  integration infrastructure before touching real hardware.
- Require retained qualification evidence before declaring functionality
  complete.
- Keep documentation explicit about what is implemented, planned,
  experimental, or future.

## Non-negotiable safety and licensing constraints

- Never automatically select Disk 0 or derive a target from a drive letter,
  volume label, source path, ordering, or heuristic.
- Require explicit stable target selection, a complete mutation summary, and
  affirmative target-bound confirmation immediately before destructive work.
- Mock storage mutation in unit tests. Run real disk and boot tests only in
  marked, disposable, isolated infrastructure.
- Do not log credentials, recovery keys, secrets, or unnecessary personal
  data.
- Do not add, fetch, or redistribute Windows PE, Windows/ADK files, drivers,
  proprietary recovery software, generated WIM/ISO files, or other
  non-redistributable binaries.
- Keep generated content under ignored build, staging, mount, test-result, or
  `dist/` paths.
- Keep the WIM as the primary artifact and ISO generation opt-in.

See the [architecture](architecture.md), [safety requirements](safety.md),
[build design](build.md), [testing and qualification levels](testing-and-qualification.md),
and [roadmap](roadmap.md) for the detailed authoritative contracts.

This document is the canonical summary of project context. Repository
instructions, accepted architecture decisions, and safety policies remain
authoritative. If later discussion conflicts with them, ask for clarification
instead of silently changing established requirements.

## Windows installation selection

Capture and Boot Repair begin with fresh read-only `windows.installations`
discovery. The technician chooses a numbered accessible offline installation;
its root, disk and partition stable identities, and source byte size travel
together from that snapshot. No disk identity or size is typed manually.
The running recovery environment is explicitly labelled using its actual runtime
root, including when its RAM disk is absent from physical storage inventory.
It cannot be selected. Locked volumes are shown as inaccessible with Windows
presence unknown; they are not presented as confirmed installations.

Boot Repair then asks for one numbered accessible EFI partition on that same
disk. Its path and stable identity are supplied together. No partition is
mounted, unlocked, formatted, or selected by default. No available installation,
invalid choices, and failed discovery stop the workflow. Blank selection cancels.
Existing execution reviews and content-bound confirmation remain required.
Capture destination repository identity prompts are unchanged.
These presentation changes require a new WIM/ISO and do not qualify Windows
capture, deployment, or boot behavior on additional hardware.

## Connected repository search

Images, Capture, Deployment, and Bare-Metal Layout repository prompts accept
`S` to search connected local partitions for `RecoveryImages/repository.json`.
The shared read-only `images.repositories` command uses fresh storage inventory,
checks only known marker locations, prefers drive-letter access paths, and
avoids duplicate entries for aliases of the same partition. It neither crawls
files recursively nor creates, unlocks, mounts, or connects storage.

The numbered list shows repository friendly names, current paths, disks, and
partitions. Invalid markers and missing stable identities are not selectable;
unreadable roots are reported while other roots remain searchable. There is
no automatic selection, including when only one repository is found. Blank
selection cancels, and arbitrary repository path entry remains available.

A searched Capture or Deployment selection carries its stable disk/partition
identities into planning, removing the manual repository identity prompts.
The fresh catalog must retain the selected repository UUID. Service-level
source/destination revalidation and exact execution confirmation still apply.
Capture planning through search takes four inputs: Windows choice, S, repository
choice, and image name, followed by the existing separate execution review.
Typed paths and previously remembered paths retain manual identity entry.
Repository creation remains outside the TUI; a repository must be provisioned
before search can discover it.

2026-10-10 field capture investigation: the export filename was dated September
29 by the unsynchronized firmware clock, but embedded build identity was
2026-10-10T18:24:18Z. Source capacity was 499,061,358,592 bytes, occupied space
62,346,264,576 bytes, destination free space 104,913,776,640 bytes. The existing
partition-capacity requirement blocks this layout before capture. No staging
was present. The export did not retain the attempted capture error, so this is
a demonstrated blocker rather than a confirmed record of the displayed error.
Preflight now uses occupied bytes plus margin and analytics retains failures.
Real offline Windows capture remains unqualified until the next field test.

2026-10-10 follow-up: all-digit native disk serials are accepted for capture
only when they uniquely match StableId in fresh discovery, including source
and destination binding. Disk-number and drive-letter substitution remains
rejected. CaptureSpace still rejected the SanDisk USB serial as numeric input;
this is separate from its already-fixed partition-capacity space requirement.
Simulation validation failures now display TechnicalDetails as the reason and
retain that text in failed capture analytics. Explicit menu network sync can
correct clocks more than seven days out; automatic startup policy is unchanged.

## Current state -- 2026-10-11 CaptureReady

Physical Windows-Test2 volume capture is now audited: published and Available,
verification Passed, independent full WIM SHA-256 matched. The earlier
unqualified-capture statements above describe historical blockers. Network UTC
was trusted; the old build timezone mismatch is corrected in CaptureReady.
CaptureReady passed artifact verification and native VM tests for Eastern DST,
automatic eleven-day correction, heartbeat and one-confirmation Speed capture
through publication. It is copied/hash-verified on Ventoy; old builds removed.
See docs/qualification/2026-10-11-physical-capture.md and
docs/qualification/2026-10-11-capture-ready.md.

Next is volume restore and boot qualification. The user capture is not
generalized and cannot use the existing Deploy workflow. Read-only restore
source inspection is implemented/tested after CaptureReady and pending a future
rebuild; no restore executor or Restore TUI is enabled. See docs/volume-restore.md.


## Combined capture/restore candidate -- 2026-10-12

User authorized building the next Windows volume restore feature together with
capture improvements, delivering to Desktop while Ventoy is disconnected, and
retiring S-to-search in favor of automatic repository discovery. Implemented
separate guarded Restore APIs and option 16 with numbered selections and one
Y/N review. Native qualification is recorded separately; real restored Windows
boot remains an explicit outstanding gate. See volume-restore.md and roadmap.md.
