# ADR 0004: Build planning ownership and artifact publication

- Status: Accepted
- Date: 2026-09-03

Naming update (2026-11-30): the module is now
[`build/Scout.BuildPlanning.psd1`](../../build/Scout.BuildPlanning.psd1).
The pre-EVAC name below records the original decision; ownership and runtime
dependency boundaries are unchanged. Current execution is documented in
[build design](../build.md).

## Decision

Build-profile resolution and recovery-WIM plan construction belong to
`build/Recovery.BuildPlanning`, not runtime ImageManagement. Build modules
explicitly import the runtime WIM-inspection contract they consume.

Plans hash every file under the launcher and canonical `src/` payload and
record platform and Git identity. Execution revalidates source payloads before
mutation and mounted payloads before WIM commit. It embeds a versioned runtime
build record. Provenance schema 1.3 records payload hashes, build identity, the
versioned profile, resolved mandatory packages, and plugin identities.

Final WIM, provenance, and checksum files are written to unique adjacent files
and published using same-filesystem atomic rename or replacement. A hash
mismatch leaves the destination unpublished. Existing outputs still require
explicit replacement authorization.

Registered abandoned mounts are reported with exact-path recovery guidance and
are never automatically discarded by preflight.

## Consequences

Runtime modules have no build dependency. Build outputs are less exposed to
partial-copy publication. Atomic operations, DISM mount reporting, embedded
identity, and final artifacts still require Windows/ADK qualification before a
release can claim Level 2.
