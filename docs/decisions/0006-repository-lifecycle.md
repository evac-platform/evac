# ADR 0006: Guarded repository publication and trash lifecycle

- Status: Accepted
- Date: 2026-09-03

## Context

Catalog discovery needs a mutation boundary that cannot expose partial Image
Sets or silently destroy published content. Publication may run on filesystems
with or without reliable atomic directory rename. Normal deletion must remain
recoverable, and an approved plan must not be reusable against a changed
repository or different Image Set.

## Decision

Mutation is implemented in `Recovery.RepositoryLifecycle`, separate from the
read-only repository module. The built-in provider identity is
`builtin.repository-filesystem`. It advertises `PublishImageSet`,
`TrashImageSet`, and `RestoreImageSet`; permanent deletion is not supported.

Both operations use the common versioned operation-plan contract and bind the
repository UUID, ImageSetId, publication mode, and derived paths. Execution
uses high-impact `ShouldProcess`, requires an exact plan-ID confirmation, and
revalidates identities and paths immediately before mutation.

Publication requires a verified set under
`.staging/<CaptureOperationId>`. Planning hashes every staged file and validates
recorded checksums. Execution repeats those checks. Atomic repositories rename
the directory. Commit-marker repositories copy the exact snapshot, verify the
copy, and write `COMMITTED` last. Failed/uncommitted copies and the original
staging data are preserved for inspection; they are never automatically
resumed or published.

Trash moves only a published, identifiable Image Set to
`.trash/<ImageSetId>` on the same repository. Existing destinations, changed
manifest identity, unsafe state, and reparse-point trash roots fail closed.

Restoration is a separate plan and confirmation. It moves only the exact
`.trash/<ImageSetId>` back to its canonical repository path after revalidating
repository identity, publication mode, manifest hash, the complete file
snapshot, recorded checksums, destination absence, and any required
`COMMITTED` marker. It never chooses a replacement identity or overwrites an
existing published directory.

## Consequences

Normal publication cannot overwrite a current or previously trashed permanent
UUID. Marker-mode success intentionally leaves staging content for a later,
separately designed cleanup workflow. Corrupt or unsupported sets require
manual inspection rather than a broad deletion escape hatch. Permanent
deletion remains intentionally unsupported.
