# Builder script root qualification

PR A introduces explicit shell and payload roots with the baseline as the only
set. PR B will introduce release activation and ACL migration separately.
The acceptance checklist remains a merge gate; completed checks are recorded below.

The PR A candidate is Builder 1.2.1 after publication of `builder-v1.2.0`;
Scout remains 1.2.0. The native results below retain their exact earlier source
identity. Main was merged after PR #7 merged, without rebasing or force-pushing.

## Current result -- 2026-11-30

Builder 1.2.4 and Scout scripts 1.2.1.2 are released. The operator confirmed the
corrected update flow worked. Read-only verification selected the downloaded
1.2.1.2 set and verified all 164 files against its manifest. Source commit:
`72428600ca9e0d469bf448083614348e58d82276`; ZIP SHA-256:
`dfe489a69a9d8941aaa42efd57f3ccebf96da93f8b24319aedd0f227e768704b`.
Store, version directory and state-file ACLs grant Administrators/SYSTEM full
control and Users read/execute. Data canaries are unchanged.

State Current is 1.2.1.2 and Previous is null because this is the first downloaded
activation. The candidate's installed 1.2.1.1 baseline remains available; a
second downloaded-set rollback and live interrupted/concurrent/adversarial
activation are not established by this result. All 1,298 Windows tests and
Linux CI passed. Offline behavior has mocked coverage; no live network cutoff
or fresh applied-set WIM/ISO build is claimed.

Public Builder 1.2.4 was rebuilt from the clean main tag at that same commit,
bundling baseline scripts 1.2.1.2; its shell code matches the accepted candidate.
Its MSI/setup and all GitHub asset digests were verified. See
[public release hashes](../releases/builder-v1.2.4.md).
The records below retain earlier source/artifact identities and their then-open
cases; current results above supersede only the cases explicitly completed.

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

### Manual 1.1.7 to 1.2.2 migration check (2026-11-30)

After uninstalling the candidate and installing the published 1.1.7 MSI, the
operator installed the 1.2.2 candidate over it. Read-only checks confirmed
Windows Installer reports 1.2.2. Both pre-existing work/output canary files
retained their SHA-256 hashes and effective permissions. The legacy root had
SYSTEM full control and Users Modify; the upgraded root and ScriptSets instead
grant Administrators/SYSTEM full control and Users read/execute only, with
protected DACLs. Existing work/output folders retain writable permissions.

The tested setup EXE SHA-256 is
`a300b6e17c59020041e62ebb55023b6f1bc3fdf5270027d1d9fc3eccc5e628c1`,
built from `340f4b8eb34f33b7422b3fe26d0e6584e4eb2bb5` (the merged main tree
is identical). No downloaded script set was active. This establishes this
manual installer migration case; it does not establish post-upgrade build
success, an in-app MSI update, multi-account attacks, cancelled UAC, or script
activation/fallback. Those cases below remain open.

### Earlier candidate evidence and remaining cases

Live release discovery after publishing Scout 1.2.1 exposed a WinPS 5.1 array
enumeration defect in Builder 1.2.2: its Check worker reported scripts 1.2.0
as current despite the published update. Builder 1.2.3 assigns and returns
the REST response before filtering, matching the MSI updater's existing
enumeration behavior. Regression tests reproduce the non-enumerated REST
array, including a full first page followed by a second page with the update.
With the corrected module under WinPS 5.1, the real public release check found
1.2.1, downloaded its ZIP and verified its GitHub digest and manifest. No
activation was performed by that check. Builder 1.2.3 bundles Scout 1.2.1,
so its live Apply/Later exercise needs a subsequent newer Scout release.

The operator installed the corrected Builder 1.2.3 candidate. Registry version,
the preserved work/output canary hashes and protected root/store ACLs were
verified. The installed updater module matches the corrected source and finds
the real published 1.2.1 release when queried from 1.2.0. Its normal Check worker
reports bundled scripts 1.2.1 as current. Scout 1.2.1.1 is prepared as the next
version for the still-pending live Apply/Later activation exercise; its manifest
requires Builder 1.2.3. No script activation is established by these checks.

The live 1.2.1.1 offer exposed a modal timer re-entry defect in Builder 1.2.3:
the 200 ms completion timer remained active during ShowDialog and repeatedly
opened the same offer. The operator closed the windows and the remaining
Builder process was stopped. No active downloaded-set state was present.
Builder 1.2.4 stops polling and guards the handler before opening a modal
dialog or requesting elevation, restarting only after the Apply worker is
assigned. Native UI regression coverage holds the real offer open across
several polling intervals, bounds the defective case at two dialogs, and
checks Apply handoff and cancelled elevation without launching an installer.
Actual installed Apply/Later activation remains pending.

The corrected Builder 1.2.4 installer candidate was built from clean commit
`cd52c275a0f12a3d077be75c766fea230d2c159d`, bundling scripts 1.2.1.1. Setup
SHA-256: `db1008b591bbe71333dc4b502856dd0842303876363b6346bc9afda609ef8e88`.
Its embedded MSI/version/checksums and delivered copies were verified. The
bounded old-lifecycle fixture reproduced two offers and failed the regression;
the corrected 15-test native UI suite passed, including delayed Later, queued
callbacks during Apply handoff and cancelled elevation. No real elevated Apply
was launched by those tests. Scout 1.2.1.1 was initially marked prerelease, then
unpublished at the operator's request. No public Builder 1.2.3 release or tag
existed; its local installer copies were removed. Scout 1.2.1.2 is prepared with minimum
Builder 1.2.4 for the next live exercise. The candidate installer is distinct
from a future public Builder release, which must be built from its main tag.

The operator installed Builder 1.2.4. Windows Installer reports 1.2.4 and the
installed shell matches the tested candidate source. Work/output canary hashes
and the protected root/store ACLs remain intact. Its Check worker reports
bundled scripts 1.2.1.1 as current, with no active downloaded-set state. Live
activation of the forthcoming 1.2.1.2 set remains pending publication.

The PR B candidate is Builder 1.2.2, allowing an upgrade from A's 1.2.1 as well
as the published 1.2.0 and legacy 1.1.x installations. The initial script-set
metadata requires Builder 1.2.2. Scout remains 1.2.0; no release tag is created.

The mocked release/activation tests and native disposable-directory tests pass
under Windows PowerShell 5.1. They cover numeric versions, minimum Builder,
official asset filtering, archive/file digests, offline worker output, corrupt
state recovery, approved retry after interrupted publication, current/previous
retention and refusal to prune a leased set. Native tests exercise child handles,
rename denial, junction refusal and the real Apply/Later dialog. Packaging tests
use clean committed disposable repositories with tags on main; dirty trees and
tagged feature-only commits are refused.

The MSI now embeds a dedicated initializer executable with its trusted
controller source. It does not execute an installed script as SYSTEM or use
LockPermissions on the legacy writable paths. Bootstrap tests compile the real
wrapper with a harmless embedded function, exercise protected temporary
compilation, and verify success/failure exit codes. They do not inspect or
mutate live ProgramData. No host MSI upgrade or live data-root ACL migration
was performed; the complete installer/upgrade cases below remain open.

The Builder 1.2.2 MSI built from clean source
`d14f4565ffcb5fc34d2e84da19c6d540fd3078ab`, staging 206 files. SHA-256:
`679499c0f71bb980fa1145f578424e13e0d570fd8a7725d47d8a2355bebd47a9`.
Read-only inspection confirmed its embedded initializer is a deferred,
non-impersonating executable action (MSI type 3074). After merging main, the
Windows PowerShell 5.1 suite passed all 1,293 tests with no failed containers.
The final first-startup baseline selection change also passed its 15-test
updater suite. These are unit/bootstrap/packaging checks, not a live upgrade.

Legacy root ACLs may give SYSTEM full control and Users Modify without giving
Administrators WRITE_DAC. The elevated worker scopes backup/restore privileges
to migration, preserves data-child ACLs by handle without taking ownership,
and opens/creates children relative to a pinned parent. Existing caches with
unsafe ACLs and parent rights broader than the supported legacy Modify grant
are refused. The cases below remain required before merge.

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
