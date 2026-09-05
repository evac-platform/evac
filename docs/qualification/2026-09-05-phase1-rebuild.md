# Phase 1 discovery candidate rebuild — 2026-09-05

## Scope

This record covers the fresh Windows/ADK build containing the corrected WinPE
console input, session bootstrap, read-only discovery collector, and detailed
storage inventory presentation. It does not authorize capture, image apply,
partitioning, formatting, boot repair, BCD mutation, or any other destructive
operation.

## Environment and inputs

- Source commit: `a1e8cbd753a552d2bec850243f4b350ab09a9a75`
- Source tree: clean
- Build profile: `winpe-recovery-amd64-26100` version `1.0.0`
- ADK and WinPE add-on: `10.1.26100.2454`
- WinPE source: `10.0.26100.1`, AMD64, `en-US`, index 1
- Source SHA-256:
  `fbcbdb1c6651ab3a69384e9d4f95f2c02321318603849453b252e21e827c8197`
- Integration root: `C:\WinPE-Recovery-Integration`
- Plan ID: `93b85489-ca98-4bbd-b4b3-df9a2dd1b4d9`

## Result

The marked elevated Windows integration build completed using the existing
PowerShell DISM cmdlet path. All twelve required neutral and `en-US` optional
component packages were identity-checked, installed in profile order, and
verified before commit. Runtime payload hashes, source immutability, output
provenance, checksum sidecar, and WIM index inspection passed.

- Output: `C:\WinPE-Recovery-Integration\dist\WinPE-Recovery.wim`
- Output SHA-256:
  `a1a38cc97e219f361412379ff494525f58df7b69395f6bdad380fe8fd3ab0c10`
- Build result: `Completed`
- Artifact verification: `IsValid = true`
- Source unchanged: `true`
- Marked workspace removed: `true`

The verified WIM, provenance, and checksum were atomically copied to the
identified removable `Ventoy` data volume as `WinPE-Recovery.wim`, retaining
the previous files as timestamped backups.

## Regression diagnosis

A temporary diagnostic change forced the standalone ADK `dism.exe` backend.
That path failed while attaching the offline PE provider to the mounted image
with `0x80070057` and surfaced as DISM exit 87 on the first package. The
previously qualified PowerShell DISM cmdlet backend remained functional on the
same host and completed the build after the forced backend was removed. No
package-order, source-WIM, or optional-component change was required.

## Validation

- Pester `6.1.0`: 341 passed, zero failed/skipped
- PowerShell syntax validation: passed
- Repository validation: passed
- `git diff --check`: passed
- GitHub Actions run `33994981123`: passed

The candidate still requires a physical discovery-only boot and runtime
qualification. A successful build and static artifact verification do not
claim that result.
