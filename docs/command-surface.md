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
| `operation.confirmation` | Validation | Creates a content-bound challenge for the exact returned mutating plan. |
| `capture.simulate` | Simulation | Returns a validated offline capture plan. |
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

Execution commands are intentionally not exposed yet. Adding them requires an
accepted command contract for plan custody, immediate target revalidation,
confirmation challenges, progress/cancellation, journaling, and service-only
executor dispatch. A successful simulation never authorizes execution.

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
