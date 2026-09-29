# Roadmap

## 0. Repository scaffold (complete)

- Establish policies, component boundaries, CI, build placeholder, and tests.
- Make no claim of producing a functional or bootable image.

## 1. Architecture and imaging foundation (current)

- Initial configuration, redacted logging, environment detection, stable disk
  and partition models, explicit-root image discovery, and network discovery
  are implemented with unit tests.
- Driver and diagnostic discovery are implemented and opt-in during bootstrap.
- Explicit WIM inspection, hashing, and non-mutating build planning are
  implemented.
- A guarded staged-WIM executor, read-only preflight, provenance verifier, and
  marked integration harness have mocked coverage and accept an explicit
  operator-supplied WIM. The first real Windows/ADK harness run passed, and its
  exact candidate passed a physical Ventoy boot and runtime self-test.
- Windows-side read-only prerequisite validation passes against the pinned
  ADK/WinPE layout and AMD64 `en-US` base image. Preflight resolves ADK tools
  without relying on `PATH`, validates detailed WIM and package metadata, and
  emits human-readable or JSON qualification evidence. The first staged build
  and artifact verification passed with retained exact-input evidence.
- Versioned structured JSON Lines log events are written beside the human text
  log; richer workflow correlation can build on the optional operation ID.
- A dependency-free PowerShell-driven, console-hosted TUI foundation is
  implemented with separate rendering, navigation, view-model, dispatch, and
  host boundaries. Platform, fresh detailed storage, network, diagnostics, and
  imaging-provider pages are functional. The Images page browses one explicitly
  selected repository through the read-only disposable catalog. The Capture
  page collects explicit identities and renders a simulation-only capture plan
  without retaining or executing it. The Deploy page binds one available
  generalized image and explicit repository/target identities to fresh storage
  inventory and renders a simulation-only existing-layout plan. The Boot Repair
  page binds technician input to fresh storage inventory, performs bounded
  read-only diagnosis, and renders a simulation-only repair plan only for
  repairable evidence. The Bare-Metal Layout page reads one available Image Set
  layout through the shared command surface, binds one safe disk from fresh
  inventory, and displays the complete destructive simulation. None of these
  workflows retains, confirms, or executes a plan. WinPE boot, keyboard,
  console, and fallback qualification
  passed. A command-layer tool opens an independent diagnostic shell.
- The runtime has one authoritative `src/` tree, versioned core contracts and
  configuration, retained PlatformContext, and a provider-neutral Imaging
  Engine with a DISM adapter for inspection and bounded single-WIM capture.
- A framework-neutral 37-command catalog exposes platform, fresh storage,
  network, diagnostics, and imaging-provider views through normalized results.
  A dedicated validation service and `platform.preflight` command evaluate
  cached runtime prerequisites. Workflow-specific capture, deployment,
  boot-repair, and layout simulation commands return existing immutable plans.
  A standalone read-only `boot-repair.diagnose` adapter exposes bounded UEFI
  artifact checks without creating or executing a repair plan.
  A bounded `images.layout` adapter reads the validated layout document for one
  explicitly selected available Image Set.
  A client-neutral confirmation command uses the same canonical plan
  fingerprint as journaling. The capture workflow exposes exactly confirmed
  capture, evidence-persistence, and publication execution. The initial
  existing-layout deployment workflow exposes confirmed empty-target execution
  and separate structural verification. The boot-repair workflow exposes a
  confirmed one-stage BCDBoot executor and read-only BCD verification. The
  initial layout workflow exposes guarded EFI/MSR/Windows reconstruction and
  separate read-only verification; WinRE mutation remains absent.
- A service-level execution envelope now covers confirmed, freshly revalidated
  single-WIM `WindowsVolumeCapture`, creates unverified metadata, journals its
  stages, and preserves failures. It is reachable only through the shared
  confirmation-gated command surface.
- The launcher remains thin while handing the retained context to the initial
  PowerShell TUI presentation shell. The CLI fallback, plugins, and automation
  remain peers consuming the shared PowerShell command surface.
- Build-profile/build-plan ownership is isolated under `build/`; runtime
  payload hashing, embedded identity, adjacent atomic publication, checksum
  output, free-space checks, and abandoned-mount diagnostics are implemented.
- Optional ISO output is implemented after the primary WIM path. It stages
  boot media from the pinned local ADK, publishes atomically, and has passed one
  direct-ISO boot to the recovery TUI in the disposable Generation 2 UEFI VM.
- The modular-monorepo boundaries are explicit: runtime cannot depend on build
  tooling, and the reserved plugin tree may consume only future public runtime
  contracts.

## 2. Build pipeline (implementation started)

- The initial AMD64, ADK `10.1.26100.2454`, and `en-US` optional-component
  profile is pinned by ADR 0001. Its mandatory PowerShell baseline is enforced
  during profile resolution and preflight; mounted-image package state and
  offline PowerShell/Storage/DISM files are checked before commit.
- Isolated mount/copy/customize/unmount behavior has passed its first Windows
  integration run against the pinned ADK base image.
- The marked integration harness produced and inspected the primary WIM;
  provenance and checksum verification passed for that exact candidate.
- The embedded PowerShell self-test passed after a physical Ventoy boot. All 20
  checks succeeded, including Storage, DISM, WMI/CIM, and platform imports.
- The patched supported ADK servicing baseline and elevation broker 1.3.2
  produced the post-field-correction discovery candidate on 2026-09-06.
  Checksum, provenance, image-index, required-package, startup-script, and all
  77 embedded runtime-payload hash checks passed against an isolated mounted
  copy. Physical boot qualification of this exact candidate remains pending.
- The elevation broker's source is now tracked under `broker/` with an
  idempotent installer, and every `build/*.psm1` DISM interaction (mount,
  dismount, packages, and WIM inspection) is routed through it via
  `Recovery.BuildElevationBroker`, so confirmed builds no longer require an
  elevated session once it is installed.

## 3. Image catalog and offline capture

- Versioned repository, Image Set, and disposable catalog schemas are
  implemented. Bounded marker-based discovery and read-only catalog states are
  implemented without deep image inspection.
- Confirmed staged publication, repository-local recoverable trash moves, and
  exact-path restoration are implemented through separate provider-bound plans
  with immediate identity, content, and collision revalidation. Permanent
  deletion remains intentionally unimplemented.
- Read-only, provider-bound offline capture plans cover
  GeneralizedDeployment, RecoverySnapshot, and WindowsVolumeCapture. Capture,
  verification, and publication remain separate operations. Confirmed
  single-WIM Windows-volume capture execution and read-only staged verification
  are implemented. Separately confirmed verification-evidence persistence and
  repository publication are connected through the shared command layer with
  mocked tests. Immutable operation-owned journal snapshots and bounded
  stage-boundary cancellation are implemented; disposable Windows integration
  qualification passed end to end on a marked synthetic VHD source, including
  capture, read-only verification, confirmed evidence persistence, atomic
  publication, and catalog discovery. Real offline-Windows content remains to
  be qualified separately.
- Planning defaults to balanced single-WIM output and selects split WIM when an
  advertised repository file limit requires it.

## 4. Guarded recovery workflows

- Existing-layout GPT/UEFI deployment planning now binds a verified generalized
  image and image index to explicit stable repository, disk, Windows-partition,
  and system-partition identities. The plan enumerates image application and
  boot-file mutations, records the deliberate target-bound confirmation phrase,
  and has a separate offline verification plan. A confirmation-gated executor
  now revalidates exact source, stable targets, fresh disk and partition safety
  state, and data/EFI partition roles before applying one WIM index only to an
  empty prepared Windows root, provisioning UEFI boot files, and writing bound
  evidence. Separate read-only structural verification is implemented with
  mocked coverage. A marked three-stage disposable-VHD deployment harness is
  implemented but has not yet completed a real generalized-image run. Real
  deployment and boot qualification remain pending, and clearing an existing
  Windows installation remains unimplemented.
- Bounded GPT/UEFI boot diagnosis and immutable repair planning now bind exact
  stable disk/partition identities, fingerprint diagnostic evidence, require a
  target-bound confirmation phrase, and define separate verification. A
  confirmation-gated BCDBoot executor revalidates the diagnosis, stable
  targets, fresh fail-closed safety state, and data/EFI partition roles; the
  verifier checks target identity, files, and the Windows loader path through
  read-only BCDEdit enumeration. A marked prepare/execute/verify harness copies
  only a detached verified deployment VHDX and stages a recoverable missing-BCD
  condition, but its first real BCDBoot run remains pending. Broader BCD
  semantic validation and real boot qualification remain pending.
- Exact bare-metal GPT/UEFI layout planning now refuses unsafe target state,
  binds complete disk and desired-layout fingerprints, enumerates every
  destructive mutation, requires a target-bound `ERASE` phrase, and defines
  separate verification. Read-only exact layout verification and a dedicated
  Microsoft Storage executor for EFI/MSR/Windows layouts are implemented with
  mocked mutation coverage. One marked disposable-VHD run passed under Windows
  PowerShell 5.1 after integration exposed and corrected automatic MSR creation.
  WinPE execution, WinRE attributes, physical disks, and boot qualification
  remain pending.
- Provider-bound mutating plans can use secret-minimized checkpoint journals
  with validated transitions and immutable, linear, atomic snapshot files.
  Journals do not authorize or imply automatic resume.
- Core plan construction now rejects empty identities, invalid providers,
  missing or unordered mutations, and mutations on read-only plans. Operation
  plan, result, error, and progress schemas are published independently.
- Content-bound confirmation challenges now fingerprint the complete displayed
  plan, classify destructive risk, enumerate all mutation targets, and require
  exact plan identity and case-sensitive phrase matching without an execution
  bypass.
- Add plan/summary/confirm contracts before any remaining installation or
  storage mutation.
- Exercise all destructive paths only in disposable integration environments.

## 5. Qualification and release

- The first exact candidate has booted directly through Ventoy on physical
  hardware, and a later exact candidate has booted directly from generated ISO
  in the disposable Generation 2 UEFI VM; continue broader hardware coverage.
- Test offline/networked scenarios and supported hardware/storage layouts.
- Publish signed, reproducible releases only after legal and security review.
