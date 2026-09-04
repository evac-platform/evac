# Operation checkpoint journals

`Recovery.Journaling` provides a closed, versioned checkpoint state machine for
provider-bound mutating operation plans. Creating and advancing a journal is
in-memory and returns a new value rather than altering the supplied value.

Journals bind the operation identity, type, provider, planned mutation count,
and a SHA-256 fingerprint of the complete plan. They deliberately do not copy
plan parameters, free-form messages, credentials, keys, or arbitrary evidence.
Failure checkpoints accept only a bounded error code.

## State and ordering

The journal enforces this lifecycle:

- `OperationStarted` is first;
- each `MutationStarted` names exactly the next planned sequence;
- `MutationCompleted` must match the active sequence;
- successful completion requires every declared mutation;
- cancellation must be requested before it is recorded as complete; and
- completed, failed, and cancelled states are terminal.

Resume policy is explicit and currently limited to `RestartOnly` or
`ReinspectRequired`. A journal is evidence, not permission to resume, and the
module exposes no resume executor.

## Immutable persistence

`Save-RecoveryOperationJournalSnapshot` writes only beneath an explicit,
existing, non-reparse-point root. Snapshots are stored as
`<OperationId>/<checkpoint-count>.json`. A flushed temporary file is renamed to
the final path, existing snapshots are never overwritten, and each snapshot
after the first requires a same-journal, same-plan predecessor with identical
checkpoint history. Failed pending files are retained for inspection rather
than silently deleted.

The format is defined by
[`schemas/operation-journal.schema.json`](../schemas/operation-journal.schema.json).
Actual recovery executors remain responsible for saving checkpoints at their
defined durability boundaries and for immediate target reinspection.

The initial `WindowsVolumeCapture` executor stores its complete immutable
snapshot chain beneath `.journal/<OperationId>` in the operation-owned staging
directory. This keeps the journal bound to the staged evidence without writing
elsewhere in the repository. Its optional cancellation token is inspected only
at safe stage boundaries; the synchronous imaging provider is allowed to return
before cancellation is finalized, and any partial capture remains staged for
inspection. Cancellation never authorizes resume or publication.

The initial existing-layout deployment executor returns the complete journal
in its operation result but does not persist it implicitly. Persisting outside
the selected targets would require another explicit destination and mutation;
writing it inside either target would blur the displayed mutation summary.
Cancellation after image application or boot-file provisioning therefore
requires full target reinspection and a new plan.

The initial one-stage UEFI boot-repair executor likewise returns its complete
journal in the operation result without inventing an implicit persistence
location. A failed BCDBoot call is terminal for that journal and requires a new
diagnosis, plan, confirmation, and verification.

The initial GPT layout executor also returns its journal in memory. Cancellation
is observed only between native storage commands; after clearing begins, every
cancelled or failed result requires full disk reinspection and a new plan. The
journal never authorizes resumption of a partially constructed layout.
