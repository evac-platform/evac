# Architecture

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
| `src/ImageManagement` | Image-source validation, file hashes, and external WIM façade |
| `src/Capture` | Bounded single-WIM capture planning/execution, read-only verification, and separately confirmed evidence persistence; broader modes remain deferred |
| `src/Deployment` | Guarded existing-layout UEFI planning, empty-target execution, evidence, and separate offline verification |
| `src/BootRepair` | Bounded diagnosis, immutable planning, confirmed one-stage BCDBoot execution, and separate read-only verification |
| `src/Layout` | Exact GPT/UEFI planning, guarded EFI/MSR/Windows execution, and read-only verification |
| `src/Repositories/Recovery.Repositories` | Bounded repository-marker discovery and disposable Image Set catalogs |
| `src/Repositories/Recovery.RepositoryLifecycle` | Provider-bound publication, trash, and restoration plans with confirmed filesystem execution |
| `src/Environment`, `Storage`, `Networking`, `Drivers`, `Diagnostics` | Capability discovery, explicit provider state, SNTP time validation, and bounded runtime driver recovery with post-load verification |
| `src/Qualification` | Runtime/discovery evidence collection and read-only structured regression comparison |
| `src/Bootstrap` | Ordered initialization and construction of `PlatformContext`, including trusted embedded runtime identity when present |
| `launcher/` | Thin shell-safe bootstrap, best-effort console sizing, TUI handoff, and retained PowerShell/CLI fallback; no workflow behavior |
| `build/` | Windows/ADK preflight and confirmed staged-WIM assembly |
| `broker/` | Source for the Codex WinPE elevation broker: an installable SYSTEM-run service `build/*.psm1` uses for every DISM mount/service/inspect operation, so builds need no elevated session |
| `plugins/` | Official plugin source and public-contract consumers; currently a reserved boundary |

`build/Recovery.BuildPlanning.psd1` owns build profiles and read-only build-plan
construction; runtime modules do not depend on build code. `build/*.psm1`
inspects and mounts WIMs through `Recovery.BuildElevationBroker` (the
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

A repository marker is stored at `RecoveryImages/repository.json`. Discovery
checks only that known location beneath technician-supplied roots (or directly
inside an explicitly supplied `RecoveryImages` path); it never recursively
crawls a volume. A native Image Set has a permanent UUID and is published as:

```text
RecoveryImages/<ImageSetId>/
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
staged under `RecoveryImages/.staging/<OperationId>` and becomes discoverable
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

Broader capture modes, existing-Windows replacement, WinRE layout mutation,
BitLocker handling, permanent deletion, plugins, and the full TUI implementation
are not part of this foundation. Initial capture, deployment, boot-repair, and
layout execution are exposed only through confirmation-gated shared commands.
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
