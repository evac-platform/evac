# EVAC rebrand progress

Source of truth for resuming across sessions. Handoff: Phase 2 execution
(8 steps, one commit each). `docs/rebrand/PHASE1-AUDIT.md` was not present in
the repository when Phase 2 started.

## Step 1 - Baseline: complete

- Base commit: `07e3b22`.
- Pester 6.1.0 on PowerShell 7.7.0, `tests/unit`: 1117 passed, 0 failed,
  0 skipped, 0 failed containers (about 5m15s).
- `tools/Test-PowerShellSyntax.ps1`: passed.
- `tools/Test-Repository.py`: exits 1, but only for "missing final newline" in
  ignored, untracked paths (`work/`, `dist/*.provenance.json`). Pre-existing
  and unrelated to tracked source.
- Windows PowerShell 5.1 run of the unit suite was not repeated in this step.
- Build (ADK) was not rerun at baseline; it is exercised in Step 6.

Next: Step 2 (docs and license).

## Step 2 - Docs and license: complete

- LICENSE replaced with the unmodified GPL-3.0 text (copied from the local Git
  for Windows xz license directory; no download). Manifests, C#/C headers,
  CONTRIBUTING, AGENTS.md and live docs now say GPL-3.0-or-later.
- README rewritten header (name, expansion, tagline, description), architecture
  (Prime/Prime TUI/Prime GUI planned/Scout/Voyager planned/modes), contributing-
  a-mode stub, vendor disclaimers. docs/architecture.md gained an EVAC
  components section. ROADMAP gained the Voyager note and mode-regression note.
- New docs/FORMAT-PROVENANCE.md (facts only). "Clean-room" wording in
  docs/macrium-reflect-image.md and CHANGELOG.md replaced by a pointer.
- Historical records left as written: docs/releases/*, docs/qualification/*,
  docs/initial-scaffold-plan.md still say Apache-2.0 for the period they cover.
- **Deferred / surprising:** the PDH adapter profile pins the LICENSE hash and
  adapter source hash. Both were regenerated with sha256sum and the profile's
  License field set to GPL-3.0-or-later. `BinarySha256` was NOT re-pinned: no Zig
  compiler is available here. Only a comment line changed in `pdh_unavailable.c`,
  so the binary should be bit-identical, but `tools/Build-RecoveryChromiumPdhFallback.ps1`
  must be run with the pinned Zig (0.14.1) to verify; it throws if the hash differs.
- Tests: full unit run 1116 passed, 1 failed (Repository.Tests README assertion for the removed intro sentence). Sentence restored under Scout; Repository.Tests re-run 10/10. Full suite not re-run after that one-line README fix. Syntax check passed.

Next: Step 3 (engine rename).

## Step 3 - Engine rename (Prime): complete

Decisions (confirmed with the user): Prime prefix for functions and modules
(`Get-RecoveryImage` -> `Get-PrimeImage`, `Recovery.Core` -> `Prime.Core`);
`EVAC_*` env vars, `evac.*` schema IDs, `Evac*` folders.

- Done by a scripted pass (not by hand-editing): 270 files rewritten, 187 files
  renamed with `git mv`. Modules `Recovery.X` -> `Prime.X`; C# namespaces
  `Recovery.{Macrium,Restore,Vhdx}` and `RecoveryPlatform` -> `Prime.*`; function
  and type tokens `Recovery*` -> `Prime*`; env vars `RECOVERY_*` -> `EVAC_*`;
  schema IDs `winpe-recovery.*` -> `evac.*`; folders `RecoveryImages` ->
  `EvacImages`, `RecoveryBrowser` -> `EvacBrowser`, `RecoveryVhdxCaptures` ->
  `EvacVhdxCaptures`; log files `Recovery-*.log` -> `Evac-*.log`.
- **Deviation from the handoff order (judgement call):** identifiers belonging to
  the TUI (`RecoveryTui*`, `Recovery.Tui*`) and to the build system were renamed
  in this same pass (`PrimeTui*`, `Prime.Tui`; build modules/functions became
  `Scout.*` / `Scout*`) because one consistent token rule was safer than
  hand-maintained exclusion lists. Steps 4 and 6 therefore cover only the
  user-visible surfaces (strings, launcher/entry-script names, outputs, payload
  path).
- **Backward compatibility:** every SchemaId check now accepts both `evac.X` and
  `winpe-recovery.X` (`-in`/`-notin @(new, old)`); JSON schemas use an `enum` of
  both IDs; repository discovery finds `RecoveryImages` in place (and prefers
  `EvacImages` when both exist); browser-profile discovery finds `RecoveryBrowser`
  in place and refuses to create a second folder. Nothing is moved or rewritten.
  New tests cover legacy repository and browser profile discovery.
- **Deliberately unchanged until later steps:** `RecoveryPlatform` payload/evidence
  path, `Start-Recovery.ps1`, entry scripts `Invoke-RecoveryBuild.ps1`,
  `New-RecoveryBuildPlan.ps1`, `Test-RecoveryBuildArtifact.ps1`,
  `Test-RecoveryBuildPrerequisite.ps1`, `Prepare-RecoveryChromium.ps1`,
  `Prepare-RecoveryWlan.ps1`, `Build-RecoveryChromiumPdhFallback.ps1`; the broker
  directory entirely; `Set-RecoveryStartnet` operation name;
  `RECOVERY_ELEVATION_BROKER_CLIENT`; `WinPE-Recovery*` artifact/profile names;
  `C:\WinPE-Recovery-Integration`; UI strings such as "WinPE Recovery Platform".
  Historical docs (releases, qualification, decisions, CHANGELOG) were not
  rewritten.
- `PlatformData` is a config key with no folder on disk yet; it was left as is.
- No hashes were hand-edited. The PDH adapter source/license pins from step 2 are
  unchanged by this step (verified with sha256sum).
- Tests: 1119 passed, 0 failed (pwsh 7.7, Pester 6.1); syntax check passed.
  Windows PowerShell 5.1 was not run.

### Flag for step 6
The installed elevation broker writes `startnet.cmd` itself with the hard-coded
path `%SystemDrive%\RecoveryPlatform\launcher\Start-Recovery.ps1`, and the build
refuses any other payload path. Building EVAC Scout media with a renamed payload
path therefore needs the broker reinstalled first, which the handoff schedules
for step 7 (after step 6). Step 6 needs your decision on how to order this.

Next: Step 4 (Prime TUI surfaces: launcher script, console strings, shell vars).

## Step 4 - Prime TUI surfaces: complete (partial by design)

- Console/banner/bootstrap/log/error strings now say "EVAC Prime" / "EVAC"
  (title bar, startup and failure messages, config `Name`, diagnostic command
  prompt title "EVAC Scout Command Prompt", qualification report title). The
  diagnostic shell variables are `EVAC_PLATFORM_ROOT`, `EVAC_SESSION_ID`,
  `EVAC_PLATFORM` (renamed in step 3). Domain wording such as "Automatic Driver
  Recovery" and the "Recovery" partition type is intentionally unchanged.
- **Deferred to step 6/7 on purpose:** the launcher file name
  `launcher/Start-Recovery.ps1`. The installed elevation broker writes
  `startnet.cmd` with the hard-coded command
  `%SystemDrive%\RecoveryPlatform\launcher\Start-Recovery.ps1`. Renaming the
  launcher before the broker is reinstalled would make any newly built media
  boot to a missing script. The launcher name, the payload path and the broker
  change as one unit (see the step 3 flag).
- Tests: 1119 passed, 0 failed.

Next: Step 5 (`evac` dispatcher with `scan` and `rollout`).
