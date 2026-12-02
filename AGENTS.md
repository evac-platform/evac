# Instructions for coding agents

These rules apply to the entire repository.

## Architecture

- Preserve independent boundaries for bootstrap, launcher, shared capability
  modules, and plugins. Do not couple modules through hidden global state.
- Prefer Windows PowerShell 5.1-compatible syntax and APIs. Document exceptions.
- Preserve the accepted PowerShell console TUI boundary in ADR 0008. Prime GUI
  framework selection remains undecided; the existing WinForms Builder is a
  separate host application. Do not introduce a GUI framework incidentally.
- Keep cross-platform validation separate from Windows-only ADK/DISM assembly.
- Treat the WIM as the primary artifact and ISO generation as opt-in.
- User preference (2026-11-25): after fixing a recovery-platform defect found
  during live testing, automatically build the corrected ISO, verify artifacts,
  boot-test the exact ISO and deliver it to the home server. Do not stop at a
  source-only fix waiting for a separate build request. USB delivery still
  requires an explicit request under the delivery rules below.
- MRIMG file names are user labels: permit custom capture names, disabled
  image-ID prefixes and subsequent renames. Do not require a specific prefix
  or suffix pattern beyond the `.mrimg` extension. Determine image eligibility
  from metadata, complete layout and file/block dependencies, never its name.

## Safety

- Discovery and planning are read-only. Never silently select Disk 0 or derive a
  target from a drive letter, volume label, source path, ordering, or heuristics.
- Destructive operations require explicit target selection, a clear summary of
  every planned mutation, and affirmative confirmation immediately beforehand.
- Mock storage mutation in unit tests. Real disk and boot tests require marked,
  disposable, isolated infrastructure.
- Do not log secrets, recovery keys, credentials, or unnecessary personal data.

## Licensing and artifacts

- Do not add Windows PE, Windows/ADK inputs, drivers, Macrium software,
  generated WIM/ISO files, or other non-redistributable binaries to the repository.
  The implemented, user-consented prerequisite installer may download pinned
  Microsoft bootstrapper files into its installation cache for hash/signature
  checks and license presentation. Installation requires license acceptance
  and administrator consent. This is not permission to fetch arbitrary
  Windows inputs, commit them, or bundle Microsoft payloads in EVAC releases.
- Verify and document provenance, license, and redistribution rights before
  adding any dependency or bundled tool. GPL-3.0-or-later applies to project contributions.
- Keep generated content under ignored build, staging, mount, test-result, or
  `dist/` paths. Do not claim an artifact works until it is built and boot-tested.
- For ISO boot qualification use the VM broker's `Start-VMFromDvd`; plain
  `Start-VM` can time out at the DVD prompt and boot the old VHDX WinPE fixture.
  Confirm the guest boot source with `wpeutil UpdateBootInfo` and `PEBootType`
  (`Ramdisk:OpticalDrive` for DVD). A command prompt or recovery payload on a
  disk does not establish that the attached ISO booted.
- User build numbering preference (2026-11-29): future builds use `1.2.X`,
  incrementing X for each new build; small revisions use `1.2.X.Y`, starting Y
  at 1 and incrementing it within that build. Current Scout source version is
  1.3.0 (scripts release `scout-v1.3.0`; VHDX restore and restore completion
  power choices, minimum Builder 1.2.4). Script versions need three or four
  numeric parts, so the 1.3 line starts at 1.3.0. Qualification media have used
  1.2.2, 1.2.2.1 and 1.2.2.2 (the latter carried into 1.3.0). The next unused
  full build is 1.3.1 (or 1.3.0.1 for a minor revision).
- EVAC Builder is versioned independently (decided 2026-11-30) in
  `build/BuilderVersion.psd1` (three parts, e.g. `1.2.0`; Windows Installer
  compares only three). It names the MSI/setup EXE, the `builder-v<version>`
  tag and the window title. Both started the 1.2 line at 1.2.0; after that,
  bump only the one whose product changed, and never take the Builder version
  from Platform.Version.
  Before building, set `launcher/config.psd1` Platform.Version to the chosen
  unused version so runtime identity, provenance and artifact names agree.
  Name media `EVAC-Scout-<version>.wim` and `.iso`; do not append dates or `-rN`.
  Planning/review must not consume a version. Keep timestamps in provenance and
  qualification records, and preserve existing historical artifact names.
- Owner's personal test setup only (clarified 2026-11-30): the home-server,
  Ventoy, retention and moving instructions below govern work on the owner's
  qualification environment. They are not EVAC product defaults or requirements
  for other operators. Never add runtime enforcement of this personal layout.
- User build retention/delivery preference (updated 2026-11-24): test only the latest
  build, and keep exactly one previous build as a fallback. After a replacement
  build passes artifact verification and boot testing, keep the current build
  plus the immediately preceding one in local `dist/`. Remove older local
  builds and their sidecars.
  On the home-server share, keep only the latest verified recovery ISO in the
  root. Move superseded recovery ISOs into `WinPE Recovery - Old Builds` and
  retain them there. Verify the new ISO against `dist/` before moving the
  previous ISO out of the root. Copy to USB/removable drives only when the user
  explicitly requests it; do not treat disconnected USB delivery or cleanup as
  pending work. When USB delivery is requested, verify its identity and copy
  checksum before applying the current-plus-one-fallback retention rule there.
  Preserve other rescue tools, captured recovery
  images, analytics, and qualification records. Deliver ISO files to the
  home-server share (`<home-server>`, normally Z:) instead of the
  Desktop or personal/removable drives. Confirm the share mapping before
  writing, and report delivery pending if it is unavailable. Copy only the ISO
  to the share. Compare the copy's hash against `dist/` before
  reporting delivery.
- User stable-release preference (2026-11-25): the user approved replacing
  Ventoy's stable 1.0 with 1.1 after the r5 laptop boot test. Preserve the stable
  ISO `/WinPE/winpe-revocery-platform.iso` and its display entry across preview
  builds and routine retention. Replace it only for a user-approved release;
  preview builds remain separate. The current stable copy is exempt from
  preview retention.

## Branches and releases

- Branches are for work; `main` is production (user requirement, updated
  2026-11-30). Do all development on a topic branch (for example
  `feature/<name>` or `fix/<name>`) and never commit straight to `main`.
- Merge to `main` only through a pull request, only after the change has been
  shown to work (required checks green and, for anything Linux CI cannot
  exercise, such as builds, the MSI/setup EXE, boot or capture, the matching
  Windows qualification), and only when the user approves the merge. Do not
  enable auto-merge. A broken `main` reaches installed Builders.
- Releases are tags on `main`: `builder-v<version>` for EVAC Builder
  (`build/BuilderVersion.psd1`) and `scout-v<version>` for Scout media and the
  build scripts (`launcher/config.psd1` Platform.Version). Build public
  artifacts (MSI, setup EXE, release ISO) from the tagged commit with a clean
  committed tree and attach them to that tag's GitHub release. Installed
  Builders take scripts only from a published release tag with a verified
  digest, never from the tip of `main` or any other branch.
- `release/1.1` is kept only for the 1.1 line (Builder 1.1.0 to 1.1.6). Only
  fixes the user approves go there. New lines (1.2 and later) do not get
  `release/*` branches; their tags on `main` mark the releases.
- When another person or agent has uncommitted edits in the main working
  tree, use a separate `git worktree` for your branch instead of switching
  branches there.
- The repository is public. Keep personal details, hostnames, addresses and
  credentials out of every committed file, and do not rewrite published history
  unless the user asks.
- Commit trailer: `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`.

## Contributions

- Keep System Information as the bottommost main-menu option (currently number
  6). Place any future main-menu additions above it.
- Main-menu order: Capture #1, Deployment #2, Diagnostic PowerShell #3,
  Command Prompt #4, Maintenance & Tools #5, System Information #6.
  Dump Analytics lives under System Information, after Images.
- EFI preparation requirement (2026-11-25): restore checks the selected disk
  for EFI, reuses a suitable FAT32 EFI partition and assigns its drive letter.
  If absent, show a reviewed creation plan using free space or a supported
  shrink of the selected empty Windows target. Preserve image capacity and
  other partitions; never clear another disk or reformat an existing EFI.
- Restore validation preference (2026-11-24): perform one full image checksum
  per restore attempt and reuse it only while read-only file custody and fresh
  identity/metadata checks establish the same image. Release custody on every
  completion, failure or cancellation. Do not trust saved dates, serialized
  attempt IDs or timestamps as proof of unchanged content. Preserve pre-erase
  source checks, target checks, DISM integrity and final verification.
- Restore progress preference (2026-11-24): use a single updating bar with a
  short stage and elapsed time instead of scrolling status records. Show a
  percentage only for measured progress; keep detailed errors and DISM logs.
- User interaction preference (2026-11-24): always prefer discovering and listing
  available choices over manual entry of UUIDs, stable identities, paths or other
  discoverable values. Require explicit selection; never silently choose a target.
- Images for restoring an ordinary Windows capture belong in Restore Windows
  Volume. Deploy accepts only explicitly generalized deployment images.
- Capture interaction requirement from the user (2026-10-11): simplify capture into
  selection, one clear review, and a simple affirmative confirmation. Eliminate
  technician-facing exact-phrase typing and repeated execution/evidence/publish
  prompts. Cover capture, verification-evidence writes and publication in the
  review, then automate that sequence with publication gated on verification.
  Retain explicit source/repository selection, plan/identity validation, failure
  reporting and preserved staging. Implemented for the user-authorized 2026-10-11 rebuild.
- Repository interaction requirement from the user (2026-10-12): search for
  connected repositories automatically when opening a repository selector.
  Retire the S-to-search action. Keep numbered explicit selection, manual-path
  fallback and cancellation; never silently choose or reuse a repository.
- Keep changes focused and dependency-light. Use placeholders where a decision
  is pending, with explicit boundaries and status.
- Add Pester tests for PowerShell behavior and ensure host-changing commands can
  be mocked. Run safe Linux checks plus applicable Windows checks.
- Review diffs for fixed device assumptions, destructive defaults, binaries,
  generated output, secrets, and licensing concerns before committing.
- Update architecture, safety, build, and roadmap documentation when contracts
  or project status change.
- Required before every push (user requirement, 2026-11-26; scoped 2026-12-02):
  run the quick CI checks and fix every failure first. That is
  `python tools/Test-Repository.py` (docs, links, text and tracked-artifact
  policy; ignore findings only under git-ignored folders such as `work/` and
  `dist/`) and `tools/Test-PowerShellSyntax.ps1`. For Pester, run only the test
  files that cover the changed code (and any test whose subject you touched);
  do not run the full suite for every change. Docs-only or version-string-only
  changes need no Pester run. Run the full suite only when a change touches
  shared infrastructure (test runner, common modules, build tooling) or the user
  asks; CI still runs everything. A rename, move or delete must also update
  links and references to the old path. Never push on the assumption that CI
  will catch it.
