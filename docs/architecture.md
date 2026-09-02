# Architecture

## Principles

The platform is a set of independently testable PowerShell components copied
into a Windows PE image by a separate build layer. Runtime components must not
depend on the repository layout or on a fixed removable-media identity.

## Component boundaries

| Area | Responsibility | Location |
| --- | --- | --- |
| Bootstrap | Start-up sequencing, configuration, module initialization, launcher hand-off | `modules/Bootstrap/` |
| Launcher | Minimal bootstrap entry point; GUI technology is not yet selected | `launcher/` |
| Environment | Read-only WinPE, version, architecture, path, and capability detection | `modules/Environment/` |
| Disk/partition discovery | Read-only enumeration and stable identity display | `modules/Storage/` |
| Native WIM imaging | Capture/apply planning and eventual DISM integration | `src/modules/WimImaging/` |
| Image management | Explicit-root image discovery, WIM inspection, hashing, and read-only build planning | `modules/Storage/`, `modules/ImageManagement/` |
| Image assembly | Confirmed Windows-only servicing of an isolated staged WIM | `build/Recovery.ImageBuild.psm1`, `build/Invoke-RecoveryBuild.ps1` |
| Drivers | Read-only installed-driver inventory; explicit loading remains planned | `modules/DriverLoading/` |
| Windows deployment | Installation planning and orchestration | `src/modules/WindowsDeployment/` |
| Boot repair | Diagnose and explicitly repair boot configuration | `src/modules/BootRepair/` |
| Diagnostics | Read-only system, processor, memory, and firmware evidence | `modules/Diagnostics/` |
| Networking | Read-only adapter, driver, and IP discovery; explicit connectivity probes | `modules/Networking/` |
| Logging | Leveled, redacted, portable console and file logs | `modules/Logging/` |
| Plugins | Documented extension points for separately reviewed tools | `src/plugins/` |

Modules will expose narrow PowerShell command contracts. Discovery produces
data; planning consumes explicit identities; execution remains a separate,
confirmed step. Bootstrap and launcher orchestrate those contracts without
embedding disk logic. Initializers return context objects to bootstrap rather
than sharing mutable global state between modules.

## Decisions and pending decisions

The initial AMD64 ADK and optional-component profile is accepted in
[ADR 0001](decisions/0001-supported-winpe-build-profile.md). Additional
architectures and languages require separate decisions and qualification. The
launcher technology, plugin manifest/API, configuration evolution, long-term
structured logging schema, and release-signing model remain pending. No
higher-level GUI framework has been selected.
