# ADR 0001: Initial supported WinPE build profile

- Status: Accepted
- Date: 2026-09-02

Implementation update (2026-11-30): the supported profile now pins ADK/WinPE
`10.1.26100.9457`, matching the consented prerequisite setup. The initial target
below is retained as the decision's original checkpoint; exact-version/package
validation remains mandatory. See the [current profile](../../build/profiles/EVAC-Scout.amd64.psd1)
and [setup provenance](../adk-prerequisite-setup.md).

## Decision

The first qualified build target is AMD64 Windows PE from Windows ADK
`10.1.26100.2454`, serviced with the current applicable ADK update. The initial
runtime language is `en-US`. ARM64 and additional languages require separate,
reviewed profiles and qualification results.

The repository-owned profile is
`build/profiles/WinPE-Recovery.amd64.psd1`. Operators explicitly provide the
matching local `WinPE_OCs` directory; the project does not discover, download,
or redistribute ADK content.

The profile installs language-neutral and matching `en-US` packages in this
order:

1. WinPE-WMI
2. WinPE-NetFX
3. WinPE-Scripting
4. WinPE-PowerShell
5. WinPE-DismCmdlets
6. WinPE-StorageWMI

Each neutral package is immediately followed by its language package. This
provides the PowerShell runtime used by `startnet.cmd`, the storage cmdlets used
by discovery, and DISM cmdlets reserved for native imaging workflows.

Profile resolution is read-only. It requires every declared CAB, records each
SHA-256, and rejects traversal, duplicate paths, or unexpected schema values.
Planning rejects a selected WIM whose architecture or version does not match
the profile. After mounting the isolated staged WIM, execution uses DISM package
metadata to verify every profile CAB's identity, architecture, language, and
version before the first package is installed. After servicing, it separately
queries mounted-image package state and validates the offline PowerShell,
Storage, and DISM payload before commit.

## Consequences

- The guarded build entry points require an explicit optional-component root.
- Arbitrary optional CABs remain available as supplemental, operator-supplied
  components after the required profile packages.
- A successful build is still not considered boot-qualified until the marked
  Windows integration harness and disposable UEFI/Ventoy boot tests pass.
- ADK security and servicing updates do not silently change the repository
  profile. Maintainers must review updated package metadata and qualification
  results before changing this decision or adding a new profile.

## Amendment: ADK 10.1.26100.9457 (2026-11-30)

Microsoft's ADK download links serve only the current release, and unified
setup installs it. The profile therefore moved from `10.1.26100.2454` to
`10.1.26100.9457`. The exact-version check, ordered package set and hashing are
unchanged. Earlier qualification records remain valid for 2454 only.

## References

- [Download and install the Windows ADK](https://learn.microsoft.com/en-us/windows-hardware/get-started/adk-install)
- [Download and install Windows ADK patches](https://learn.microsoft.com/en-us/windows-hardware/get-started/adk-servicing)
- [WinPE optional components reference](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/winpe-add-packages--optional-components-reference?view=windows-11)
