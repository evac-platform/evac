# Initial project scaffold plan

> **Status:** Historical planning input. The initial scaffold now implements the
> repository structure described by the current architecture, build, safety, and
> roadmap documents. Statements below about the repository's former contents
> describe its state before the scaffold was created.

## Repository assessment

The repository currently contains only an Apache 2.0 license. There is no
application code, build configuration, documentation, automated test suite, or
continuous integration configuration to preserve. The scaffold can therefore
establish conventions without requiring a migration, but implementation should
wait until the product and deployment assumptions below are confirmed.

## Working assumptions

This plan assumes that the project will produce a bootable Windows PE recovery
environment plus the tooling needed to assemble, configure, and validate it.
The initial implementation should:

- use PowerShell for Windows-hosted image assembly and recovery orchestration;
- keep machine- or customer-specific values in validated configuration rather
  than source code;
- build on a supported Windows host with the Windows ADK and WinPE add-on;
- avoid committing Microsoft binaries, generated images, credentials, recovery
  keys, certificates, or licensed third-party artifacts; and
- make destructive recovery actions explicit, auditable, and testable without
  touching a developer's disks by default.

## Decisions required before implementation

Record the answers as architecture decision records (ADRs) before choosing
dependencies or publishing a runnable image.

1. **Recovery scope:** bare-metal reimaging, boot repair, data recovery, remote
   diagnostics, or a defined combination of these capabilities.
2. **Target estate:** supported Windows editions, CPU architectures, firmware
   modes, disk layouts, encryption states, and minimum hardware specifications.
3. **Image source and customization:** WIM ownership, driver and optional
   component sources, language packs, update strategy, branding, and licensing.
4. **Control model:** fully local operation, unattended jobs, technician UI, or
   connection to a management service; define offline behavior as well.
5. **Trust boundaries:** image signing, Secure Boot expectations, technician
   authentication, secret retrieval, network access, log redaction, and artifact
   retention.
6. **Distribution:** ISO, USB, PXE, or multiple outputs, including artifact
   versioning and release approval requirements.
7. **Service requirements:** if a backend is needed, select its runtime,
   datastore, API contract, hosting environment, and availability targets in a
   separate ADR rather than assuming them in the WinPE scaffold.

## Proposed repository layout

Create directories only as their first owned files are introduced; do not add
empty placeholder trees.

```text
.
|-- .config/                 # repository-wide tool configuration
|-- .github/workflows/       # pull-request and release automation
|-- build/                   # image assembly modules and entry points
|-- config/
|   |-- schema/              # machine-readable configuration schemas
|   `-- examples/            # safe, non-secret example configurations
|-- docs/
|   |-- adr/                 # architecture decision records
|   |-- architecture/        # component, data-flow, and threat diagrams
|   `-- runbooks/            # build, release, and incident procedures
|-- src/
|   |-- Recovery.Core/       # reusable, side-effect-controlled PowerShell
|   `-- Recovery.WinPE/      # WinPE startup and recovery workflows
|-- tests/
|   |-- unit/                # fast tests runnable without an ADK
|   |-- integration/         # tests requiring Windows/ADK fixtures
|   `-- fixtures/            # synthetic, non-sensitive test inputs
|-- tools/                   # pinned bootstrap and developer utilities
|-- .editorconfig
|-- .gitattributes
|-- .gitignore
|-- CONTRIBUTING.md
|-- README.md
|-- SECURITY.md
`-- VERSIONING.md
```

Generated WIM, ISO, mount, staging, log, coverage, and test-result directories
must be ignored. PowerShell modules should expose narrow public commands through
module manifests; scripts should be thin entry points that delegate to testable
functions.

## Implementation phases

### Phase 0: establish decisions and acceptance criteria

- Write an ADR for the product boundary, target platforms, control model, and
  artifact formats.
- Create a threat model covering the build host, artifact supply chain, booted
  environment, local disks, removable media, and network services.
- Define a minimal end-to-end acceptance scenario, expected recovery result,
  maximum image size, boot-time target, and required audit evidence.
- Inventory licensing and redistribution constraints for ADK components,
  drivers, utilities, and operating-system images.

**Exit criterion:** stakeholders approve the architecture, threat model,
supported platform matrix, and one testable recovery scenario.

### Phase 1: add repository hygiene and developer bootstrap

- Add `README.md`, `CONTRIBUTING.md`, `SECURITY.md`, ownership metadata, and an
  ADR template.
- Add `.editorconfig`, `.gitattributes`, and a deny-by-default `.gitignore` for
  generated images and sensitive output.
- Pin PowerShell modules and analysis tools with checksums or lock metadata;
  provide a bootstrap command that verifies rather than silently mutates the
  host.
- Define common commands such as `bootstrap`, `lint`, `test`, `build`, `verify`,
  and `clean` in a small PowerShell task entry point.

**Exit criterion:** a clean checkout can run formatting, static analysis, and a
sample unit test with documented prerequisites and no manual file placement.

### Phase 2: create the recovery module skeleton

- Add module manifests and private/public function boundaries for core and
  WinPE-specific behavior.
- Implement typed configuration loading with a versioned JSON schema and a safe
  example configuration.
- Introduce structured logging with correlation IDs, severity, redaction, and a
  documented offline export path.
- Define command contracts for discovery, planning, execution, verification,
  and rollback. Planning must be read-only; execution must require explicit
  confirmation or a validated unattended policy.
- Add Pester unit tests that mock disk, boot, network, registry, and image
  servicing commands.

**Exit criterion:** orchestration can execute a harmless simulated recovery and
produce deterministic, redacted logs on a normal Windows test host.

### Phase 3: implement a reproducible image pipeline

- Validate Windows, ADK, WinPE add-on, architecture, free-space, and elevation
  prerequisites before mounting an image.
- Assemble the image in an isolated staging directory, inject only declared
  drivers and components, copy versioned project payloads, configure startup,
  unmount reliably, and emit checksums plus a software bill of materials.
- Make cleanup idempotent and provide diagnostics for abandoned mounts. Never
  edit a source WIM in place.
- Separate build inputs from secrets and sign artifacts in a protected release
  job, not in pull-request validation.

**Exit criterion:** two builds from identical declared inputs have explainable
differences, pass image inspection, and produce a bootable artifact with
provenance metadata.

### Phase 4: automate validation and release controls

- Run cross-platform-safe checks (Markdown, secret scanning, schema validation)
  on a hosted runner and PowerShell/Pester/ADK integration checks on an isolated
  Windows runner.
- Test boot in a disposable generation-2 virtual machine using synthetic disks;
  capture serial output or structured logs and assert the acceptance scenario.
- Require reviews for recovery logic, build scripts, trust policy, and workflow
  changes. Protect release environments and use short-lived credentials.
- Publish checksums, signatures, SBOM, provenance, release notes, and the tested
  platform matrix alongside each immutable versioned artifact.

**Exit criterion:** a tagged release is built from a clean checkout, approved,
signed, independently verifiable, and promoted only after VM boot tests pass.

## Test strategy

Use a layered test suite so most feedback does not require privileged Windows
infrastructure:

- **Static:** PowerShell Script Analyzer, formatting, schema checks, Markdown
  linting, secret detection, dependency review, and signature-policy checks.
- **Unit:** Pester tests for configuration, recovery state transitions, command
  construction, redaction, error handling, and idempotency, with all destructive
  system commands mocked.
- **Integration:** image servicing against disposable fixtures on an isolated
  Windows runner with the pinned ADK toolchain.
- **Boot:** UEFI VM boot, network-present and offline paths, supported disk
  layouts, encrypted-disk behavior, failure injection, and log export.
- **Security:** malicious configuration, path traversal, untrusted driver or
  payload inputs, signature failures, credential leakage, and dependency/SBOM
  review.

No automated test may operate on a host disk unless it is explicitly labeled as
destructive, checks for a disposable test marker, and runs only in an isolated
environment.

## First implementation milestone

The first pull request after this planning document should be intentionally
small. It should add repository hygiene files, the ADR template and initial
ADRs, a pinned developer bootstrap, one PowerShell module with a harmless
`Test-RecoveryConfiguration` command, its schema and example configuration, and
unit/static-analysis CI. Image mounting and disk mutation should follow only
after those foundations have been reviewed.

## Definition of done for the scaffold

The initial scaffold is complete when:

- prerequisites and supported platforms are documented and machine-checkable;
- a new contributor can bootstrap and run checks from a clean checkout;
- configuration is versioned, validated, and contains no secrets;
- recovery code is modular, logged, idempotent where possible, and guarded
  against accidental destructive execution;
- unit tests run without WinPE, while integration and boot tests run on isolated
  Windows infrastructure;
- image inputs, dependencies, and tools are pinned and auditable; and
- release artifacts carry checksums, signatures, an SBOM, provenance, and a
  tested-platform declaration.
