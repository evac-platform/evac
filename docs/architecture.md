# Architecture

## Runtime boundaries

`src/` is the only authoritative runtime source tree. Build tooling, tests,
documentation, and CI remain top-level. Generated WIM/ISO files and locally
supplied Microsoft or OEM inputs are never runtime source.

The dependency direction is deliberately one-way:

```text
TUI / CLI / future GUI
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

The future TUI and CLI must share commands, planning, validation, and safety.
They may not invoke DISM, storage cmdlets, `bcdboot`, or SMB commands directly.
Build-time WIM servicing remains under `build/` because it runs on the build
host, not in the recovery runtime. The launcher framework remains undecided.

| Boundary | Current responsibility |
| --- | --- |
| `src/Core/Operations` | JSON-friendly operation, result, error, progress, capability, and provider contracts |
| `src/Core/Configuration` | Built-in safe defaults and platform-config schema validation |
| `src/Core/Logging` | Redacted, leveled session logging |
| `src/Imaging/Engine` | Capability checks, provider choice, fallback, and normalized results/errors |
| `src/Imaging/Providers/Dism` | Native `Get-WindowsImage` details and WIM metadata normalization |
| `src/ImageManagement` | Image-source validation, file hashes, external WIM façade, and legacy build-plan API |
| `src/Environment`, `Storage`, `Networking`, `Drivers`, `Diagnostics` | Read-only capability discovery |
| `src/Bootstrap` | Ordered initialization and construction of `PlatformContext` |
| `launcher/` | Shell-safe entry and retained context handoff |
| `build/` | Windows/ADK preflight and confirmed staged-WIM assembly |

The remaining build-profile and build-plan public functions in
`src/ImageManagement` are compatibility debt. They are build-facing and will
move to `build/` after the current entry points can import the new module
without disrupting the qualified build sequence. Runtime WIM inspection is
already routed through Imaging; provider details do not leak upward.

## Core contracts

Contracts use ordered `PSCustomObject` values and primitive fields compatible
with Windows PowerShell 5.1 and `ConvertTo-Json`. Persistable operation plans,
results, errors, and progress records carry independent schema identifiers and
versions. A mutating plan must bind a provider ID. Read-only imaging calls may
fall back to another compatible provider; a mutating call never does so after
planning. Unknown progress is represented by null percentages, never invented.

Cancellation states are `Running`, `CancellationRequested`, `Cancelling`, and
`Cancelled`. Capabilities advertise `Safe`, `StageDependent`, or
`NotSupported` cancellation. Force-killing DISM is not a normal strategy.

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

A native Image Set has a permanent UUID and is published as:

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

Capture, deployment, layout reconstruction, BitLocker handling, repositories,
plugins, commands, and TUI implementation are not part of this foundation
branch. Their accepted constraints are summarized in [safety](safety.md) and
[roadmap](roadmap.md). See [ADR 0002](decisions/0002-imaging-provider-architecture.md)
and [ADR 0003](decisions/0003-canonical-runtime-tree.md).
