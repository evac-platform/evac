# Shared command surface

`Recovery.Commands` is the product-facing orchestration boundary. The CLI,
TUI, future GUI, plugins, and automation are clients of the same catalog and
dispatcher. The current launcher only boots the runtime, retains an explicit
`PlatformContext`, and makes the catalog available; it is not a product UI or
a framework commitment.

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
| `platform.status` | Inventory | Returns session, cached environment, and module availability. |
| `storage.inventory` | Inventory | Returns a detached copy of cached storage discovery. |
| `network.inventory` | Inventory | Returns a detached copy of cached network discovery. |
| `diagnostics.inventory` | Inventory | Reports whether diagnostics are enabled and returns cached data. |
| `imaging.providers` | Inventory | Returns provider metadata without executable handlers. |
| `platform.preflight` | Validation | Validates cached WinPE, PowerShell, storage, and imaging-provider prerequisites. |

`platform.preflight` delegates to `Recovery.Validation`. That service evaluates
only supplied cached state and returns a versioned preflight report. It performs
no host discovery, network access, planning, simulation, or mutation. Failed
required checks become normalized validation errors in the command result.
The persisted report shape is defined by
[`preflight-report.schema.json`](../schemas/preflight-report.schema.json).

Simulation and execution commands are intentionally not exposed yet. Their
request contracts must preserve explicit target identity, immutable plans,
provider binding, and the existing confirmation boundary before they are added.
