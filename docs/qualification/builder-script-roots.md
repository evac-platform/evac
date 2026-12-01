# Builder script root qualification

PR A introduces explicit shell and payload roots with the baseline as the only
set. PR B will introduce release activation and ACL migration separately.
The acceptance checklist remains a merge gate; completed checks are recorded below.

The PR A candidate is Builder 1.2.1 after publication of `builder-v1.2.0`;
Scout remains 1.2.0. The native results below retain their exact earlier source
identity. Main was merged after PR #7 merged, without rebasing or force-pushing.

## PR A native results - 2026-11-30

Source `51cfdf9973cd6162d98f46f70f966f6d2830d7c2` built a WIM through the
same ordinary-user child-process argument path used by the window, with the
installed ADK `10.1.26100.9457` and existing DISM broker. WIM-only output
completed in 356.73 seconds, the source WIM was unchanged, and the marked
workspace was removed. All 16 applicable standalone artifact checks passed.

- WIM SHA-256: `23b834116932b1f20fdef39e540899dc853f80146e7d17e1d7f5dcf9038be087`.
- MSI SHA-256: `3dba0a70aadb699ed29e1960ab41deeab2044930ecbd2664066c36ebd8b096e9`.
  The MSI built from the same clean commit and staged 203 files, including the
  new inspection worker. No install or upgrade of the host was performed.
- Native inspection found the ADK and broker under an unelevated account.
  The real window passed `-SmokeTest` under Windows PowerShell 5.1.
- Parent `471a1578` and this source have identical `launcher/`, `src/`, build
  engine, validation, planning and profile contents. No runtime payload or
  servicing logic changed. A second native WIM built from parent `471a1578`
  completed in 333.02 seconds with source unchanged. Its 123 runtime payload
  path/size/hash records, 22 module names, 14 component identities/hashes,
  profile, source hash and versions exactly match A. Generated timestamps,
  source provenance and WIM hashes differ as expected. Parent WIM SHA-256:
  `7cc4b32c2898f3ac7014da82cec4163fbf235d75fb1b26a8ed84dc81170675bd`.
  No byte-identical WIM or ISO/boot claim is made.
- Focused Windows tests passed, including distinct-root bundle lookup and
  inspection failure handling. The full suite initially exposed an existing
  uninitialized Windows cleanup flag in ADK tests; that test setup was fixed.
  The final full suite passed all 1,271 tests with no failed containers under
  Windows PowerShell 5.1/Pester 6.1.0. Repository validation and syntax checks
  also passed on Windows. No Linux-only results are claimed for this session.

Still required before merge: isolated MSI install/upgrade, optional browser and
wireless native inclusion, and ISO/boot qualification where applicable. These
results establish WIM assembly, not boot qualification or release approval.

## PR A current candidate packaging

Builder 1.2.1 MSI built from clean source
`c95f59a5a592dba76053fcdda6168094fcab21a5`, staging 203 files. SHA-256:
`0d4432d667249ce323c72fd80e92852373bf9120f527ee35e1c91c8d365c130c`.
After merging main, all 1,271 tests passed again under Windows PowerShell 5.1,
with no failed containers. The payload/build-engine equivalence above remains
unchanged; the Builder version is independent of Scout's 1.2.0.

## PR A Windows acceptance

- Run repository validation, syntax checks and the full Pester suite, including
  Windows PowerShell 5.1 and the Windows-only UI and inspection-process tests.
- Open Builder as a standard user. Confirm Builder version comes from
  `BuilderRoot`; inspection runs in a separate process without UAC. Missing
  ADK/helper and custom ADK selection must retain their current behavior.
- Compare Review and Build against the parent commit using the same licensed
  ADK/WinPE inputs, profile and options. Confirm identical payload file hashes,
  package selections, media names, output paths and artifact checks. Generated
  timestamps, plan identifiers and source provenance will differ.
- Exercise WIM-only and opt-in ISO builds. Test browser and prepared wireless
  inclusion; verify their paths come from Builder/data roots. No bundle lookup
  may be redirected to a script root. Do not redistribute wireless binaries.
- Build/install the MSI in an isolated Windows fixture. Confirm the inspection
  worker is included, the window opens and baseline builds still work. Retain
  exact source/artifact hashes and native results before approving merge.

## PR B Windows upgrade acceptance

- In an isolated fixture, install a 1.1.x MSI with its existing permissive EVAC
  data root. Populate work, wireless and output folders with canary files and
  representative existing outputs; retain their hashes and ACLs.
- Upgrade to the new Builder as a standard user with administrator consent.
  Confirm every canary/output is preserved and existing work/output workflows
  remain usable. Cover a custom install location and cancelled UAC as well.
- Verify root/script-store ACLs explicitly grant Administrators/SYSTEM full
  control and Users read/execute only, with no inherited create/delete rights.
  Writable data subfolders must not allow deleting or replacing script storage.
- From another standard account, attempt file replacement, rename, parent
  deletion and directory pre-creation attacks. Cover an unsafe pre-existing
  script-store owner, junction/reparse point and interrupted ACL migration.
  Refuse unsafe migration without deleting existing work or output content.
- Exercise Apply/Later, incompatible Builder, unavailable network, corrupted
  downloads, interruption at each activation boundary, concurrent Builders,
  MSI upgrade with a newer local script set, and current-plus-previous retention.
  Verify no staging or unapproved directory can be loaded.
- Build from the applied set and previous fallback, verify artifacts and
  qualify exact opt-in ISO boot where applicable. No merge or auto-merge until
  checks and Windows qualification pass and the owner approves.
