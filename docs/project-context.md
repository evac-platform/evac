# Project context

This document is the canonical summary of the WinPE Recovery Platform's
purpose, current state, engineering priorities, and constraints. Detailed
contracts and decisions remain in their linked architecture, safety, build,
testing, and architecture-decision documents.

## Purpose

WinPE Recovery Platform is an open-source, portable Windows PE environment for
native WIM imaging, deployment, recovery, diagnostics, repair, networking,
driver loading, and future technician tools. The primary planned release
artifact is `dist/WinPE-Recovery.wim`. ISO generation is optional future work.

## Status vocabulary

Project documentation and release notes use these terms deliberately:

- **Implemented**: present in the repository with appropriate automated tests.
  This does not imply Windows integration, boot, or hardware qualification.
- **Planned**: represented by immutable, non-executing operation plans or by
  accepted design documentation, but not available as an executing workflow.
- **Experimental**: available for bounded evaluation without a support or
  qualification claim.
- **Future**: not implemented and not yet part of a qualified surface.

No functionality is considered complete merely because its code exists. Claims
must be limited to the qualification level supported by retained evidence.

## Implemented foundation

The repository currently includes:

- Windows PowerShell 5.1-compatible runtime modules;
- safe discovery for disks, partitions, networking, drivers, diagnostics, and
  explicitly rooted image repositories;
- configuration, redacted logging, versioned operation contracts,
  content-bound confirmation challenges, and checkpoint journals;
- read-only WIM inspection and hashing;
- a provider-neutral imaging engine with an initial read-only DISM adapter;
- guarded build planning and staged WIM assembly;
- a pinned AMD64, `en-US` WinPE build profile for ADK `10.1.26100.2454`;
- build provenance, checksums, payload hashing, and atomic artifact
  publication;
- confirmation-gated repository publication, recoverable trash, and exact
  restoration; and
- Pester unit tests, cross-platform repository validation, a marked Windows/ADK
  integration harness, and an embedded WinPE runtime qualification test.

The build executor has mocked coverage but has not yet passed real Windows/ADK
integration or boot qualification. The project therefore does not yet claim a
working or bootable WIM.

Initial Windows-side environment validation confirmed the pinned ADK/WinPE
installation layout, Windows PowerShell 5.1, DISM availability, and a readable
AMD64 `en-US` base image. It has not yet qualified a staged build.

## Planned but not implemented

Immutable, provider-bound planning exists for the following workflows, but
their executors are not implemented:

- offline Windows capture and separate verification;
- existing-layout GPT/UEFI deployment and separate offline verification;
- bounded GPT/UEFI boot repair and separate verification; and
- exact bare-metal GPT/UEFI disk layout and separate verification.

The technician launcher framework is also undecided. A GUI framework must not
be introduced without an accepted architecture decision.

## Current qualification blocker

Real Windows/ADK build qualification and disposable UEFI VM boot qualification
are the current blockers for major feature-execution work. The immediate path
is:

1. run the full source-validation suite and resolve failures;
2. prepare an isolated, elevated Windows build host with the pinned ADK,
   matching WinPE add-on and updates, and `en-US` optional components;
3. explicitly select a licensed source WIM and run read-only prerequisite
   validation;
4. run the marked Windows integration harness first with `-WhatIf`, review its
   mutations, and then run it with explicit confirmation;
5. independently verify the output WIM, SHA-256, provenance, and embedded
   payload;
6. boot that exact WIM in a disposable UEFI VM;
7. run the embedded PowerShell qualification test and retain its JSON evidence;
   and
8. correct observed build or runtime failures and document the exact inputs,
   environment, hashes, results, and untested levels.

Ventoy and physical-hardware compatibility must not be claimed until the exact
release candidate has passed those qualification levels.

## Work after the qualification gate

After the first WIM passes Windows/ADK and UEFI VM qualification:

1. accept an architecture decision for the launcher framework;
2. add a shared command layer for CLI, TUI, and any future GUI;
3. implement offline capture execution, verification, and repository
   publication as the first end-to-end imaging workflow;
4. implement deployment and restored-Windows verification using disposable VM
   disks; and
5. implement boot-repair and bare-metal layout execution last because they
   carry the greatest destructive risk.

Optional ISO output follows a reliable primary WIM pipeline. Ventoy and
representative physical-hardware qualification follow disposable VM testing.

## Engineering principles

- Target Windows PowerShell 5.1 compatibility unless an accepted architecture
  decision changes the runtime baseline.
- PowerShell and its required WinPE optional components are mandatory runtime
  infrastructure.
- Prefer deterministic, reproducible builds over convenience.
- Keep runtime modules independent from build tooling.
- Preserve independent bootstrap, launcher, shared-capability, and plugin
  boundaries without hidden global state.
- Favor provider-neutral contracts over vendor-specific coupling.
- Use a safety-first, evidence-gated process: design and test bounded plans and
  safeguards before implementing destructive execution.
- Make every destructive workflow testable with mocked mutation and disposable
  integration infrastructure before touching real hardware.
- Require retained qualification evidence before declaring functionality
  complete.
- Keep documentation explicit about what is implemented, planned,
  experimental, or future.

## Non-negotiable safety and licensing constraints

- Never automatically select Disk 0 or derive a target from a drive letter,
  volume label, source path, ordering, or heuristic.
- Require explicit stable target selection, a complete mutation summary, and
  affirmative target-bound confirmation immediately before destructive work.
- Mock storage mutation in unit tests. Run real disk and boot tests only in
  marked, disposable, isolated infrastructure.
- Do not log credentials, recovery keys, secrets, or unnecessary personal
  data.
- Do not add, fetch, or redistribute Windows PE, Windows/ADK files, drivers,
  proprietary recovery software, generated WIM/ISO files, or other
  non-redistributable binaries.
- Keep generated content under ignored build, staging, mount, test-result, or
  `dist/` paths.
- Keep the WIM as the primary artifact and ISO generation opt-in.

See the [architecture](architecture.md), [safety requirements](safety.md),
[build design](build.md), [testing and qualification levels](testing-and-qualification.md),
and [roadmap](roadmap.md) for the detailed authoritative contracts.

This document is the canonical summary of project context. Repository
instructions, accepted architecture decisions, and safety policies remain
authoritative. If later discussion conflicts with them, ask for clarification
instead of silently changing established requirements.
