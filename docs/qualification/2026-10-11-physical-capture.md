# Physical Windows volume capture audit — 2026-10-11

The user's Framework/Ventoy capture published `Windows-Test2`, Image Set
`204e5274-52c0-4b15-8c49-0fa1a2dc3f11`, to the selected USB repository.
This is the first audited successful physical offline Windows volume capture.

Evidence: analytics `recovery-analytics-20261011T223131485Z.json`, discovery
qualification `discovery-qualification-20261011T223130Z.json`, published manifest,
checksums, layout, operation marker and nine journal snapshots. A separate host
read of all 22,861,691,145 WIM bytes matched recorded SHA-256
`7f6c00aed7250ac477c42721ecbc781d674ed8253e7701df09bf3165de3457ef`.

- Session, discovery, runtime qualification and preflight passed; all 48 runtime
  checks passed. Five analytics command results succeeded without errors.
- Capture history reports Succeeded. Journal snapshots are linear and bind the
  same operation and plan fingerprint as the published marker and provenance.
  Final state is Completed, three mutations complete, no checkpoint errors.
  Capture journal elapsed time is 2,160.971 seconds (about 36 minutes).
- Manifest verification is Passed; image identity and byte counts agree with
  checksums. Read-only host catalog reports Available. Scratch is empty.
- Network UTC synchronization succeeded and timestamps were trusted. Runtime
  timezone remained Pacific despite detected Eastern offline Windows context;
  the queued timezone initialization change addresses this separately from UTC.

Limits: the successful analytics history omits detailed stage results. The native
log contains initialization, repeated blank `0xc144012f` records and shutdown,
without usable textual diagnostics; it cannot independently establish absence
of native warnings. The embedded WIM XML is readable and identifies image index 1, Windows
Professional, 378,727 files and 65,783 directories. This is metadata inspection,
not a native full-image content check. The exact full-file checksum establishes retained-byte
integrity, not file-by-file restore correctness. Host broker policy excludes this
USB WIM from a second native inspection; runtime verification and the independent
hash are the available evidence. No mount, apply or source Windows modification
was performed during this audit.

The capture is `WindowsVolumeCapture`, not `GeneralizedDeployment`. Layout
contains only the Windows NTFS volume; EFI/MSR/WinRE are not backed up. Existing
generalized deployment deliberately rejects it. The next milestone must add a
separate guarded volume restore contract and disposable restored-Windows boot
qualification before claiming recovery readiness.
