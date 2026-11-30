# Builder script root qualification

PR A introduces explicit shell and payload roots with the baseline as the only
set. PR B will introduce release activation and ACL migration separately.
This checklist is a qualification plan, not evidence of completed native builds.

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
