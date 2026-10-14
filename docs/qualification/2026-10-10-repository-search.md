# Connected repository search candidate - October 10, 2026

The Images, Capture, Deployment, and Bare-Metal Layout repository prompts now
offer `S` to search connected local partitions. The new read-only
`images.repositories` command checks known `RecoveryImages/repository.json`
locations against fresh inventory, prefers readable drive-letter paths, and
returns bound disk/partition identities with each marker. It does not recurse,
connect network storage, mount, unlock, create, or select a repository.

The technician selects a numbered friendly name and current path. Capture and
Deployment then use that selected repository's stable storage identities without
manual identity entry. A fresh catalog must retain its selected UUID before
planning. Arbitrary manual paths remain available with manual identity entry.
Invalid markers, missing identities, failed discovery, and invalid choices do
not authorize planning or execution. Existing confirmation gates are unchanged.

## Validation

- 131 focused unit tests passed under Windows PowerShell 5.1 / Pester 6.1.0:
  command catalog/dispatch, TUI workflows, Windows selection, repository search,
  and guarded capture/publication/deployment interactions.
- Eight new repository-search tests cover fresh identity binding, readable path
  preference, inaccessible roots, invalid markers, explicit numbered choice,
  manual path preservation, cancellation, empty search, capture destination
  binding, and changed repository identity rejection.
- PowerShell syntax, diff whitespace, and source-only repository policy/link
  checks passed. Cross-platform checks ran on Windows; no Linux-host run is
  claimed.
- The user-requested `G:\RecoveryImages` repository was provisioned on the
  verified NTFS tools USB partition and accepted by the existing marker and
  catalog services as an empty repository.
- Native host discovery and the production TUI selector with scripted input
  found and selected `Tools USB recovery images`, retaining both physical stable
  identities. This exercised real storage discovery and marker reads without
  mocks. No capture or deployment was executed.
- All 18 independent build artifact checks passed.
- The unmodified standard ISO booted to Home / Platform Status in the fixed
  disposable Generation 2 VM. Home reported Succeeded, required modules
  initialized, wired Internet connectivity, and trusted network time. Opening
  Images displayed the new search prompt in the native WinPE console.
- The ISO was copied to the physical Ventoy USB and SHA-256 verified. The
  qualification VM was returned to Off; prior candidates were preserved.

## Exact candidate

- Base commit: `5a34648866eccd8448ef2e00d72ea6a70d1aca84` plus uncommitted
  changes recorded in provenance.
- Build plan: `6761ec42-6f7b-4b19-8410-3f3d07c0e060`.
- WIM: `WinPE-Recovery-RepositorySearch-20261010.wim`.
- WIM SHA-256: `b16e4627b59ab69550f2983d033b8c370500a30306603a0876dafcce59dd0c0b`.
- ISO: `WinPE-Recovery-RepositorySearch-20261010.iso`.
- ISO SHA-256: `14fdba653565b9503eeed56f342aa50ccff340fdbaa0ef044879b506ea5b5f38`.
- Pinned AMD64 en-US ADK `10.1.26100.2454`; source WIM unchanged and marked
  workspace removed by the guarded builder.

Native discovery/selector JSON, artifact verification, USB-copy verification,
and inspected VM screenshots are retained under the October 10 `what-x20/work`
chat workspace. The physical tools USB was tested from the Windows host, not
attached to the qualification VM. Physical WinPE repository selection and real
offline Windows capture remain field tests. This is an uncommitted qualification
candidate, not a signed release.
