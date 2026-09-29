# WinPE Recovery Platform

An open-source, portable Windows PE platform for deployment, native WIM imaging,
recovery, diagnostics, repair, networking, driver loading, and technician tools.
The primary planned release artifact is `dist/WinPE-Recovery.wim`, suitable for
direct boot with Ventoy. An ISO may be produced as an optional output later.

## Vision and goals

- Provide a small, auditable WinPE bootstrap and technician experience.
- Keep disk discovery, imaging, deployment, repair, diagnostics, networking,
  logging, and plugins behind independent module boundaries.
- Use native Windows servicing and imaging facilities rather than bundling
  proprietary recovery products.
- Make hardware and image selection explicit and safe on unfamiliar machines.
- Prefer Windows PowerShell 5.1 compatibility unless a component documents a
  different runtime.

## Development status

**Read-only foundation in progress:** bootstrap, logging, environment, storage,
networking, diagnostics, and installed-driver inventory now have tested initial
implementations. Read-only WIM inspection, hashing, and build-plan generation
are also available. Bounded Image Set catalogs and confirmation-gated
repository publication/trash/restoration lifecycle operations are implemented.
A guarded staged-WIM executor, read-only
preflight checks, artifact verification, and an explicitly marked Windows
integration harness have mocked tests. A versioned AMD64 build profile now
enforces PowerShell and all dependency/language components, verifies installed
package state and offline runtime files before commit, and embeds their
provenance. A booted PowerShell self-test harness is included. The pipeline has
passed its first Windows/ADK integration build and the exact candidate has
booted through Ventoy on physical hardware with all runtime self-tests passing.
This is bounded qualification evidence, not a general hardware-support claim.

Provider-bound offline capture and separate verification plans cover the three
Image Set capture modes. A guarded service can execute confirmed single-WIM
Windows-volume captures, and the shared command surface can read-only verify
their staged WIM, separately persist confirmed verification evidence, and hand
the verified staging to separately confirmed repository publication. These
mutating commands are now connected through the shared framework-neutral
dispatcher but remain unqualified on disposable Windows integration
infrastructure. Existing-layout
GPT/UEFI deployment and offline verification plans bind exact generalized-image
and stable target identities. Bounded GPT/UEFI boot diagnosis, repair planning,
and separate verification planning are also implemented. Exact bare-metal
GPT/UEFI layout planning and immutable checkpoint-journal snapshots cover the
remaining shared safety contracts. Confirmation challenges bind exact plan
content, mutation summaries, and case-sensitive target phrases. Deployment,
boot repair, and disk-layout execution remain intentionally absent from the
technician TUI.

The executor can produce a staged WIM on a suitable Windows host. One exact
candidate has passed Windows/ADK integration, physical Ventoy boot, bootstrap,
and runtime PowerShell qualification. Broader VM, hardware, and workflow
qualification remain future work. The technician launcher now has a minimal
PowerShell-driven, console-hosted TUI shell. Its platform, storage, network,
diagnostics, imaging-provider, explicit image-repository catalog,
simulation-only capture/deployment-plan, and read-only boot-diagnosis/repair-
plan pages consume the shared commands. A bare-metal layout page renders the
complete destructive plan without retaining, confirming, or executing it;
workflow execution remains unavailable from the TUI. WinPE runtime qualification
of this implementation remains pending. A basic PowerShell/CLI path remains
available with `-NoTui` and automatically if TUI initialization fails.

See the canonical [project context](docs/project-context.md),
[architecture](docs/architecture.md), [build](docs/build.md),
[core operation contracts](docs/operation-contracts.md),
[operation confirmation](docs/operation-confirmation.md),
[image repositories](docs/image-repositories.md),
[offline capture planning](docs/capture-planning.md),
[offline deployment planning](docs/deployment-planning.md),
[boot-repair planning](docs/boot-repair-planning.md),
[bare-metal layout planning](docs/layout-planning.md),
[operation journals](docs/operation-journals.md),
[safety](docs/safety.md),
[technician TUI interaction model](docs/tui-interaction-model.md),
[testing and qualification](docs/testing-and-qualification.md),
and the [roadmap](docs/roadmap.md).

## Prerequisites

Cross-platform documentation and source checks run on Linux. Actual image
assembly will require a supported Windows build machine with a locally installed
Windows ADK and Windows PE add-on. The project will not download those products.

Operators supply their own licensed `boot.wim` (or another `.wim`) explicitly.
The repository copy is never selected automatically or modified in place.
Confirmed builds also require an explicit local WinPE optional-component root;
the repository neither discovers nor supplies ADK packages.

```powershell
# Read-only validation; does not produce or copy an image.
$sourceWim = Read-Host 'Path to your source WIM'
./build/Test-RecoveryBuildPrerequisite.ps1 `
    -SourceWim $sourceWim `
    -ImageIndex 1
```

The prerequisite command runs from an ordinary, unelevated Windows PowerShell
5.1 session once the [WinPE elevation broker](broker/README.md) is installed
(one-time, elevated: `broker/Install-CodexWinPEElevationBroker.ps1`), and
resolves the canonical ADK/WinPE tree itself; `copype.cmd` and
`MakeWinPEMedia.cmd` do not need to be on `PATH`. Supply `-AdkRoot` only for a
nonstandard ADK installation.

Generated artifacts belong under `dist/` and are never committed. The eventual
defaults are `dist/WinPE-Recovery.wim` and, only when requested,
`dist/WinPE-Recovery.iso`.

## Legal limitations

Project-authored source is licensed under Apache-2.0; see [LICENSE](LICENSE).
Microsoft Windows, Windows PE, the Windows ADK, the WinPE add-on, drivers, and
third-party technician tools have their own terms. They are not distributed by
this repository. Contributors must have the right to use every build input and
must not commit proprietary binaries, Windows images, credentials, recovery
keys, customer data, or generated artifacts. This project is not affiliated
with or endorsed by Microsoft or Ventoy.

## Contributing and security

Read [CONTRIBUTING.md](CONTRIBUTING.md) before opening a change. Report
vulnerabilities according to [SECURITY.md](SECURITY.md), not in a public issue.
