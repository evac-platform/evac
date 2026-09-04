# ADR 0002: Capability-based imaging providers

- Status: Accepted
- Date: 2026-09-03

## Decision

Imaging providers advertise identity, version, constraints, and small named
capabilities rather than implementing one monolithic interface. The Imaging
Engine validates requests, selects compatible providers, invokes capability
handlers, and translates results and failures into core contracts.

DISM is the first provider. Its native commands and output normalization stay
inside `src/Imaging/Providers/Dism`. ImageManagement and presentation layers
must not parse DISM output. Read-only operations can try another compatible
provider after failure. Mutating plans bind `ProviderId`; execution rejects an
unbound plan and cannot silently switch providers after approval.

The implemented capabilities are read-only `InspectWim` and mutating
`CaptureOfflineWindows` for an explicit single-WIM destination. Capture staging,
metadata, journaling, verification handoff, publication, and cleanup remain
workflow-service responsibilities. Apply remains intentionally absent. SHA-256
remains a generic ImageManagement utility.

## Consequences

Provider-specific errors retain provider identity and technical detail while
callers receive stable categories and codes. Progress and cancellation are
provider-neutral. New providers can implement only supported capabilities.
Windows/ADK integration is still required to qualify the DISM adapter.
