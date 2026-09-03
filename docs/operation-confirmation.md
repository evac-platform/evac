# Content-bound operation confirmation

`Recovery.Confirmation` creates and verifies confirmation challenges for
provider-bound mutating operation plans. It does not invoke an operation.

A challenge binds all of the following:

- the operation ID, type, and provider;
- a SHA-256 fingerprint of the complete displayed plan;
- a structured summary of every mutation, target, and declared effect;
- the plan warnings and risk tier; and
- one exact, case-sensitive confirmation phrase.

Plans declaring `DestroysAllExistingData` are classified `DiskDestructive`;
other mutating plans are `HighImpact`. A workflow-specific phrase such as
`ERASE <TargetDiskStableId>` or `REPAIR BOOT <DiskStableId>` is retained. When
a workflow has no stronger phrase, the challenge uses
`CONFIRM <OperationId>`.

`Test-RecoveryOperationConfirmation` returns true only when the challenge is
supported, the challenge and supplied confirmation both name the same plan,
the plan fingerprint is unchanged, the challenge phrase was not altered, and
the technician text exactly matches. Every mismatch throws and there is no
force or case-insensitive bypass.

Confirmation is necessary but insufficient for execution. The executor still
must revalidate provider, source, target, and environmental state immediately
before the first mutation. The persisted challenge shape is defined by
[`schemas/confirmation-challenge.schema.json`](../schemas/confirmation-challenge.schema.json).
