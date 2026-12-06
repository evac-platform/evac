# Architecture

## EVAC components

- **Prime** - the shared, capability-driven recovery engine: the core, storage,
  capture, restore, repository, deployment and imaging/engine modules and
  services. Hosts run Prime and do not carry their own copies of its workflows.
  **Prime TUI** is the current console interface. **Prime GUI** is planned only.
- **Scout** - the lightweight, disposable WinPE host, its build system and
  ISO/WIM outputs. It supports standard and pre-generalized capture.
- **Ranger** - planned persistent, full Windows VHDX host, built from the user's
  official Windows ISO by EVAC's own DISM-based trimmer, not a prebuilt Windows
  image. It will share Prime's capture contracts and add automatic generalized
  capture (Sysprep on an isolated staged copy only). See the
  [product model](product-model.md) and the
  [Ranger builder roadmap](roadmap.md#user-configurable-ranger-vhdx-builder--planned).
- **Modes** - format providers. *Native DISM/WIM mode* is wired through the
  imaging provider interface; *Macrium Reflect 8 `.mrimg` mode* is its own
  service family. These are not yet unified behind a stable mode SDK, and no
  third-party mode interface should be assumed.

Future [Linux disk capture and restore](roadmap.md#linux-disk-capture-and-restore--future-provider-extension)
is planned as an additional provider capability behind these shared boundaries.
Provider selection, supported Linux layouts/filesystems and recovery-host
requirements remain open; no Linux imaging implementation or stable public
provider SDK is implied. Current restore reliability takes priority.

Modules use the `Prime.*` names (the build system uses `Scout.*`) and exported
functions use `Prime`/`Scout` nouns. Older sections and historical records may
still mention the pre-EVAC `Recovery.*` names; the rename status is in
[rebrand progress](rebrand/PROGRESS.md). Readers still accept pre-EVAC
`winpe-recovery.*` schema IDs and discover the older `RecoveryImages` and
`RecoveryBrowser` folders in place; new documents and folders use `evac.*`,
`EvacImages` and `EvacBrowser`.

## Component notes

`Restore/EfiPreparation.ps1` owns bounded missing-EFI plans and execution.
It creates only an explicitly reviewed extent and may shrink only the selected
empty NTFS Windows target. Full disk wiping stays in `Prime.LayoutExecution`.
Native resize/create/format operations are mockable boundaries; new EFI formatting
is bound to the just-created GUID/offset/size. The TUI combines EFI preparation
and restore in one review and uses fresh selected identities afterward.

Restore verification custody: `Restore/VerificationAttempts.ps1` owns
attempt-local hash/inspection state and read handles; `RestoreImageReadLease.cs`
provides Windows file identity and read-sharing checks using inbox APIs. Explicit
opaque attempt IDs cross the TUI, command and plan boundaries. Handles and cached
verification data are never serialized into plans. The TUI starts and disposes
the attempt in `try/finally`; callers without live custody retain full
verification. This introduces no dependency or launcher framework.

The [whole-disk VHDX capture capability](vhdx-capture.md) is an independent
PowerShell 5.1 module with an inbox VirtDisk provider. Its versioned disk-set
metadata and command/TUI boundary remain separate from WIM image sets/restore.
Read-only planning precedes confirmed temporary source state changes, native
cloning, read-only full logical verification, source restoration and publication.
Used-space mode shares those boundaries. It binds a digest of the NTFS
preservation ranges into the reviewed plan and writes payload blocks into a
new dynamic VHDX in staging. The native verifier reads the image through
Windows and compares it with the source ranges and zero-filled gaps.

## Monorepo boundaries

This project remains one modular Git repository. Its top-level ownership and
dependency rules are explicit:

| Tree | Ownership and allowed dependencies |
| --- | --- |
| `src/` | Recovery runtime only; it must not depend on `build/` or know how its WIM was assembled. |
| `build/` | Windows/ADK host tooling; it may consume project-owned runtime, plugin, schema, configuration, and launcher payloads. Build-only code is not copied into WinPE. |
| `plugins/` | Official plugins and future SDK contracts; plugins may use only documented public runtime contracts/services, never build code or private implementation details. |
| `schemas/` | Shared machine-readable persistence and exchange contracts. |
| `tests/` | Unit, contract, Windows/ADK integration, and WinPE boot-qualification tests. Test helpers are not runtime payload. |
| `docs/` | Architecture, safety, build, developer, and technician guidance. |

These boundaries keep the runtime independent of artifact assembly and allow
builder or plugin ownership to move later without redesigning runtime
contracts. Such a move is not planned now. Dependencies flow from host-side
build tooling toward payloads; never from runtime back toward the builder.

## Runtime boundaries

`src/` is the only authoritative runtime source tree. Build tooling, tests,
documentation, and CI remain top-level. Generated WIM/ISO files and locally
supplied Microsoft or OEM inputs are never runtime source.

The dependency direction is deliberately one-way:

```text
TUI launcher / CLI / plugins / automation
        |
        v
Command layer
        |
        v
Core services
        |
        v
Imaging / Storage / Drivers / Boot / Network
        |
        v
Capability providers and native Windows tools
```

The PowerShell-driven, console-hosted TUI launcher and CLI must share commands,
planning, validation, and safety. They may not invoke DISM, storage cmdlets,
`bcdboot`, DiskPart, or SMB commands directly. Build-time WIM servicing remains
under `build/` because it runs on a dedicated, supported Windows/ADK host, not
in the recovery runtime. The TUI is a presentation layer only; selecting it
does not change product commands.

The command layer consumes an explicit `PlatformContext`, returns normalized
operation results, clones returned data, and strips provider handler
scriptblocks. Its catalog declares command phases and parameters. Validation
delegates cached-state evaluation to a dedicated service. Workflow-specific
simulation commands delegate to planning services and return immutable plans;
they do not authorize or invoke execution. Confirmed capture, deployment,
boot-repair, and initial layout executors plus separate read-only verification
commands are exposed. `storage.inventory` takes a fresh read-only snapshot so
devices that appear after bootstrap are represented; the bootstrap storage
snapshot remains startup evidence. See [shared command surface](command-surface.md).

| Boundary | Current responsibility |
| --- | --- |
| `src/Core/Operations` | JSON-friendly operation, result, error, progress, capability, and provider contracts |
| `src/Commands` | Product-facing, framework-neutral catalog and explicit-context dispatch for every client |
| `src/Tui` | Console input/navigation, view models, command dispatch, and fixed-width ASCII rendering; presentation only |
| `src/Validation` | Pure cached-context prerequisite evaluation and versioned preflight reports |
| `src/Core/Journaling` | Secret-minimized checkpoint state machine and immutable journal snapshot persistence |
| `src/Core/Confirmation` | Content-bound mutation summaries and exact confirmation challenge validation |
| `src/Core/Configuration` | Built-in safe defaults and platform-config schema validation |
| `src/Core/Logging` | Redacted, leveled text logging plus versioned JSON Lines events |
| `src/Imaging/Engine` | Capability checks, provider choice, fallback, and normalized results/errors |
| `src/Imaging/Providers/Dism` | Native WIM inspection plus bounded single-WIM capture and empty-target apply; no repository or workflow ownership |
| `src/ImageManagement` | Image-source validation, file hashes, and external WIM facade |
| `src/Capture` | Bounded single-WIM capture planning/execution, read-only verification and evidence; the TUI orchestrates verified publication within one review/approval |
| `src/Deployment` | Guarded existing-layout UEFI deployment and separate Windows-volume restore APIs, empty-target apply, evidence and offline verification |
| `src/Restore` | Read-only volume-capture source inspection and restore preparation; partition replacement and reuse of guarded layout execution for whole-disk restore |
| `src/MachineRecovery` | Read-only full-machine source assessment and partition-content blueprint; no capture/restore mutation or publication authority |
| `src/MachineRecovery/Prime.MachinePreparation` | Fresh source/GPT/repository binding and aggregate capacity checks; detached preparation record, no staging or execution authority |
| `src/Storage/Prime.GptLayout` | Read-only native GPT reconstruction metadata bound to before/after discovery; no caller-selected IOCTL or write access |
| `src/Storage/Prime.DiskWipe` | Independent WinPE-only quick partition clear with reviewed disk identity, shared confirmation, fresh native checks, journal and post-rescan RAW verification; no DISM/MRIMG dependency |
| `src/BootRepair` | Bounded diagnosis, immutable planning, confirmed one-stage BCDBoot execution, and separate read-only verification |
| `src/Layout` | Exact GPT/UEFI planning, guarded EFI/MSR/Windows execution, and read-only verification |
| `src/Repositories/Prime.Repositories` | Bounded repository-marker discovery and disposable Image Set catalogs |
| `src/Repositories/Prime.RepositoryLifecycle` | Provider-bound publication, trash, and restoration plans with confirmed filesystem execution |
| `src/Environment`, `Storage`, `Networking`, `Drivers`, `Diagnostics` | Capability discovery, explicit provider state, SNTP time validation, and bounded runtime driver recovery with post-load verification |
| `src/Qualification` | Runtime/discovery evidence collection and read-only structured regression comparison |
| `src/Bootstrap` | Ordered initialization and construction of `PlatformContext`, including trusted embedded runtime identity when present |
| `launcher/` | Thin shell-safe bootstrap, best-effort console sizing, TUI handoff, and retained PowerShell/CLI fallback; no workflow behavior |
| `build/` | Windows/ADK preflight and confirmed staged-WIM assembly |
| `broker/` | Source for the EVAC Scout elevation broker: an installable SYSTEM-run service `build/*.psm1` uses for every DISM mount/service/inspect operation, so builds need no elevated session |
| `plugins/` | Official plugin source and public-contract consumers; currently a reserved boundary |

`build/Scout.BuildPlanning.psd1` owns build profiles and read-only build-plan
construction; runtime modules do not depend on build code. `build/*.psm1`
inspects and mounts WIMs through `Scout.BuildElevationBroker` (the
[`broker/`](../broker/README.md) client), not the elevated `Get-WindowsImage`
cmdlets ImageManagement's own contract wraps for runtime callers. Runtime WIM
inspection remains routed through Imaging, so provider details do not leak
upward there either.

## Core contracts

Contracts use ordered `PSCustomObject` values and primitive fields compatible
with Windows PowerShell 5.1 and `ConvertTo-Json`. Persistable operation plans,
results, errors, and progress records carry independent schema identifiers and
versions. A mutating plan must bind a provider ID and consecutively enumerate
at least one bounded mutation; a read-only plan cannot enumerate mutations.
Their schemas and invariants are documented in
[core operation contracts](operation-contracts.md). Read-only imaging calls may
fall back to another compatible provider; a mutating call never does so after
planning. Unknown progress is represented by null percentages, never invented.

Cancellation states are `Running`, `CancellationRequested`, `Cancelling`, and
`Cancelled`. Capabilities advertise `Safe`, `StageDependent`, or
`NotSupported` cancellation. Force-killing DISM is not a normal strategy.

Core Operations also owns the canonical SHA-256 operation-plan fingerprint.
Confirmation challenges and journals use this single implementation. Clients
return the exact simulated plan for challenge creation; neither the launcher
nor command layer retains hidden plan authority.

## PlatformContext and configuration

Bootstrap produces a versioned context with a session ID and read-only
Environment, Storage, Networking, Providers, Diagnostics, Repositories, and
PlatformDataCandidates fields. The launcher retains it as its command-host
handoff. Startup does not select a disk, inspect images deeply, authenticate,
mount SMB, unlock credentials, probe the Internet, or mutate anything.

Configuration precedence is built-in safe defaults, a technician-selected
`PlatformData` configuration, then session overrides. Only built-in defaults
and the bundled versioned configuration exist today. A future persistent
layout is:

```text
PlatformData/
|-- platform-data.json
|-- config/platform.json
|-- credentials/
`-- logs/
```

Multiple identities require technician selection and are never merged.
Credentials are references only; vault cryptography remains deferred until the
required APIs are verified in the supported WinPE image.
The persisted JSON shape is defined by
[`schemas/platform-config.schema.json`](../schemas/platform-config.schema.json);
the bundled PowerShell data file uses the same schema identity and version.

## Image Sets and repositories

A repository marker is stored at `EvacImages/repository.json`. Discovery
checks only that known location beneath technician-supplied roots (or directly
inside an explicitly supplied `EvacImages` path); it never recursively
crawls a volume. A native Image Set has a permanent UUID and is published as:

```text
EvacImages/<ImageSetId>/
|-- manifest.json
|-- metadata.json
|-- checksums.json
|-- layout.json
|-- images/windows.wim
`-- signatures/
```

`manifest.json` is immutable provenance; catalog metadata is editable. Each
persisted JSON format has its own schema version. Platform version and data
schema versions are independent. Transforming an Image Set creates a new UUID
and derivation record rather than silently migrating in place.

Repositories have a persistent UUID and `repository.json`. Discovery checks
known markers on attached volumes rather than recursively crawling disks.
Image Sets are the source of truth; any catalog is disposable. Publication is
staged under `EvacImages/.staging/<OperationId>` and becomes discoverable
only by atomic rename or a `COMMITTED` marker. Crash-state staging is preserved.
Normal deletion moves to repository-local `.trash/<ImageSetId>`.

The read-only repository foundation implements marker discovery and immediate
child classification as `Available`, `Incomplete`, `Corrupt`,
`UnsupportedFormat`, `Unverified`, or `Quarantined`. It reads declared file
sizes and recorded checksums but does not hash or deeply inspect WIM content
during catalog browsing. Unknown schema versions remain visible as unsupported
rather than being silently migrated. See
[image repositories](image-repositories.md) and
[ADR 0005](decisions/0005-image-repository-catalog.md).

Repository mutation is isolated from discovery. The built-in
`builtin.repository-filesystem` provider advertises staged publication,
recoverable trash moves, and exact restoration. All use versioned core operation
plans, exact UUID
and path binding, high-impact `ShouldProcess`, a matching plan-ID confirmation,
and immediate repository/content revalidation. Permanent deletion is not a
provider capability. See
[ADR 0006](decisions/0006-repository-lifecycle.md).

PowerShell is mandatory platform infrastructure, not a plugin or an optional
convenience. Runtime modules may rely on the supported profile providing the
Windows PowerShell 5.1-compatible baseline, WMI/CIM, Storage cmdlets, and DISM
cmdlets. Runtime code remains Windows PowerShell 5.1 compatible unless an
accepted architecture decision changes that baseline.

Broader capture modes, WinRE layout mutation, expanded BitLocker support,
permanent deletion and public plugin contracts remain deferred. Capture,
deployment, restore, boot-repair and layout executors are confirmation-gated
shared commands. The Capture TUI orchestrates staged capture, read-only
verification, evidence and publication within one reviewed approval, as detailed
below. Plans/challenges remain local to the interaction; the presentation layer
invokes no native storage or imaging tool. The complete verification result is
passed to evidence planning; publication uses the plan returned by successful
evidence persistence.
The Deployment TUI consumes the same local confirmation-review helper,
delegates mutation to `deployment.execute`, and passes the returned plan to
`deployment.verify`. The presentation layer neither clears target content nor
interprets structural verification as successful Windows boot.
The layout executor refuses unsafe or changed target state and supports exact
EFI/MSR/Windows layouts. Their accepted constraints are described in
[offline deployment planning](deployment-planning.md),
[boot-repair planning](boot-repair-planning.md),
[bare-metal layout planning](layout-planning.md), and
[operation journals](operation-journals.md). Shared approval rules are in
[operation confirmation](operation-confirmation.md). They are summarized in
[safety](safety.md) and [roadmap](roadmap.md). See
[ADR 0002](decisions/0002-imaging-provider-architecture.md) and
[ADR 0003](decisions/0003-canonical-runtime-tree.md).

### Capture update (2026-10-11)

The Capture page displays one review of the selected Windows source and stable
identities, repository, staging writes (including disk-backed DISM scratch and
diagnostics), verification/checksum/evidence writes, and final publication path.
One affirmative `Y` or `yes` starts the sequence; other input cancels before
capture. No exact phrase needs to be typed by the technician.

Shared services still enforce content-bound challenges, fresh storage identity
validation, immutable plans and checkpoint journals. The TUI uses those service
challenges internally only within the approved capture sequence. Verification,
evidence and publication plans must match the approved capture operation,
ImageSetId, repository and paths. Verification must pass before evidence is
recorded, and evidence must succeed before publication. Failures stop the
sequence and preserve staging without retry. No approval or challenge is saved
in TUI state. DISM uses scratch storage and a persistent native log beneath the
owned staging directory. Capture failures also retain `capture-failure.json`
and show technical details in the result and analytics history.

Automatic boot time sync update (2026-10-11): networking module initialization performs SNTP
immediately when a network is detected and retries one
failed lookup. Validated large date offsets are allowed without a menu action.
Offline or unreachable time servers leave timestamps untrusted and recovery
continues. Included and native-qualified in CaptureReady; see
docs/qualification/2026-10-11-capture-ready.md.

Eastern timezone default (2026-10-11): the boot profile uses Windows timezone
Eastern Standard Time with normal DST rules. One unambiguous offline Windows
timezone corrects that default when different, independently of network UTC
synchronization. When there is no single offline Windows installation, the zone the
network reports for the connection is used instead (2026-10-14): a bounded HTTPS
lookup against a public IP-location service (`ipwho.is`, then `ipinfo.io`) returns an
IANA zone that is mapped to a Windows zone from a built-in table. The service sees only
the connection's public IP address, nothing from this machine, and nothing is logged.
Priority is offline Windows, then network location, then the Eastern default, which
also applies when the lookup is disabled (`NetworkTimeZoneLookupEnabled`), fails, or
reports an unmapped zone. Home shows `Zone source`. Timezone selection never derives or
sets UTC. Included and native-qualified in CaptureReady (offline and default rules);
the network lookup is included in later NetZone/OverwriteRestore builds,
but its distinct timezone-selection behavior still needs retained evidence.

Capture priority (2026-10-11): the TUI defaults to Speed (DISM None), with Balanced (Fast) and Maximum (Max) options bound into the capture plan. See docs/capture-priority.md. Included in CaptureReady.
Capture progress (2026-10-11): shared Core/Progress helpers display inspection heartbeats and measured SHA-256 byte progress while operations and confirmations remain on the calling thread. See docs/capture-progress.md.

Restore source inspection is isolated under src/Restore and consumes public
repository, progress, storage and imaging services. Separate public Restore APIs
share private application machinery in Deployment modules, preserving operation
and capture-type boundaries. The TUI offers numbered target choices and one Y/N
review. In addition to the default empty prepared target, Restore can format one
selected Windows partition or wipe/rebuild a selected disk before restore.
`Prime.RestorePreparation` checks image integrity/capacity before erase,
plans/journals partition formatting, delegates whole-disk mutation to the
existing layout executor and assigns checked access paths. Internal service
challenges preserve exact plan/identity binding within the approved sequence.
The standalone Boot Repair and Bare-Metal Layout TUI pages remain planning-only.
Diagnostics and journals remain outside published images. See
[ADR 0010](decisions/0010-restore-target-preparation.md) and the
[restore contract](volume-restore.md) for boundaries and outstanding boot
qualification.


Mounted EFI read-only assessment: WinPE can omit the partition IsReadOnly value
for a mounted FAT32 EFI volume. Storage then reads GetVolumeInformationW flags
through the native volume GUID path; FILE_READ_ONLY_VOLUME supplies the boolean.
Missing or failed native results remain unknown and block Restore. Disk-level
read-only checks are independent. Discovery performs no test writes.
Reference: https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-getvolumeinformationw

## Optional browser capability

`src/Browser` owns explicit package verification and native Chromium launch.
The command layer exposes `tools.browser` (optional explicit `ProfileRoot`), read-only `tools.browser.profiles` and mutating `tools.browser.profile.create`; the console TUI remains the launcher.
Build planning accepts an optional bundle without coupling bootstrap to browser
state. Profiles live outside the immutable package, in runtime temporary storage or an explicitly selected `EvacBrowser` folder on another drive.
The optional, source-built PDH adapter is local to the browser package and
reports performance counters unavailable. A pinned compatibility profile binds
it to the reviewed Chromium DLL and selects software desktop-output arguments.
It changes no System32 files or bootstrap state. Its Windows-only C compilation
is separate from cross-platform repository and PowerShell validation.
See [portable Chromium](portable-chromium.md).

## Builder process boundary

The 1.2.6 release's Windows-subsystem launcher starts the existing UI in
Windows PowerShell 5.1 without a console and with the caller's token. It resolves
the shell beside its executable; it cannot select another script or downloaded
payload. It introduces no new GUI framework or privilege broker.

The Builder window loads shell modules from `BuilderRoot` only. A separate
unelevated Windows PowerShell inspection process imports the selected script
set's build modules; the build process runs its entry point with explicit
`PlatformRoot`. Installed copies select verified approved release sets with current/previous
fallback and an installed baseline; source checkouts keep their local set.
Bundle discovery and writable data locations stay anchored to the Builder
installation/data root. See [build design](build.md) for the contract.

## VHDX physical restore boundary

The initial [VHDX restore service](vhdx-restore.md) owns its explicit source and
hardware-bound destination plan, read-only source custody and native logical copy.
Commands/TUI only orchestrate selection, review and execution. Runtime raw writes
require WinPE, matching capacity/sectors and target-bound confirmation. Neither
WIM deployment nor the Builder's fixed DISM broker executes this restore. A
future host qualification broker is restricted to its own disposable files and
read-only image attachment; it must not accept raw disk targets or writable scripts.

## Optional native WLAN source boundary

Builder's default-off Wi-Fi option replaces only the source-image selection.
The MSI compiles a fixed-purpose, no-argument helper pinned to the enrolled servicing broker; it reads
trusted registered local WinRE and writes protected local staging. The ordinary
worker services a disposable copy. The existing fixed startup operation gains
only a Boolean copied-shell suppression option. No GUI framework, persistent
source service or general privileged command path is introduced. See
[Wi-Fi support](wlan-support.md) for trust checks and qualification gaps.
