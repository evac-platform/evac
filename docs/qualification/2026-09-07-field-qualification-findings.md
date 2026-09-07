# Field-qualification findings — 2026-09-07

## Evidence boundary

The attached `discovery-qualification-20260907T204451Z` and
`recovery-analytics-20260907T204451865Z` JSON/text pairs are runtime evidence,
not instructions. The pass was discovery and analytics; it did not authorize
or perform capture, deployment, layout, boot repair, BitLocker remediation, or
driver loading.

The candidate recorded clean source commit
`c2a554f4c90b73150bfab5739b5d5d361c5d2279`. Preflight and storage/offline
Windows discovery passed. Runtime qualification failed only because WinPE did
not expose the optional `Win32_PnPSignedDriver` CIM class. The analytics dump
still completed and retained the full structured error.

## Findings and corrections

1. The 13-item navigation list exceeded the visible console height, making the
   Tools entries appear absent. Rendering now uses a height-bounded viewport
   that follows the current selection.
2. Numeric navigation previously handled only one key and treated `0` as item
   10. The TUI now buffers a complete multi-digit number and opens it on Enter.
3. Dump Analytics is now always the final page.
4. `Clear-Host` on every key caused visible flicker. Ordinary movement now
   rewrites one fixed-height frame in place; a full clear is reserved for frame
   initialization or cursor-control fallback.
5. `Q` now returns an explicit shutdown disposition to the launcher. The
   Bootstrap lifecycle boundary validates the active WinPE context and its
   recorded `wpeutil.exe` path before requesting shutdown.
6. Diagnostic PowerShell now starts through the supported launcher in `-NoTui`
   mode, producing a fresh valid context and command catalog. Command Prompt
   inherits bounded recovery environment variables and starts in the platform
   root. Both continue to wait and return to the TUI after `exit`.
7. The offline Windows timezone was successfully read as
   `Pacific Standard Time`, but the runtime rejected it solely because
   `tzutil.exe` was absent. Timezone application now prefers PowerShell's
   `Set-TimeZone` command and falls back to `tzutil.exe`.
8. Absence of `Win32_PnPSignedDriver` now degrades only signed-driver inventory.
   It no longer fails DriverLoading initialization or hides the independent
   `drvload.exe` capability.

> Superseded Time conclusion: the subsequent physical pass demonstrated that
> automatically applying discovered offline timezone context was itself unsafe.
> Current startup treats this context as read-only diagnostics and does not call
> either timezone mechanism. The explicit timezone helper now prefers
> `tzutil.exe` and uses `Set-TimeZone` only when `tzutil.exe` is unavailable.
> See [Time correctness](../time-correctness.md).

## Observed inventory

The evidence contained two disks: the internal 500 GB Samsung NVMe disk and one
approximately 494 GB SanDisk/Ventoy USB disk. Storage discovery itself passed
with seven partitions. No third physical evidence disk appeared in the saved
snapshot; the analytics destination was a partition on the detected external
disk. This is an observation, not a target-selection decision.

## Remaining qualification

A new side-by-side WIM must be built and booted. The next pass must verify the
scrolling viewport, numeric selection of items 11 through 13, final Dump
Analytics placement, reduced movement flicker, contextual child shells,
timezone state, non-failing driver capability state, and actual `Q` shutdown.
