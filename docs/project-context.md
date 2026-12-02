# Project context

This is the current summary of EVAC's purpose, implementation and priorities.
Status reconciled 2026-12-02. Exact historical evidence remains in dated
qualification records; it is not relabeled as a newer release.

See the [current branch and PR snapshot](branches.md) for what is on GitHub,
what has merged and what remains local. The VHDX work is consolidated in
`feature/vhdx-restore` for one draft review, with production `main` unchanged.
Product-model documentation and development-tool speedups are already on `main`.

## Products and current versions

- **Prime** is the recovery engine; **Prime TUI** is the existing console UI.
  Prime GUI remains planned. There is no stable third-party mode SDK.
- **Scout** is the disposable WinPE host and its build/runtime script set.
  Current scripts are **1.2.1.2**, released from a tag on `main` and requiring
  Builder 1.2.4. Scout uses `launcher/config.psd1` Platform.Version.
- **EVAC Builder 1.2.6** is the separate Windows setup/MSI application, versioned
  in `build/BuilderVersion.psd1`. Its native launcher avoids the initial console
  and the header hides healthy prerequisites. See the
  [Builder release](releases/builder-v1.2.6.md) and
  [Windows qualification](qualification/2026-12-01-builder-native-launcher.md).
- **Ranger** is the planned user-configurable Windows VHDX builder: an official
  user-supplied Windows ISO, EVAC's own DISM-based trimmer, selected removals and
  signed INF drivers. See the [full requirements and validation target](roadmap.md#user-configurable-ranger-vhdx-builder--planned).
  It has no implementation; Voyager is its old name. Prime is the shared engine
  and Scout and Ranger are its hosts; see the [product model](product-model.md)
  for capture modes and Ranger's qualification gates.

The owner selected the 1.2 source line after confirming VHDX capture. Latest
qualification media are [Scout 1.2.2.1](qualification/2026-12-02-vhdx-progress-overflow.md),
built from the local overflow-fix branch: artifact checks, exact optical boot,
native-counter progress and hash-verified server delivery passed. A complete
physical Windows restore and subsequent Windows boot remain unqualified by that
run. The preceding [Scout 1.2.2 synthetic restore](qualification/2026-12-01-vhdx-disk-restore-synthetic-vm.md)
is separate raw-device write/read-back evidence. These media are not tagged
public releases and do not change the released Builder/script versions above.
Delivery destinations describe the owner's personal lab, not a product requirement.

## Builder and script delivery

BuilderRoot owns the window, MSI updater, release updater, ADK setup and broker
installer. ScriptSetRoot owns configuration, profiles, build engine and runtime
payload. Inspection and builds run in separate unelevated Windows PowerShell
5.1 processes. Browser/wireless and work/output paths stay anchored to Builder
or data roots. The ten-operation SYSTEM DISM broker never runs build scripts.

Installed copies check GitHub on opening and before a build. They accept only
published stable `scout-v<version>` release assets with exact names/URLs, GitHub
SHA-256 and per-file manifest verification. Minimum Builder metadata gates
compatibility. Apply/Later is explicit; a consented elevated shell worker verifies
and atomically activates whole sets without executing downloaded scripts.
Current/previous downloaded sets and the installed baseline support fallback;
offline builds retain the verified local set. Source checkouts use local scripts.

ProgramData root/script storage grants Administrators/SYSTEM full control and
Users read/execute. Legacy writable work/output data and permissions are preserved;
writable data subfolders do not determine script storage. The operator upgraded
from 1.1.7, installed the corrected 1.2.4 candidate and successfully applied
scripts 1.2.1.2. All 164 files, the selected set, data canaries and ACLs were
verified. This first activation has no previous downloaded set; its installed
1.2.1.1 baseline remains available. See [Builder qualification](qualification/builder-script-roots.md).

The setup EXE installs Builder and offers independent helper and ADK/WinPE choices. It
verifies Microsoft downloads, presents their licenses and requests administrator
consent before installation. A different installed ADK/WinPE version triggers an
explicit replacement decision. The raw MSI installs Builder alone. Microsoft
payloads and wireless packages are not redistributed. A licensed prepared
Chromium bundle and notices are included in Builder packages.

A brief PowerShell console can appear at startup in older 1.2.4. Builder 1.2.6
uses a native launcher; this does not select a Prime GUI framework.
See the [roadmap](roadmap.md).

## Recovery workflows and boundaries

The modular Windows PowerShell 5.1 runtime exposes shared commands to the TUI,
CLI and future clients. Runtime code does not import build tooling. WIM is the
primary build artifact; ISO is explicit opt-in. The pinned AMD64/en-US ADK/WinPE
profile is 10.1.26100.9457 with mandatory PowerShell/storage/SecureStartup inputs.

- **WIM capture:** explicit offline Windows source and repository selection,
  image name and compression priority. One review/Y covers capture, full
  verification, evidence and gated publication. Failures preserve staging.
- **Windows volume restore:** empty prepared target, replacement of one chosen
  Windows partition, or whole-disk EFI/MSR/Windows reconstruction. Integrity,
  capacity and fresh identities are checked before erase. Approved preparation,
  apply, BCDBoot, evidence and verification follow. Missing-EFI preparation is
  bounded to reviewed free space or a safe shrink of the selected empty target.
- **MRIMG:** supported Reflect 8 GPT/512-byte images use their independent
  service family, verify all blocks, write the partition table last and read
  back the result. They do not depend on installed Macrium software.
- **VHDX capture:** the TUI offers one Windows/NTFS used-space-offline mode.
  Source-volume locks and fresh NTFS mapping precede offline capture, full
  sparse read-back, source-state restoration and publication. Legacy WholeDisk
  and online UsedSpace engine/API modes remain separate and are not menu choices.
- **Deployment:** generalized images remain distinct from ordinary Windows
  captures. Standalone Boot Repair and Bare-Metal Layout pages are planning
  surfaces; Restore's approved whole-disk path uses the guarded layout executor.
- **Full-machine recovery:** read-only assessment, native GPT metadata and
  capture preparation exist. Confirmed EFI/WinRE multi-payload capture and
  machine reconstruction remain future work. A volume image is not a machine backup.

Repository, offline-Windows source, image and Restore target selectors list
discovered numbered choices. Some generalized-deployment/layout planning target
fields still use manual stable identities; completing discovered choices there
is a remaining usability gap. Discovery never creates storage or
silently selects Disk 0, a volume label or drive letter. Runtime safeguards
against wiping detected boot/recovery media apply independently of lab layout.

## Evidence and remaining work

All 1,298 Windows unit tests and Linux CI passed for the current Builder/script
implementation. Native UI tests cover delayed Later, queued callbacks, Apply
handoff and cancelled elevation. Mocked tests cover offline, version/digest,
interrupted state and retention behavior; those do not replace native fault tests.

The operator reports successful uncompressed whole-disk restore, Windows boot
and sign-in, successful Maximum-compression capture/restore, MRIMG restore and
physical browser testing. Exact build identities and broader Windows-boot
results were not supplied for every report. On December 1 the owner confirms
that VHDX capture completed successfully, although it took a while. The older VHDX `.partial` capture
was reported to boot in Hyper-V; complete retained comparison/source-restoration
and publication evidence for that capture remains incomplete. Wi-Fi hardware
association is still failing/unqualified. See the [roadmap](roadmap.md) and
[qualification guide](testing-and-qualification.md).

Next work is guarded VHDX-to-physical-disk restore, followed by genuine generalized
Windows capture/deployment qualification. The normal capture UI currently requests
WindowsVolumeCapture; generalized metadata/API support is not a tested end-to-end
capture flow. See the [implementation and test plan](vhdx-restore-planning.md).
Extended script-store interruption/concurrency/multi-account qualification and
Ranger/Prime GUI work remain later tasks. The old server migration was
completed by another method and is not a current delivery task.

## Engineering and delivery

Use topic branches and PRs; `main` is production. Merge only after applicable
checks/Windows qualification and owner approval. Never rebase/force-push or
turn on auto-merge for this work. Releases are immutable-version tags on `main`.
Keep source/runtime/build/plugin boundaries, explicit mutation review and fresh
stable identities. Mock host mutations in unit tests; real tests require marked
isolated disposable infrastructure. Never commit secrets or proprietary inputs.

Operators choose output/delivery locations and verify hashes. Home-server,
Ventoy, retention and moving instructions in AGENTS and the roadmap apply only
to the owner's personal testing setup. They are not runtime distribution rules
for other users. Preserve unrelated captures, evidence and rescue tools.

See [architecture](architecture.md), [build design](build.md),
[safety](safety.md), [operation contracts](operation-contracts.md),
[restore contract](volume-restore.md) and the [roadmap](roadmap.md).
