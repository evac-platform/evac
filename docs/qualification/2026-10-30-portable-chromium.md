# Portable Chromium qualification -- 2026-10-30

## Source and package

Integration: `0d36744`; native ISO progress handling: `8c676b1`.
Optional browser: ungoogled-chromium Windows x64 `156.0.8078.47-1.1`.
Archive SHA-256:
`e8ed1486a88146bf72bfe3d22e198808560e16803a9a1ef62e6e3fc17c979800`.
Prepared manifest SHA-256:
`7b2b2faf209689ba3ab8d869a516340d368e31dbacf0ca52c33332a308b6ad10`.

The bundle retains exact Chromium/packaging licenses and complete generated
third-party notices. The importer excludes Microsoft Direct3D DLLs, installers
and helper tools. No browser binaries are committed. See
[package preparation and license review](../portable-chromium.md).

## Source and host checks

- Full Windows-host PowerShell 7 suite: 854 passed, zero failures before the
  ISO progress fix; the added native regression passed separately under Windows
  PowerShell 5.1. It covers successful stderr progress and a failing native exit
  code, with environment restoration.
- Focused Windows PowerShell 5.1 browser checks: 15 passed. Command/TUI checks:
  105 passed, including explicit browser selection and no refresh relaunch.
- Syntax, source-only repository policy and whitespace checks passed.
- [Linux CI for 8c676b1](https://github.com/conoaks/winpe-recovery-platform/actions/runs/41094825990):
  853 passed, two platform-specific skips, zero failures.
- The exact prepared bundle rendered a local data-URL HTML fixture in a
  headless Windows-host process, exiting zero. Sandbox and certificate checks
  were retained. This does not establish WinPE compatibility.
- The first WIM assembled and saved, but its ISO step stopped because Windows
  PowerShell 5.1 interpreted ADK percentage progress on stderr as an error. The
  build cleaned its marked workspace. The wrapper now preserves progress and
  checks the native exit code; the replacement build uses clean `8c676b1`.

## Delivery boundary

The Ventoy USB was disconnected during this run. USB delivery and cleanup remain
pending. Physical browser, networking, TLS and download behavior require observed
qualification; host checks alone do not prove them.

## Assembled candidate

- Build: `WinPE-Recovery-Chromium-20261030-r1`, clean `8c676b1`.
- Plan: `f77b1430-00e0-4ac2-9210-138129c018f4`.
- WIM SHA-256:
  `57484c82bf13059985a07b6cee0c64fb54c7d8c1a51d3d53480acc390cc28086`.
- ISO SHA-256:
  `892d59f01010e68cc5204b0e2acb2788a43f0e8281ca317768f755ba71b88995`.
- All 18 independent artifact checks passed. Source WIM remained unchanged;
  marked build workspace was removed. No physical storage was used for testing.

## Native WinPE result -- unsuccessful browser qualification

The exact ISO booted the fixed disposable Generation 2 qualification VM. The
17-item TUI loaded with required modules initialized and wired networking.
Selecting option 17 verified the package, then reported `Browser.LaunchFailed`.
The console remained available. A diagnostic Command Prompt running
noninteractive PowerShell confirmed version `156.0.8078.47` and native exit code
255 before a browser window appeared.

Additional isolated, blank-page probes retained the sandbox and TLS validation:

- `--disable-gpu` failed.
- `--disable-gpu --disable-software-rasterizer --disable-gpu-compositing` failed.
- `--use-gl=angle --use-angle=swiftshader` failed.

Logs showed repeated GPU-process exits with status `-2147483645`, followed by
`GPU process isn't usable`, missing Media Foundation (`mf.dll`), failure to
create the audio device enumerator (`0x80040154`) and persistent-cache sharing
errors. These observations do not establish one precise root cause. No system
DLLs were borrowed, no sandbox was disabled, and no TLS bypass was used. Browser
rendering, Internet navigation, TLS and downloads remain unqualified.

The broker's TypeText input was ignored by interactive PowerShell, as previously
recorded on October 10; noninteractive PowerShell from the diagnostic Command
Prompt worked. Screenshots and artifact verification remain under ignored
`work/` (including `browser-vm-startup-wait.png`, `browser-vm-cmd-error-observed.png`,
`browser-vm-cpu-probe-result.png`, `browser-vm-swiftshader-result.png` and
`chromium-artifact-verification.json`).

The candidate WIM, ISO and sidecars were moved from `dist/` to ignored
`work/chromium-incompatible-20261030-r1/`, preserving their hashes and provenance.
It was not promoted to Desktop or Ventoy. The existing OverwriteRestore-r3 and
RestoreGuide-r2 builds remain in `dist/` and on Desktop. VM power was turned off
and its DVD selection restored to OverwriteRestore-r3; disks were not changed.

Follow-up source checks passed 71 focused Windows PowerShell 5.1 browser/TUI
tests. The TUI now exposes the specific browser error reason, and automatic
analytics collection rejects `tools.browser` as an interactive command. These
follow-up source changes are newer than the archived ISO.
