# Architecture

## Principles

The platform is a set of independently testable PowerShell components copied
into a Windows PE image by a separate build layer. Runtime components must not
depend on the repository layout or on a fixed removable-media identity.

## Component boundaries

| Area | Responsibility | Initial location |
| --- | --- | --- |
| Bootstrap | Start-up sequencing, environment validation, launcher hand-off | `src/bootstrap/` |
| Launcher | Technician workflow shell; GUI technology is not yet selected | `src/launcher/` |
| Disk/partition discovery | Read-only enumeration and stable identity display | `src/modules/DiskDiscovery/` |
| Native WIM imaging | Capture/apply planning and eventual DISM integration | `src/modules/WimImaging/` |
| Image management | Discover, inspect, and select image sources | `src/modules/ImageManagement/` |
| Drivers | Enumerate and explicitly load approved drivers | `src/modules/DriverLoading/` |
| Windows deployment | Installation planning and orchestration | `src/modules/WindowsDeployment/` |
| Boot repair | Diagnose and explicitly repair boot configuration | `src/modules/BootRepair/` |
| Diagnostics | Hardware and operating-system evidence collection | `src/modules/Diagnostics/` |
| Networking | Opt-in adapter and connection setup | `src/modules/Networking/` |
| Logging | Structured, redacted, portable operational logs | `src/modules/Logging/` |
| Plugins | Documented extension points for separately reviewed tools | `src/plugins/` |

Modules will expose narrow PowerShell command contracts. Discovery produces
data; planning consumes explicit identities; execution remains a separate,
confirmed step. Bootstrap and launcher orchestrate those contracts without
embedding disk logic.

## Pending decisions

The launcher technology, plugin manifest/API, configuration schema, supported
architectures, optional WinPE packages, logging format, and release-signing
model require future architecture decisions. No higher-level GUI framework has
been selected.
