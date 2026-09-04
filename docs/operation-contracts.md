# Core operation contracts

`Recovery.Core` owns the JSON-friendly contracts shared by command hosts,
capability modules, providers, logging, and journals. The records remain plain
ordered PowerShell objects compatible with Windows PowerShell 5.1.

## Plans

Every operation plan has a non-empty UUID and an operation type. A mutating
plan must bind a syntactically valid provider, declare at least one mutation,
and number mutations consecutively from one. Each action uses a bounded machine
name. A read-only plan cannot declare mutations. These invariants are enforced
centrally rather than relying on individual workflow modules.

The plan does not itself authorize execution. Workflow-specific confirmation,
identity revalidation, cancellation, and verification contracts still apply.
Command-surface simulation returns these plans as detached result data. The
simulation command is non-mutating even when the plan describes mutations, and
successful simulation grants no execution authority.

`Get-RecoveryOperationPlanFingerprint` is the canonical plan-custody hash used
by confirmation and journaling. It hashes the complete JSON-friendly plan at
the contract's fixed serialization depth. A changed plan therefore cannot use
an earlier challenge or journal lineage.

## Results, errors, and progress

Results and progress records bind a non-empty operation identity. Progress can
remain indeterminate; percentages are never inferred and, when supplied, must
be between zero and one hundred. Errors preserve normalized category, severity,
stage, provider identity, retryability, and suggested-action fields.

Persisted shapes are independently versioned:

- [`operation-plan.schema.json`](../schemas/operation-plan.schema.json)
- [`operation-result.schema.json`](../schemas/operation-result.schema.json)
- [`operation-error.schema.json`](../schemas/operation-error.schema.json)
- [`operation-progress.schema.json`](../schemas/operation-progress.schema.json)

Schema versions are independent from module and platform release versions.
