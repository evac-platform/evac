# Scout 1.1.1.2: grouped evidence folders

## Requested behavior

Standalone evidence output defaults now use one `EvacEvidence` parent, with
existing type-specific subfolders: `PrimeAnalytics`, `PrimeRestore` and
`EvacVhdxDiagnostics`. Capture roots `EvacImages` and `EvacVhdxCaptures` retain
their existing top-level defaults. Capture-bound records remain with each
capture. Restored-Windows evidence markers retain their existing locations.

Restore planning and fresh execution validation both bind the new diagnostic
work path. Explicit manual analytics destinations remain supported. Existing
evidence is preserved rather than automatically migrated; historical
qualification paths remain unchanged. See [storage layout](../evidence-storage.md).

## Source and validation

- Branch: `feature/vhdx`; clean isolated build source
  `caea3028568813b6d4d73344e003bcf2b1a35fd3`.
- Runtime/source version: `1.1.1.2`.
- Windows PowerShell 5.1: **170 relevant tests passed** with no failures/skips:
  commands 65, volume restore 32, deployment planning 10, restore inspection 22,
  VHDX diagnostics 17, restore TUI execution 19 and VHDX capture TUI 5.
- The focused analytics-destination TUI test also passed (**171 total**);
  60 unrelated cases in that file were not selected.
- PowerShell syntax and repository policy passed (ignoring findings only under
  git-ignored `work/` and `dist/`). No full-suite or native capture run is claimed.

## Artifacts

- `EVAC-Scout-1.1.1.2.wim`: 679,978,747 bytes;
  SHA-256 `79f266f8cfcc9a55576b3296a274670419bae85f1d77bdaae0f0d5b7e11c62b2`.
- `EVAC-Scout-1.1.1.2.iso`: 738,332,672 bytes;
  SHA-256 `fee9648df21831b8563a5918d153e84809f95c289c83ea958d99c3b54f268818`.
- All **16 artifact checks passed**. Runtime/provenance version and clean source
  commit match; the source ADK WIM was unchanged.

## Startup observation and limits

The exact ISO was attached to `EVAC-Scout-Qualification` and started using
`Start-VMFromDvd` (60 attempts, 42 accepted Space keystrokes). The EVAC main
menu was observed. Guest `PEBootType` was not obtained; the earlier console-input
limitation remains unresolved. This is a startup observation rather than full
optical-source qualification. Native capture/restore and captured-Windows boot
were not tested on this build. The VM was stopped afterward, preserving its
disks. Prior verified media and the stable Ventoy ISO remain preserved;
promotion and replacement retention remain gated on qualification.

## Delivery

The ISO-only copy at
`\\TRUENAS\home-server\EVAC Test Builds\EVAC-Scout-1.1.1.2.iso` was SHA-256
verified against the built ISO above. Ventoy was disconnected, so no USB copy
or on-disk migration was performed; disconnected USB delivery is not pending.
Existing evidence folders and captures were preserved. Next full build is
1.1.2; next minor revision is 1.1.1.3.
