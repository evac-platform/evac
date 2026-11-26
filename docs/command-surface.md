# Shared command surface

`restore.efi.simulate` plans creation of a missing EFI partition for an explicitly
selected Windows restore target, using a free extent or a reviewed shrink of an
empty Windows partition. `restore.efi.execute` requires exact plan-bound
confirmation, fresh identities/geometry, and an empty target. It formats only
the new partition and reuses guarded access-path assignment. Existing EFI is
handled by selection/access-path commands; it is never reformatted by this flow.

Queued restore optimization: `restore.inspect` and `restore.simulate` accept an
optional `VerificationAttemptId`. Only a live restore-module attempt can reuse
an image hash or WIM size inspection; arbitrary or serialized IDs fall back to
fresh validation. The TUI owns the attempt lifecycle and releases it on all exit
paths. This ID is not an authorization token, and no file handle is serialized.

`Recovery.Commands` is the product-facing orchestration boundary. The CLI,
TUI, plugins, and automation are clients of the same catalog and dispatcher.
The launcher boots the runtime, retains an explicit `PlatformContext`, and
hands it to the presentation-only `Recovery.Tui` module. The initial TUI wires
status/inventory pages, explicit image-repository catalog browsing, the
analytics dump, diagnostic shells, and automatic runtime-driver recovery; its
remaining destinations do not invent
workflow state or bypass this command boundary. `-NoTui`, or a TUI
initialization failure, retains the basic PowerShell command fallback.
The generated WinPE startup keeps its initialized PowerShell process alive, and
the launcher exposes the explicit `$PlatformContext` and `$CommandCatalog` in
that process. A new process is supported by dot-sourcing
`launcher/Start-Recovery.ps1 -NoTui`, which reconstructs state through the same
read-only bootstrap rather than relying on parent-process variables.

Command delivery follows this sequence:

1. read-only inventory and status;
2. validation and preflight;
3. non-executing simulation;
4. confirmed execution through service modules; and
5. rollback where the underlying operation supports it.

The catalog records each command's phase, category, mutation flag, and declared
parameters. Undeclared parameters are rejected. Every invocation requires an
explicit, versioned PlatformContext and returns the common operation-result
contract. Command handlers do not invoke native Windows tools directly.

## Current commands

| Command | Phase | Behavior |
| --- | --- | --- |
| `machine.capture.prepare` | Inventory | Combines fresh source assessment, native GPT metadata and exact repository UUID/path/disk/partition selection, validates aggregate estimated capacity and rejects changed bindings. No staging or capture approval. See [preparation](machine-capture-preparation.md). |
| `storage.gpt-layout` | Inventory | Reads Windows-reported GPT GUIDs, usable bounds, names and full attributes for one explicit stable disk identity; requires matching discovery before/after the native query. No mutation authorization. See [GPT inspection](gpt-layout-inspection.md). |
| `machine.capture.assess` | Inventory | Uses fresh protected storage and Windows discovery to assess an explicitly selected disk/Windows partition; returns every partition, content requirements and blockers. Never creates a backup or authorizes mutation. See [machine recovery](machine-recovery.md). |
| `platform.status` | Inventory | Returns session, cached environment, and module availability. |
| `windows.installations` | Inventory | Fresh Windows discovery with disk/partition identities, sizes, accessibility, and running-environment exclusion; includes its detached storage snapshot. |
| `storage.inventory` | Inventory | Takes and returns a fresh detached disk, partition, and volume inventory. |
| `network.inventory` | Inventory | Reports successful invocation separately from adapter/IP capability state and returns cached discovery. |
| `drivers.inventory` | Inventory | Reports installed driver packages from PowerShell DISM/`dism.exe`, detected devices from PnP/CIM, and technician `drvload` capability as separate provider states. |
| `drivers.offline.discover` | Inventory | Discovers offline Windows installations, reads their `DriverStore\\FileRepository` INF metadata, and ranks only compatible `Class=Net` packages with exact hardware-ID matches first. |
| `drivers.auto.recover` | Execution | Targets recovery-relevant ProblemCode 28 devices, searches discovered offline Windows Driver Stores, tries each ranked compatible INF once, rescans PnP, and stops only when actual device state becomes functional or candidates are exhausted. With `SearchRoot` (a path on a freshly listed drive) it searches that location recursively instead of offline Windows; see [external driver search](external-driver-search.md). |
| `drivers.external.sources` | Inventory | Lists lettered drives other than the runtime drive, with USB/external media first. Read-only; never selects a drive. |
| `drivers.external.search` | Inventory | Recursively searches one freshly listed drive for INFs matching devices missing drivers (including storage controllers) and ranks them. Read-only; loads nothing. |
| `drivers.load.simulate` | Simulation | Hashes one explicit INF or top-level INF files from one technician-selected directory; optional hardware IDs produce diagnostic match/no-match evidence and never auto-select. |
| `drivers.load.execute` | Execution | Revalidates the exact INF paths and hashes, validates the content-bound exact confirmation, then invokes `drvload` for the active WinPE session. |
| `restore.macrium.execute` | Execution | WinPE only. Revalidates the exact plan and confirmation, checks every image block, clears the selected disk, writes partitions then the partition table, and reads every block back. See [Macrium Reflect image restore](macrium-reflect-image.md). |
| `network.wifi.discover` | Execution | After driver load, rescans PnP, initializes WinPE networking, identifies wireless adapters, and reports whether the current recovery environment exposes WLAN commands. When available it lists visible SSIDs without associating. |
| `network.recover` | Execution | Accepts a successful verified automatic or confirmed explicit driver-load result, rescans PnP, initializes WinPE networking, optionally associates a technician-selected wireless network, renews DHCP, refreshes inventory, tests explicit DNS/connectivity targets, then permits Time to attempt trusted synchronization. |

The technician starts automatic recovery with one yes/no action. The service
freshly selects only ProblemCode 28 devices, ordered network, storage, USB
controller, then optional other devices. Already-working adapters such as a
Realtek USB GbE interface are excluded. A loaded-but-inactive or unassociated
Wi-Fi interface is not treated as a missing driver. For every target, exact
hardware-ID matches rank above compatible IDs and prefixes; matching class,
native architecture, driver date/version, installation and path break ties.
Each INF is hash-checked immediately before `drvload`, attempted once, followed
by PnP rediscovery and a fresh device query. Exit code zero alone is not success.
The service proceeds to the next candidate until ProblemCode clears and the
device starts, or the ranked list is exhausted. Full ranking and attempts are
retained in analytics while the TUI shows compact progress/results.

This runtime-only action cannot write disks or persist into offline Windows, so
it does not use destructive-operation wording, plan challenges, typed phrases,
or per-INF prompts. Strong confirmation remains unchanged for formatting,
repartitioning, image application, and other data-loss operations. The older
explicit external-INF path remains available as fallback and retains content
hash revalidation.
| `diagnostics.inventory` | Inventory | Reports successful invocation, profile/module state, and cached diagnostics separately. |
| `imaging.providers` | Inventory | Returns provider metadata without executable handlers. |
| `images.repositories` | Inventory | Discover repository markers at known roots on freshly inventoried connected partitions, with stable identities and readable current paths; no recursive scan or mutation. |
| `images.catalog` | Inventory | Reads the disposable catalog from one explicit repository path without recursive discovery, image hashing, or mutation. |
| `images.layout` | Inventory | Reads the validated layout document for one explicit available Image Set. |
| `restore.inspect` | Inventory | Reads and hashes one volume-capture image, runs native WIM inspection and reports the free space its restore needs. Read-only; run before anything is erased. |
| `restore.targets` | Inventory | Lists the disks that could be wiped and the Windows partitions that could be formatted for a restore, with the reason every other one is excluded. Never selects a target. |
| `restore.macrium.images` | Inventory | Searches connected drives (root and two folder levels) for Macrium Reflect `.mrimg` files and lists them; never selects one. |
| `restore.macrium.inspect` | Inventory | Reads one explicit `.mrimg`, checks its index checksum and reports its disk layout; `Full` also decodes and checks every block. Read-only. |
| `restore.macrium.targets` | Inventory | Lists disks a `.mrimg` could be restored to and why every other disk is excluded. Never selects a target. |
| `analytics.destinations` | Inventory | Takes a fresh storage snapshot and returns explicitly identified external paths eligible for analytics output. |
| `analytics.dump` | Tool | Runs the existing discovery collector plus selected parameterless read-only commands and writes timestamped JSON/text at an explicit validated destination. |
| `platform.preflight` | Validation | Validates cached WinPE, PowerShell, storage, and imaging-provider prerequisites. |
| `platform.diagnostic-shell` | Tool | Opens Windows PowerShell through the supported `-NoTui` launcher so it has a fresh PlatformContext and command catalog; typing `exit` returns to the TUI. |
| `platform.command-shell` | Tool | Opens Command Prompt in the platform root with bounded recovery context variables; typing `exit` returns to the TUI. |
| `operation.confirmation` | Validation | Creates a content-bound challenge for the exact returned mutating plan. |
| `boot-repair.diagnose` | Validation | Performs bounded read-only file diagnosis for one explicitly supplied GPT/UEFI disk, Windows partition, and EFI system partition pairing. |
| `capture.verify` | Verification | Read-only validation, provider inspection, and hashing of an exact staged capture. |
| `deployment.verify` | Verification | Read-only structural verification of exact deployment evidence, target identities, Windows files, and UEFI files. |
| `boot-repair.verify` | Verification | Read-only stable-target, UEFI-file, and BCD Windows-loader-reference verification. |
| `layout.verify` | Verification | Read-only exact GPT partition, filesystem, type, and WinRE visibility verification. |
| `capture.simulate` | Simulation | Returns a validated offline capture plan. |
| `restore.macrium.plan` | Simulation | Returns a reviewed plan to restore one `.mrimg` to one explicitly selected whole disk, listing every partition it destroys. |
| `capture.execute` | Execution | Runs an exactly confirmed and freshly revalidated single-WIM Windows-volume capture with immutable journal snapshots and optional stage-boundary cancellation. |
| `deployment.execute` | Execution | Applies a WIM to an explicitly selected empty Windows partition, provisions UEFI boot files, and records bound evidence after exact confirmation and revalidation. |
| `boot-repair.execute` | Execution | Rebuilds UEFI boot files for exactly confirmed and freshly revalidated Windows and system partitions. |
| `layout.execute` | Execution | Clears one exactly confirmed, freshly revalidated disk and reconstructs its EFI/MSR/Windows GPT layout. |
| `capture.evidence.simulate` | Simulation | Returns a plan to persist successful verification evidence. |
| `capture.evidence.execute` | Execution | Re-verifies and records exactly confirmed checksums and passed status. |
| `capture.publish.simulate` | Simulation | Returns a repository publication plan for verified staging. |
| `capture.publish.execute` | Execution | Validates exact confirmation and delegates freshly revalidated publication. |
| `deployment.simulate` | Simulation | Returns a validated existing-layout deployment plan. |
| `boot-repair.simulate` | Simulation | Returns a validated UEFI boot-repair plan. |
| `layout.simulate` | Simulation | Returns a validated bare-metal GPT/UEFI layout plan. |

`platform.preflight` delegates to `Recovery.Validation`. That service evaluates
only supplied cached state and returns a versioned preflight report. It performs
no host discovery, network access, planning, simulation, or mutation. Failed
required checks become normalized validation errors in the command result.
The persisted report shape is defined by
[`preflight-report.schema.json`](../schemas/preflight-report.schema.json).

Simulation commands delegate exclusively to the existing planning services.
The dispatcher allocates the operation identity, rejects missing or undeclared
parameters, and returns a detached copy of the immutable operation plan. A
simulation command itself is non-mutating even when its returned plan describes
destructive execution. Planner rejection becomes a normalized failed result.

The catalog exposes workflow-specific simulation commands instead of a generic
workflow discriminator. This keeps parameter contracts bounded and permits
clients and plugins to request only the workflows they understand.

`capture.verify` accepts only the exact read-only verification plan produced
for a capture. It delegates to `Recovery.CaptureVerification`, uses the imaging
providers already retained in `PlatformContext`, and returns a content-bound
report plus proposed evidence documents. It never writes `checksums.json`,
changes `manifest.json`, or publishes staging.

Capture, deployment, boot-repair, layout, and explicit external driver-plan
execution commands use service-only dispatch. Each requires
the exact immutable plan, content-bound confirmation challenge, matching plan
UUID, and case-sensitive phrase in the same request. Capture, evidence
persistence, and publication are separate commands; success at one stage never
authorizes the next. Capture execution takes its runtime provenance only from
the bootstrap-owned `PlatformContext`, never from client parameters. Workflow
services retain responsibility for immediate
identity/content revalidation and journaling. Capture persists its journal in
operation-owned staging. Deployment returns an in-memory journal because it has
no separately selected safe repository location, and writes only the explicitly
planned evidence marker to the target. Both accept bounded stage-boundary
cancellation and remain unqualified for production recovery use. Layout
execution returns an in-memory reinspection-required journal and rejects WinRE
plans until the required GPT attribute mutation is supported.

Driver loading is enabled in the default WinPE profile because missing NIC or
storage support can otherwise strand a technician. Automatic recovery is
operator-initiated once, bounded to ranked compatible packages, runtime-only,
and verified against fresh device state. External driver subdirectories and
arbitrary removable media are never scanned automatically. Strong destructive
confirmation remains isolated from this low-risk runtime operation.

Physical capture simulation requires explicit source disk/partition and
destination disk/partition stable identities. Planning and execution map both
paths back to those identities, require different physical disks, and require a
writable NTFS destination with conservative free space. Execution repeats the
mapping immediately before creating staging. Disk numbers remain display and
provider inputs only.

## Plan custody and confirmation

The client must return the exact simulation plan to `operation.confirmation`.
The command returns the shared confirmation-challenge contract, including the
canonical SHA-256 plan fingerprint, complete mutation summary, risk tier, and
exact required phrase. It never accepts confirmation text and never executes a
plan. Confirmation text belongs only in the future immediate execution request
so it is not retained as ambient session state.

`Recovery.Core` owns the canonical plan-fingerprint function. Confirmation and
journaling use that same implementation, preventing separate clients or
services from adopting incompatible custody hashes.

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


## Combined capture and restore candidate (2026-10-12)

Separate restore.simulate, restore.execute and restore.verify commands wrap the guarded Windows volume restore APIs. See volume-restore.md. Generalized deployment remains type-restricted.

Restore target preparation adds `restore.reformat.simulate` (read-only plan to format one Windows partition), `restore.reformat.execute` (formats that exactly confirmed partition after fresh stable-identity revalidation) and `restore.target.access-paths` (gives the Windows and EFI partitions a drive letter; letters only). Whole-disk rebuild reuses `layout.simulate` and `layout.execute`. See [ADR 0010](decisions/0010-restore-target-preparation.md).

Standalone `storage.wipe.targets`, `storage.wipe.plan` and `storage.wipe.execute`
power Maintenance & Tools > Wipe Disk. They offer a confirmed quick partition
clear that leaves the selected disk RAW without creating a replacement layout.
Discovery/planning are read-only; execution requires WinPE and an unchanged
reviewed plan. See [Wipe Disk](disk-wipe.md).
