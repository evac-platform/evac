# EVAC rebrand progress

Current status: the rebrand is complete. The step-by-step entries below are
historical checkpoints; later follow-ups supersede their pending items. See the
[current roadmap](../roadmap.md). Current Builder/script releases and delivery
scope are recorded there; old server/Desktop/Ventoy statements below describe
the owner's personal setup at those checkpoints.

Naming follow-up (2026-11-30): the planned Voyager environment is now **EVAC
Ranger**, the Tiny11-based full Windows environment. Scout remains WinPE;
Prime / Prime TUI remains the recovery engine and interface. Earlier Voyager
mentions below describe the historical naming at those checkpoints.

Design follow-up (2026-12-01): Ranger now means the planned user-configurable
Windows VHDX builder using an official user-supplied ISO and EVAC's own DISM-based
trimmer. The earlier Tiny11-based description above is superseded; see the
[full Ranger roadmap](../roadmap.md#user-configurable-ranger-vhdx-builder--planned).

Handoff: Phase 2 execution
(8 steps, one commit each). `docs/rebrand/PHASE1-AUDIT.md` was not present in
the repository when Phase 2 started.

## Step 1 - Baseline: complete (commit a27aa0d)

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

## Step 2 - Docs and license: complete (commit 8b582c0)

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

## Step 3 - Engine rename (Prime): complete (commit 05d2bbe)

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
- **Deliberately unchanged until later steps:** payload/evidence
  path (payload dir and launcher renamed in step 7), entry scripts `Invoke-RecoveryBuild.ps1`,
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

## Step 4 - Prime TUI surfaces: complete (partial by design) (commit dd5f304)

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


## Step 5 - `evac` dispatcher: complete

- `launcher/evac.ps1` with exactly two commands, `scan` and `rollout`. Anything
  else prints usage (exit 2). No other commands, stubs or help text exist.
- `evac scan` -> `Invoke-PrimeTuiScan`: fresh `storage.inventory` through the
  command layer, same formatter as the TUI; `-IncludeWindows` adds the existing
  read-only `windows.installations` discovery. Nothing is mutated.
- `evac rollout` -> `Invoke-PrimeTuiRollout`: numbered choice (or `-Mode
  Wim|Deployment|Mrimg`) that calls the existing TUI workflows
  (`Invoke-PrimeTuiRestorePlan`, `Invoke-PrimeTuiDeploymentPlan`,
  `Invoke-PrimeTuiMacriumRestore`) unchanged, so image-type restrictions, target
  selection, the single review and confirmation, and verification are exactly
  those of the console menus. Both functions live in `src/Tui/EvacCommands.ps1`.
- New tests `tests/unit/Evac.Cli.Tests.ps1` (7) cover the two-command surface,
  usage output, scan behavior and mode dispatch. The destructive paths were not
  exercised against real disks (mocked only), consistent with repo rules.
- Tests: 1126 passed, 0 failed; syntax check passed.

## Decision on the step 6 / 7 conflict

Resolved by the owner: do the broker step (7) first; the owner runs the broker
reinstall from the written instructions. Because the installed broker writes
`startnet.cmd` itself, the payload path and launcher were renamed in the same
commit as the broker (`RecoveryPlatform` -> `EVAC`, `Start-Recovery.ps1` ->
`Start-Prime.ps1`) so the broker, build code and launcher always agree.

## Step 7 - Brokers and VM identities: complete in source (commit c2ca958)

- Renamed: elevation broker root/task/scripts, `Set-RecoveryStartnet` ->
  `Set-ScoutStartnet`, `RECOVERY_ELEVATION_BROKER_CLIENT` ->
  `EVAC_ELEVATION_BROKER_CLIENT`, VM broker root/task/scripts, and the fixed VM
  name `WinPE-Qualification` -> `EVAC-Scout-Qualification`. Full table and the
  one-time reinstall/migration/rollback procedure:
  [BROKER-MIGRATION.md](BROKER-MIGRATION.md).
- Also moved here (they are written by the broker): payload dir `EVAC`, launcher
  `launcher/Start-Prime.ps1`.
- **Allowlists unchanged** (repository, `C:\WinPE-Recovery-Integration`,
  `C:\DISM-Readiness-Test`, `C:\Mount(s)`, ADK). Not weakened, not widened.
- Unchanged on purpose: evidence markers on restored volumes
  (`RecoveryPlatform/restore-evidence.json`, `deployment-evidence.json`; user
  data, would need legacy reading to rename), the checkout directory name and
  the integration directory name.
- **Nothing was installed or removed on this machine.** The owner runs the
  reinstall. Real broker/VM behavior is untested until then; unit tests only
  read the scripts and mock everything else.
- Tests: 1126 passed, 0 failed; syntax check passed.
- Remaining for step 6: build entry scripts (`Invoke-RecoveryBuild.ps1`,
  `New-RecoveryBuildPlan.ps1`, `Test-RecoveryBuildArtifact.ps1`,
  `Test-RecoveryBuildPrerequisite.ps1`), `tools/Prepare-Recovery*.ps1`,
  `tools/Build-RecoveryChromiumPdhFallback.ps1`, `WinPE-Recovery*` output/profile
  names, then a fresh Scout build and exact-image qualification (needs the
  reinstalled broker and an elevated/ADK session).

## Step 6 - Scout rename and fresh media: complete (commits 258cc3e + qualification record)

- Renamed: `Invoke-/New-/Test-Scout...` build scripts, `Prepare-ScoutChromium`,
  `Prepare-ScoutWlan`, `Build-ScoutChromiumPdhFallback`, profile file
  `build/profiles/EVAC-Scout.amd64.psd1`, default outputs `EVAC-Scout.wim/.iso`.
- **Deliberately unchanged:** the build profile `Id` (`winpe-recovery-amd64-26100`;
  provenance of existing artifacts records it, so changing it would break their
  verification) and historical artifact names in docs.
- Built `EVAC-Scout-1.1.0-20261126.{wim,iso}` with the renamed brokers; artifact
  check valid; exact ISO booted in the VM, shows "EVAC Prime", `PEBootType`
  `Ramdisk:OpticalDrive`, `evac scan` works. Record:
  [qualification/2026-11-26-evac-scout-vm-boot.md](../qualification/2026-11-26-evac-scout-vm-boot.md).
  Not a physical or restore qualification.
- Existing `dist/` WinPE-Recovery media and the stable Ventoy ISO were not
  touched or deleted (retention cleanup needs your approval).
- Tests: 1126 passed, 0 failed.
- Migration side effect: the old VM broker uninstall deleted its LogDisks; the
  owner accepted the loss of old test log data.

## Step 8 - Remotes: complete (local config only)

- `origin` renamed to `legacy` (https://github.com/conoaks/winpe-recovery-platform.git).
- New `origin` = `git@github.com:evac-platform/evac.git`.
- **Nothing was pushed.** `main` still tracks `legacy/main` (12 commits ahead).
  No visibility change, publishing or history rewrite.

## Follow-up: browser-bearing media and PDH pin

- The first Scout build omitted the optional browser; r2 includes it (see the
  qualification record). The PDH adapter binary was rebuilt with the pinned Zig
  (present under ignored `work/zig-toolchain`) and matches the pinned
  `BinarySha256`, closing the earlier open item.
- Delivered r2 to the home-server share and the Ventoy stick for physical
  testing; stable ISO untouched. Local `dist/` retention cleanup is not done.

## Post-rename follow-up (2026-11-27)

- Pushed `main` to the private `evac-platform/evac` (explicit user request).
  Two first CI runs failed on a doc link to the pre-rename qualification
  harness; the link was retargeted and CI passes. `AGENTS.md` now requires the
  CI-equivalent checks before every push.
- Added a README/CHANGELOG note about the rename.
- Local `dist/` retention cleanup done: current r2 plus
  `WinPE-Recovery-1.1.0-20261125` (rollback and major release). The Ventoy stick
  mirroring that set is pending its reconnection. Test revisions get no Ventoy
  alias.
- Owner reported on physical hardware that r2 captured and restored from
  `.mrimg` successfully; capture completion, wireless, browser and
  restored-Windows boot on r2 are not yet reported.
- Added the opt-in `.mrimg` fixture regression test (see roadmap).

## Status reconciliation (2026-11-29)

- Earlier unpushed/broker/build/PDH-pin/retention statements are historical:
  rebrand media was built, brokers exercised, PDH binary pin verified and source
  pushed to the private EVAC repository, with passing CI.
- Latest delivered media is `EVAC-Scout-1.1.0-20261128.iso`; see the
  [Scout record](../qualification/2026-11-26-evac-scout-vm-boot.md).
- Operator confirms successful Maximum-compression capture/restore, Wi-Fi still
  failing, and VHDX testing in progress with a read-back mismatch. See the
  [operator update](../qualification/2026-11-29-operator-status.md).
- Disconnected USB delivery/cleanup is not pending work; copy only on explicit
  request. Server delivery is the default.
