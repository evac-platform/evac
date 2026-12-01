# EVAC Builder 1.2.6 -- 2026-12-01

[Published release](https://github.com/evac-platform/evac/releases/tag/builder-v1.2.6)
from clean main tag `builder-v1.2.6`, commit
`5636fc4a6633878e28279894ea9d3f203879a052`.

## Changes and installation

The setup EXE is the normal installation/update entry point. The Builder-only
MSI is also provided, with SHA-256 sidecars for both. Native startup opens the
existing UI without the initial PowerShell console. Healthy ADK/WinPE/helper
messages are hidden, while missing prerequisites and errors retain setup actions.
The launcher preserves caller privileges and reports startup failures visibly.

Builder is versioned independently from Scout. The bundled Scout script set
remains 1.2.1.2 with minimum Builder 1.2.4. Script activation, build workers and
the fixed DISM broker are unchanged. Existing 1.2.6 test-installer users already
have the qualified Builder code; the public package is rebuilt from the main tag.

The reviewed Chromium bundle and notices are included. Windows/ADK payloads,
wireless packages and recovery media are not redistributed. This release also
records the [Ranger builder plan](../roadmap.md#user-configurable-ranger-vhdx-builder--planned);
it does not implement Ranger or establish VHDX hardware qualification.

## Qualification

The owner confirmed the installed 1.2.5-to-1.2.6 upgrade, correct UI opening,
quiet header and absence of a PowerShell flash. The installed native shortcut,
one registered version, retained script hashes, work/output probes and protected
script-store ACLs were verified. All 1,305 Windows PowerShell 5.1/Pester tests
passed; Linux CI covers platform-independent checks. See the
[Windows qualification record](../qualification/2026-12-01-builder-native-launcher.md).

The final tagged package is separately checked for native startup, embedded MSI,
shortcut/manifest and GitHub asset digests before publication. No new recovery
ISO/WIM build or boot qualification is claimed.

## Tagged artifacts

| Asset | SHA-256 |
| --- | --- |
| `EVAC-Builder-Setup-1.2.6-x64.exe` | `15fbf1f77d42c9f5d7e7b0ceaca54268191ece7aeebf6e58d9e50f6135e29426` |
| `EVAC-Builder-1.2.6-x64.msi` | `c551bda0e2e0a99a8c4c28e6a243b7d35d4f1aedc058115fd709ff40881c4054` |

Both assets have checksum sidecars. The exact tagged native launcher was
extracted from the MSI and matched staging, with version 1.2.6.0 and an asInvoker
manifest. The staged release application opened with one direct PowerShell child,
no visible console and launcher exit code zero. Setup's embedded MSI and version
were checked. GitHub asset digests must match these local files before publication.
