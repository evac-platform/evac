# Chromium software compatibility -- 2026-11-02

## Status

**An ordinary, untraced Chromium launch rendered an interactive window in the
disposable WinPE qualification VM.** Local HTML, JavaScript interaction and
HTTPS navigation worked. The implementation is now integrated in source;
the integrated WIM passed artifact verification and boot/menu testing. Physical
hardware and downloads remain unqualified.

This extends the [first-chance investigation](2026-11-02-chromium-first-chance-trace.md).
The original October 30 WIM remains incompatible without the added adapter and
explicit software-mode arguments.

## What resolved startup

The extended baseline trace found return-address candidates at
`chrome.dll+0x2de76a2` and `chrome.dll+0x1790480`. Binary disassembly resolves the
preceding calls to `dxgi.dll!CreateDXGIFactory1` and `pdh.dll!PdhOpenQueryW`.
The surrounding source strings and instructions match
[CollectDriverInfoD3D](https://raw.githubusercontent.com/chromium/chromium/156.0.8078.47/gpu/config/gpu_info_collector_win.cc)
and the Windows
[CPU probe](https://raw.githubusercontent.com/chromium/chromium/156.0.8078.47/components/system_cpu/cpu_probe_win.cc).
These are disassembly/source matches, not a PDB-symbolized stack.

[GPU information collection](https://raw.githubusercontent.com/chromium/chromium/156.0.8078.47/gpu/config/gpu_info_collector.cc)
still tries native GPU discovery for SwiftShader. Explicit `--use-gl=disabled`
skips that collection. Together with GPU-compositing, DirectComposition and
Graphite disabled, it eliminated the observed DXGI crash loop. The browser then
reached its separate PDH crash. The tested complete argument set is recorded
in `Invoke-RecoveryChromiumProcess`; sandbox-disabling switches are absent.

The performance manager creates a
[PageResourceMonitor](https://raw.githubusercontent.com/chromium/chromium/156.0.8078.47/chrome/browser/performance_manager/chrome_browser_main_extra_parts_performance_manager.cc)
with CPU probing enabled by default. This is independent of the separately
disabled SystemPdhMetrics feature. A new, independently authored adapter makes
PDH queries return unsupported instead of failing to load the DLL. The existing
CPU-probe failure path returns no CPU sample; it does not invent utilization.

The adapter's six exports were exercised on the host: query/counter handles and
formatted outputs clear on failure, required null outputs return invalid
parameter, and none returns a successful counter result. PE inspection confirmed
AMD64 and no ordinary/delayed native imports. Building from the repository's C
source reproduced SHA-256
`4e93ae55914ff0c09ef18b69a795f899ffafbf48e54526dd101a05296162ab30`.
Source, compiler, license and output checks are pinned in the
[compatibility profile](../../src/Browser/Compatibility/pdh-profile.json).
No Windows implementation, DLL or driver was fetched or borrowed.

## Observed VM behaviour

- The adapter/GL-disabled diagnostic run displayed a window during its bounded
  observer run. The observer subsequently ended its launched processes at its
  configured deadline; that termination is not a browser crash.
- An ordinary untraced launch rendered a local page with background `#123456`,
  text and controls. Activating its button changed the label to
  `JAVASCRIPT PASS`. It stayed open through further navigation and closed via
  `chrome://quit`; a second isolated-profile launch also rendered the page.
- `chrome://sandbox` reported renderer lockdown at untrusted integrity and GPU
  sandboxing at low integrity. NetworkServiceSandbox and RendererAppContainer
  were disabled under this package's defaults; the network service was reported
  as not sandboxed. Do not describe this as every process being sandboxed.
- `https://example.com` rendered without an interstitial. Visiting
  `https://expired.badssl.com` was blocked with
  `NET::ERR_CERT_AUTHORITY_INVALID`; no bypass was used. This verifies a bounded
  positive/negative TLS case, not comprehensive certificate compatibility.
- Some non-Latin text lacked glyphs under the existing WinPE font set.
- The download test has not yet produced verified file evidence; keep download
  qualification pending.

Screenshots and trace/source archives remain under ignored `work/`. Important
screenshots include `chromium-r5-untraced-local-ready.png`,
`chromium-r5-javascript-pass.png`, `chromium-r5-sandbox.png`,
`chromium-r5-https-ready.png` and `chromium-r5-invalid-tls.png`.

| Diagnostic artifact | SHA-256 |
| --- | --- |
| R4 ISO | `9c8871cf7bf1dbd0f75edb79063d871719194430f3861294167548d29edbfa6f` |
| Extended baseline trace | `4305c29fca2ec8a93a42396f502534cfa8b511abaf5618596be3b77fc422ba73` |
| GL-disabled trace without adapter | `3ee1dcef6ba72d5ad83a6a30e5e4b2c3e23c10ff96b0e1f437330476ae5338e6` |
| R5 ISO, adapter outside unchanged candidate WIM | `a1af53007051af0bbf28fdae8df0c94f4d78d0fed47651ca1f98c398429ede72` |

Older diagnostic ISO revisions 1-3 were removed after their observer/runner
sources and ISO checksums were archived. Revisions 4-5 remain locally. Their
embedded WIM is the unchanged October 30 candidate; this is not delivery of a
new integrated WIM.

## Source integration and remaining qualification

`Build-RecoveryChromiumPdhFallback.ps1` builds a pinned, freestanding project
adapter with an explicitly supplied compiler. Package preparation optionally
accepts `-PdhFallbackRoot`, includes its source/Apache notice, and hashes every
file. Runtime verification requires the exact reviewed Chromium DLL, adapter,
source and license; only that combination selects software-mode arguments.
Other PDH DLLs and borrowed Windows graphics libraries are rejected.

Windows PowerShell 5.1 passed all 28 focused browser tests. The full Windows
PowerShell 7 suite passed 869 tests. Fresh-image artifact checks, launch through
the normal browser menu and successful return/profile cleanup are recorded
below. Physical testing remains outstanding.

## Integrated image and delivery

`WinPE-Recovery-Chromium-20261102-r1` was built from clean
`766a1011e4fa08883782367533d67295af3401ef`, plan
`ddcf551e-d2c5-4c36-a5f5-c9438190ab69`. All 18 independent artifact checks passed.
The source WIM was unchanged. The exact ISO booted in the disposable VM;
option 17 opened Chromium, `https://example.com` rendered, and `chrome://quit`
returned to the TUI with `ReturnedToTui: True`,
`ProfileCleanupSucceeded: True` and `SandboxDisabled: False`.
Keyboard injection was intermittent on one boot; restarting and allowing input
to settle completed the test. Screenshots include
`work/chromium-integrated-r1-https-ready.png` and
`work/chromium-integrated-r1-return-ready.png`.

- WIM SHA-256: `987fe43d4bcb71ea3f39ad628148c9e47950d7ef72f59dd3a26f033ddb195aec`.
- ISO SHA-256: `bc0d70cc217ee5b38487675a7247f3cbb94f56d4c74cb9776f66304a4caa5c0f`.
- ISO size: 738,084,864 bytes. WIM size: 679,730,331 bytes.
- Source [CI passed](https://github.com/conoaks/winpe-recovery-platform/actions/runs/41483042249).

The Desktop ISO copy was hash-compared against `dist/`. Current and fallback
are now Chromium-20261102-r1 and OverwriteRestore-20261020-r3; the older
RestoreGuide-20261020-r2 artifact set was removed from `dist/` and Desktop.
No USB disk was connected; Ventoy delivery/cleanup remains pending. The VM was
left off with the current ISO selected. A controlled download retry still did
not establish verified downloaded-file evidence; downloads remain unqualified.
