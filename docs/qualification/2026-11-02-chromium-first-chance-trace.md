# Chromium first-chance crash trace -- 2026-11-02

Follow-up: the [software compatibility record](2026-11-02-chromium-software-compatibility.md)
documents identified callers and a working interactive VM prototype. Older
diagnostic ISOs 1-3 were subsequently removed after source/checksum archival;
the ISO hashes below identify those experiments rather than retained media.

## Finding

The first fatal GPU-child failure is a delayed load of **`dxgi.dll`**, with
Win32 error **126** (module not found). Seven GPU children in the final trace
hit the same breakpoint, `chrome.dll+0x90d085f`. The browser parent subsequently
hits that handler for **`pdh.dll`**, also with error 126. These are observed
failures, rather than dependencies inferred from a general library inventory.

Interactive Chromium remains unusable in this candidate. Adding DXGI alone is
not an established fix: the parent has another missing dependency, and the
previously confirmed Direct3D/WARP/DirectComposition gaps remain. No replacement
runtime or browser patch was packaged or qualified.

This extends the [October 30 investigation](2026-10-30-chromium-graphics-investigation.md)
and its limited positive headless HTML/pixel results.

## Capture method

Used the archived October 30 candidate WIM and the fixed disposable Generation 2
qualification VM. Diagnostic ISO revisions added a locally authored C# observer
and runner outside the WIM; its SHA-256 stayed
`57484c82bf13059985a07b6cee0c64fb54c7d8c1a51d3d53480acc390cc28086`.
The final diagnostic ISO booted successfully. It is an investigation artifact
under ignored `work/`, not a promoted recovery build.

The observer launched a new blank-page browser under the Windows debug API and
observed its descendants. It did not attach to an existing user browser, inject
code or write target memory. Sandbox and TLS protections remained enabled.
The runner disabled background networking, component updates, sync and
extensions and used a fresh WinPE RAM-drive profile. This final run used the
ordinary desktop backend; the October 30 flag matrix was not retraced.

Host fixtures verified first/second-chance breakpoint capture, decoding a
synthetic delayed-load exception, and timeout cleanup of only the launched test
processes. The initial console-output observer did not return in WinPE and
yielded no usable capture. Its replacement flushed a new trace file directly
to the pre-provisioned qualification log disk, with native-call step markers
and a watchdog. Both successful traces completed without timeout/watchdog
markers. One follow-up boot needed restarting after keyboard injection stopped
working; that boot was not used as crash evidence.

Before writing, matched the log disk's UniqueId and guest SCSI LUN to the
broker's fixed SCSI 0:2 attachment, then selected its observed data partition.
Trace creation rejected an existing file. With the VM off, the broker exported
the log disk read-only and reattached it at the original slot. Existing records
were preserved. No disk formatting, partitioning or physical-device test ran.

## Resolving the breakpoint

The exact browser DLL SHA-256 is
`f6eafdd30e2633b06f628a0577c189b9be47a4938218aecf55bfad1040af73f3`.
Read-only disassembly placed the breakpoint in the runtime-function range
`0x90d0730` to `0x90d0863`. Its error-field access, out-of-memory branch,
256-byte DLL-name alias, crash-key construction and final break instructions
match Chromium 156's
[HandleDelayLoadFailureCommon](https://raw.githubusercontent.com/chromium/chromium/156.0.8078.47/chrome/common/win/delay_load_failure_support.cc).
This is a match from disassembly and exact-version source, not a PDB-symbolized
caller stack.

That handler deliberately crashes on an unsuppressed delayed-load failure.
Consequently, absence of a conventional `0xc06d007e` exception in the first
trace did not rule out a missing DLL. The follow-up observer read the handler's
preserved DLL-name alias at `RSP+0x68` and error-number text at `RSP+0x20` for
this exact binary/frame layout. These offsets are not a general Chromium ABI.
The recovered values agree with the independent October 30 native-load probes.

Representative final trace entries:

```text
CREATE ... kind=gpu-process
EXCEPTION ... code=0x80000003 first=1 at=chrome.dll+0x90d085f
  DELAY_HOOK dll=dxgi.dll last-error-text=126
EXCEPTION ... code=0x80000003 first=0 at=chrome.dll+0x90d085f
  DELAY_HOOK dll=dxgi.dll last-error-text=126
...
EXCEPTION ... [browser parent] code=0x80000003 first=1 at=chrome.dll+0x90d085f
  DELAY_HOOK dll=pdh.dll last-error-text=126
```

The traced parent exits with the breakpoint status. The ordinary untraced
launch previously returned 255; do not equate those exit codes or claim the
observer leaves exception handling unchanged. Neither run displayed a window.
The specific importing call sites and any failures hidden behind these first
missing modules remain unresolved.

Capstone 5.0.9 was used only on the host for disassembly, installed under ignored
`work/`. Its [official PyPI distribution](https://pypi.org/project/capstone/5.0.9/)
is BSD-licensed and requires retaining its license on redistribution; the wheel
retains that license. The Windows AMD64 wheel was checked against published
SHA-256 `732cedbbb56d42e723f14d7af6387f1454194a820b4b96b56d1e53f865ef85d0`.
It is not a repository dependency or part of the recovery media. No Windows
DLLs, graphics drivers or debugger binaries were acquired.

## Evidence retained locally

| Artifact | SHA-256 |
| --- | --- |
| Final diagnostic ISO, `Chromium-Trace-20261102-r3.iso` | `f9c7034f93912ddb0d37e8e5d7dcca062465b0fd3ab2229e1b6c2a3df868c4e0` |
| Final observer source | `8a51967e8242566afab9b6dc271ff8695452718e5a77ddf62c4e747229ef19fc` |
| First successful trace, `chromium-firstchance-r2.txt` | `feeebae6479dc3cb0266ffd2725b87a2a36831dc3008ea0b08dd26398598fc58` |
| Dependency-name trace, `chromium-firstchance-r3.txt` | `e36bc8057457fe20f1c72ff799b0dad2e315a9d7211d32c82050c3d440349f83` |

Sources, runners, traces, disassembly and screenshots remain under ignored
`work/`; the broker also retains the exported traces. The observer was a local
investigation aid and is not shipped as a supported diagnostic command.

## What is needed next

Two routes remain, now with concrete failure evidence:

1. A legally distributable, version-matched and serviceable Windows runtime
   covering the required graphics backend and performance-counter imports,
   including transitive dependencies. A GPU driver or the legacy DirectX SDK
   redistributable alone does not address the confirmed missing OS libraries.
   The repository's [binary and licensing rules](../../AGENTS.md) still apply.
2. A targeted Chromium compatibility build that handles absent DXGI and PDH
   capabilities and reaches a verified software desktop-output path. Resolve
   the importing callers before patching. Candidate GPU-enumeration code in
   [gpu_info_collector_win.cc](https://raw.githubusercontent.com/chromium/chromium/156.0.8078.47/gpu/config/gpu_info_collector_win.cc)
   directly calls `CreateDXGIFactory1`; checking its returned HRESULT cannot
   handle a failure that occurs while resolving the DLL before the call.
   Chromium's
   [checked delayed-import helper](https://raw.githubusercontent.com/chromium/chromium/156.0.8078.47/base/win/delayload_helpers.h)
   offers a source-level starting point for gracefully reporting unavailable
   imports. These are patch candidates, not identified caller frames or a
   demonstrated fix. Performance-counter fallback needs its own investigation.

A compatibility build must still render an interactive window with sandboxing
enabled, survive repeated launches and navigation, and pass separate TLS,
download and physical-hardware checks. Successful off-screen output does not
satisfy those requirements. Do not promote a browser image on the strength of
this trace alone.

The VM was left off with its DVD restored to the qualified
`WinPE-Recovery-OverwriteRestore-20261020-r3.iso`; the qualification log disk was
confirmed attached at SCSI 0:2. Retained `dist/`, Desktop and USB builds were not
changed or delivered during this investigation.
