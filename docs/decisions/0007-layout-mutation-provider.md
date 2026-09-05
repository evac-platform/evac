# ADR 0007: Guarded Microsoft Storage layout provider

- Status: Accepted
- Date: 2026-09-04

## Context

Bare-metal layout plans enumerate disk clearing, GPT initialization, exact
partition creation, formatting, and optional WinRE attributes. Native storage
commands require transient disk and partition numbers, while the product safety
contract permits target selection only by a technician-selected stable identity.

## Decision

Destructive layout orchestration is isolated in `Recovery.LayoutExecution` and
native commands in a `microsoft.storage` provider. The executor accepts only an
exact immutable plan and content-bound confirmation, rediscovers one unique
stable disk identity, reconstructs and fingerprints its complete current
snapshot, and rejects boot, system, read-only, offline, changed, or ambiguous
targets immediately before `ShouldProcess` and mutation.

Disk number is derived only after that match and is passed internally to the
fixed provider. Each displayed mutation must exactly match the planned
partition contract. Created partition objects, rather than drive letters or
enumeration order, are retained under plan-local references and supplied to
format handlers. Every mutation receives journal start/completion checkpoints;
cancellation is honored only between native commands.

Windows Storage initialization may automatically create an MSR partition. The
plan therefore displays a separate normalization mutation after GPT
initialization. That mutation accepts either no partitions or exactly one MSR;
it removes only that returned MSR object and fails closed for every other
post-initialization state before the requested ordered layout is created.

The initial provider supports EFI, MSR, and Windows partitions. Plans containing
WinRE are rejected by execution because the Storage cmdlets do not expose the
complete `0x8000000000000001` attribute operation. A guarded DiskPart adapter is
approved for this exact gap. It must accept high-level intent only, generate a
complete inspectable script, execute behind the storage service, capture output,
and independently verify the exact partition afterward. Generic
technician-authored DiskPart execution remains prohibited.

## Consequences

The provider contains destructive commands but is not exposed directly through
the product command surface. Automated tests mock every provider handler. Real
execution is unqualified and restricted to marked disposable isolated disks.
WinRE layout execution remains planned through the approved guarded DiskPart
adapter; read-only verification already supports its intended end state.
