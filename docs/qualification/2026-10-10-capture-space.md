# Capture space preflight field follow-up — 2026-10-10

The field export named `recovery-analytics-20260929T000427205Z` embeds the
2026-10-10 repository-search build. Its clock is explicitly untrusted. It shows
an accessible, unencrypted offline Windows source and a healthy NTFS USB
repository partition. The original source-capacity space check rejects these
recorded sizes; there is no capture staging or recorded workflow error.

The fix uses fresh occupied bytes plus max(10%, 256 MiB), assuming no compression
savings. Source-size identity, explicit physical separation, path ownership,
health, writable NTFS, and exact confirmation remain enforced. Missing or
invalid source-free-space data retains the capacity fallback. The estimate is
recomputed at execution and displayed during review. Actual WIM size may differ.

Analytics now retains ten capture outcomes and displayed failure lines, without
retaining plans, confirmation tokens, or successful plan details.

Validation: 81 focused storage-binding, planning, TUI, and repository-search
tests passed before the additional history assertions. Syntax validation passed.
Further regression and artifact/boot validation results follow below.

Real offline Windows capture, verification and publication still require the
user's next physical test; this investigation does not qualify them.

Completed validation:

- 126 distinct focused Pester cases passed across binding, planning, TUI,
  repository search, discovery/analytics, execution, end-to-end mocked workflow,
  and capture verification/publication gates.
- 27 binding/repository-search cases also passed in Windows PowerShell 5.1.
- PowerShell syntax, source-only repository policy/link validation passed.
- ADK build completed with plan ae84e7f8-29a0-431f-b31f-6915c2bf64d7;
  source WIM unchanged; marked working directory removed.
- WIM: WinPE-Recovery-CaptureSpace-20261010.wim,
  SHA256 a267a31981347269137de8788922cd65916ac64e5d0d9df6d523b6d8fe1df168.
- ISO: WinPE-Recovery-CaptureSpace-20261010.iso,
  SHA256 7ad65bb895b141794cf83f3474db9c275726b3ee749ef4b501607d2d1b35243b.
- Independent artifact verification: all 18 required checks passed.
- Standard ISO booted fixed disposable Gen2 WinPE-Qualification VM to Home
  with Status Succeeded, required modules initialized, wired Internet and
  trusted network time. Screenshot retained in chat work/capture-space-vm.png.
- ISO copied to E:\WinPE-Recovery-CaptureSpace-20261010.iso on the identified
  Ventoy USB; source/destination SHA256 matched. Earlier ISOs preserved.
- Qualification VM stopped after boot validation; no real capture attempted.
