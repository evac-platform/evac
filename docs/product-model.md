# Product model: Prime, Scout and Ranger

This page states how the three EVAC components relate and which capture and
qualification rules each host follows. It separates **implemented**,
**planned** and **qualified** so none is read as another. Status reconciled
2026-12-01. Detailed evidence stays in dated
[qualification records](qualification/); the build-out order is in the
[roadmap](roadmap.md).

## One engine, two hosts

**Prime** is the single, shared, capability-driven engine. It owns capture,
verification, restore, repositories, deployment and the image-format modes.
**Scout** and **Ranger** are *hosts* that run Prime; neither owns recovery
logic and neither may fork it.

| Component | Role | Status |
| --- | --- | --- |
| Prime | Shared engine: operation contracts, providers, safety and confirmation rules. Prime TUI is its console interface; Prime GUI is planned only. | Implemented as PowerShell 5.1 modules; the TUI runs today inside Scout. |
| Scout | Lightweight, disposable WinPE host with its build system and WIM/ISO outputs. | Implemented. Exact builds qualified only within their records. |
| Ranger | Persistent, full Windows host on a VHDX the user builds from their own Windows ISO. | **Planned. No implementation.** |

*Capability-driven* means a host does not assume a feature; Prime discovers
what the running host, provider and storage can do and offers or refuses the
operation accordingly. Providers advertise capabilities (including whether
cancellation is `Safe`, `StageDependent` or `NotSupported`), and the command
layer, TUI and any future GUI share one catalog, validation and confirmation
path (see [architecture](architecture.md) and
[command surface](command-surface.md)). Host differences belong behind
capability checks, not in copies of workflow code. Some current modules are
WinPE-only by design (for example Wipe Disk), so a Ranger host must gate them
by capability and must not enable them by default. That gating is design intent,
not existing behavior.

Prime's contracts must stay independent of the disposable and persistent builds.
The dependency direction in [architecture](architecture.md) is unchanged:
`build/` tooling feeds payloads; the runtime never depends on the builder.

## Scout: lightweight WinPE capture

Scout is the disposable environment: boot, work against explicitly selected
storage, and leave nothing behind except what the operator publishes. It
supports two capture families, both of which require an **offline** source, a
fresh stable-identity selection and one reviewed confirmation.

| Capture | Meaning | Engine and TUI status |
| --- | --- | --- |
| **Standard** | The installed Windows is captured as it is: no claim that it was generalized. WIM image sets use `WindowsVolumeCapture`; `PrimeSnapshot` adds a semantic layout. Whole disks can be captured to VHDX (offline used-space, NTFS). | Implemented and exposed in the TUI. Qualification is limited to the recorded cases in the [roadmap](roadmap.md) and [VHDX capture](vhdx-capture.md). |
| **Pre-generalized** | The source was already generalized (Sysprep `/generalize`) by the technician before it was shut down, and is captured as a deployment image (`GeneralizedDeployment`). | Planned and enforced at the engine level: capture planning requires an affirmative technician declaration, and conflicting offline evidence needs a separate explicit override (see [capture planning](capture-planning.md)). Deployment accepts only such sets. **The Prime TUI does not offer a capture entry for it**, and genuine generalized-image deployment and boot remain unqualified. |

Scout never runs Sysprep. EVAC does not treat offline evidence as proof of
generalization; the declaration is the technician's. Ordinary captures are
restored with Restore Windows Volume and are never relabeled to pass the
deployment boundary ([image repositories](image-repositories.md)).

## Ranger: persistent full Windows host

Ranger is a trimmed, persistent Windows installation in a VHDX, built by EVAC's
own DISM-based builder from the user's official Windows ISO (requirements in
the [Ranger builder roadmap](roadmap.md#user-configurable-ranger-vhdx-builder--planned)).
It is a different *host* for the same Prime, so it inherits Prime's safety
rules unchanged: discovery and planning are read-only, destinations are
explicit, and every mutation needs confirmation immediately beforehand.

Ranger is planned to offer:

1. **Standard capture** and 2. **pre-generalized capture**, exactly as Scout
   defines them, through the same Prime contracts. A running Ranger system is
   never captured as its own live source; the source must be a different,
   explicitly selected, offline disk or volume, as in Scout.
3. **Automatic generalized capture**: Prime produces the generalized image
   itself, so the technician does not have to run Sysprep beforehand.
   *Planned; no design has been accepted or implemented.*

### Automatic generalized capture: requirements

Sysprep is destructive to the system it runs on (it removes machine-specific
state and typically ends with the system shut down or unbootable as a
workstation). The source must therefore never be generalized in place.

- **Isolated staged copy.** Prime first copies the explicitly selected source
  into an isolated, disposable staged copy (for example a staging VHDX), and
  Sysprep `/generalize` runs only inside that copy. The source is read through
  the existing offline capture path and is never booted, modified or
  generalized.
- **Explicit selection and review.** The review names the source identity,
  the staged-copy location and size, the destination repository and every
  planned write, including that Sysprep will run on the copy. One affirmative
  confirmation covers the sequence, as for current capture.
- **Provenance.** The resulting Image Set records that EVAC performed the
  generalization on a copy, distinct from a technician-declared
  pre-generalized set. A new manifest field or capture type may be needed; the
  schema change is undecided and must follow the repository's versioning rules.
- **Verification before publication.** The copy's Sysprep result is checked
  and the generalized capture is verified like any other capture. Publication
  is gated on success. A failure preserves the staged copy and logs for
  inspection, publishes nothing and leaves the source untouched.
- **Cleanup is explicit.** Staged copies are disposable, but removal is
  reviewed and confined to Prime-owned staging paths.

Open decisions (not settled here): how the copy is booted for Sysprep (a
Hyper-V VM versus native VHDX boot), capacity and time limits, handling of
BitLocker, drivers and Windows editions that Sysprep refuses, and the exact
Image Set representation. Resolve these in an ADR before implementation.

## Qualification gates for Ranger

None of the following has been performed; they are the acceptance criteria for
Ranger and for automatic generalized capture, and each is a separate gate
recorded in its own dated qualification record. Passing one does not imply
another, and mocked unit tests do not stand in for native evidence.

| Gate | What must be shown |
| --- | --- |
| **Hyper-V boot** | The built Ranger VHDX boots as a Generation 2 Hyper-V guest to a usable desktop with Prime reachable, with build identity and the exact VHDX hash recorded. |
| **Native VHDX boot** | The same VHDX boots natively on disposable physical hardware through the chosen delivery path (currently Ventoy), including the supported Framework Laptop 13 target. A VM result does not cover firmware, storage or driver behavior. |
| **Persistence** | Changes made in Ranger (settings, installed drivers, Prime configuration and evidence, browser profile) survive shutdown and reboot, and the VHDX is not silently reset or reverted. Persistence limits, such as a differencing disk or a read-only host volume, are stated. |
| **Source preservation** | Every capture from Ranger leaves the source as it was: disk and volume state restored, no Sysprep or boot on the source, and a before/after comparison retained. For automatic generalized capture, only the staged copy may change. |
| **Explicit destination validation** | The destination is selected from discovered choices by stable identity, never by drive letter, order or heuristics. Capture refuses the source, the running Ranger volume, boot or recovery media and unmarked or insufficient repositories. |
| **Failure validation** | Injected failures (destination full or removed, Sysprep failure on the copy, cancellation, interruption) preserve the source and staging, publish nothing and report actionable errors. A refusal is proven by a retained negative test, not assumed. |

The only existing related evidence is the operator-reported Hyper-V boot of a
Scout 1.1.1 VHDX *capture* of a Windows disk (see the
[operator report](qualification/2026-11-29-operator-status.md)). That concerns
Scout captures, not a Ranger image, and it does not satisfy any gate above.
Real disk and boot tests must use marked, disposable, isolated infrastructure
([safety](safety.md)).
