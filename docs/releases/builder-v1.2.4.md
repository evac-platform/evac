# EVAC Builder 1.2.4 -- 2026-11-30

[Published release](https://github.com/evac-platform/evac/releases/tag/builder-v1.2.4)
from clean main tag `builder-v1.2.4`, commit
`72428600ca9e0d469bf448083614348e58d82276`.

## Products and installation

Builder 1.2.4 is independent of the bundled Scout scripts 1.2.1.2. The setup
EXE is the normal first-install/update entry point; the MSI installs Builder
alone. Setup offers ADK/WinPE and helper choices, downloads/verifies Microsoft
bootstrappers, presents licenses and obtains consent before installation.
An ADK version mismatch requires an explicit replacement decision.

The installer includes the reviewed redistributable Chromium bundle and notices.
It contains no Windows PE/ADK payloads, wireless package or recovery WIM/ISO.
Operators choose their output/delivery destinations. The owner's home-server
and Ventoy layout is a personal test convention, not an EVAC requirement.

| Asset | SHA-256 |
| --- | --- |
| `EVAC-Builder-1.2.4-x64.msi` | `bec9e5bc1b464b4bceba0167db6eb99ab586d6fdcb4c92e0c32866ca155b1f2d` |
| `EVAC-Builder-Setup-1.2.4-x64.exe` | `b82129f66f74945e20ca861be22ee4070bcb9a65e680becdd68005c9de20a3e2` |

The release also supplies checksum sidecars. All four GitHub asset digests
matched the local files before publication. A 1.1.7-version update query finds
1.2.4 and the exact official setup asset/digest. Existing 1.2.4 candidate users
already have the same Builder shell code; public packaging bundles newer
baseline scripts, independently of the app version.

## Script updates and fixes

- Stable `scout-v<version>` releases supply exact `EVAC-Scripts-<version>.zip`
  assets with GitHub SHA-256 and `script-set.json` per-file verification.
- The minimum Builder gate and explicit Apply/Later decision precede consented
  staging/verification and atomic whole-set activation. Downloads do not execute
  as administrator. Inspection and builds run in ordinary-user processes.
- Current/previous downloaded sets and the installed baseline provide recovery;
  offline builds keep the verified local set. Browser/wireless and data paths
  come from Builder/data roots. Source checkouts keep local scripts.
- ProgramData script storage explicitly grants Administrators/SYSTEM full
  control and Users read/execute, preserving legacy writable work/output data.
- WinPS release arrays are enumerated before filtering. The completion timer
  stops/guards modal UI and elevation, preventing repeated dialogs.

## Qualification and limits

All 1,298 Windows PowerShell 5.1 tests and required Linux CI passed. Native UI
coverage includes delayed Later, queued callbacks, Apply handoff and cancelled
elevation. The bounded old lifecycle reproduced two dialogs; the corrected
15-test UI suite passed. Native installer/embedded payload/version checks passed.

The operator upgraded from 1.1.7, installed the accepted local 1.2.4 candidate
(baseline scripts 1.2.1.1), and successfully applied released scripts 1.2.1.2.
Verification confirmed all 164 files, selected version, preserved canaries and
protected ACLs. This first activation has no previous downloaded set; the
installed baseline is available. Public packaging from the tag bundles 1.2.1.2.
See [the detailed record](../qualification/builder-script-roots.md).

A second downloaded-set rollback, deliberate interruption/concurrency and
multi-account attacks, live network-disconnection builds and broader Windows
qualification remain separate from the mocked coverage. No new recovery-media
assembly, ISO boot or hardware claim is made by this installer release.

A PowerShell console may briefly appear before Builder. A console-free launcher
is planned for a later revision. Builder 1.2.3 was never a public release; its
local installer copies were removed. Scout 1.2.1.1 is unpublished after the
modal-offer incident. Do not use its old download as the current release.
