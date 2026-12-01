# Content-bound operation confirmation

`Prime.Confirmation` creates and verifies confirmation challenges for
provider-bound mutating operation plans. It does not invoke an operation.

A challenge binds all of the following:

- the operation ID, type, and provider;
- a SHA-256 fingerprint of the complete displayed plan;
- a structured summary of every mutation, target, and declared effect;
- the plan warnings and risk tier; and
- one exact, case-sensitive confirmation phrase.

Plans declaring `DestroysAllExistingData` are classified `DiskDestructive`;
other plans submitted to the confirmation service are `HighImpact`. A
workflow-specific phrase such as
`ERASE <TargetDiskStableId>` or `REPAIR BOOT <DiskStableId>` is retained. When
a workflow has no stronger phrase, the challenge uses
`CONFIRM <OperationId>`.

`Test-PrimeOperationConfirmation` returns true only when the challenge is
supported, the challenge and supplied confirmation both name the same plan,
the plan fingerprint is unchanged, the challenge phrase was not altered, and
the technician text exactly matches. Every mismatch throws and there is no
force or case-insensitive bypass.

Confirmation is necessary but insufficient for execution. The executor still
must revalidate provider, source, target, and environmental state immediately
before the first mutation. The persisted challenge shape is defined by
[`schemas/confirmation-challenge.schema.json`](../schemas/confirmation-challenge.schema.json).

These are shared-service contracts. Current Capture/Restore TUI flows bind a
single complete mutation review to the operator's Y/N decision, then use the
matching internal challenges only for that approved sequence. They do not ask
the operator to type UUID-based phrases or persist an approval for later reuse.
Other API/harness and workflow confirmations retain their documented exact checks.

The technician TUI requests this challenge only for destructive or materially
high-risk operations. Session-only driver loading is modeled as a runtime
mutation for auditing, but is low risk: the technician selects the INF path and
execution proceeds without a destructive-style phrase. Its executor still
re-reads and hashes the exact INF set immediately before `drvload`. Legacy API
callers may supply a challenge and receive the same strict validation.
