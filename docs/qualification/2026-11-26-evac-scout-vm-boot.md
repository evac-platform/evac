# EVAC Scout 1.1.0 (20261126) - exact-ISO VM boot

First media built after the EVAC rename (steps 1-7). This records what was
actually checked; it is not a physical-hardware or restore qualification.

## Candidate

- Source commit: `258cc3ef0e93266c4fda0ab1e2a40f0cbfd17698` (clean tree).
- `dist/EVAC-Scout-1.1.0-20261126.wim`
  SHA-256 `6f878e0ffbbb9ba4a843805eb9dc1b4772a3a9c9d5d7c098c27e33b987d37e3e`
- `dist/EVAC-Scout-1.1.0-20261126.iso`
  SHA-256 `1a366a0448a0ce00f678db4b29304ca1da520a873ac0e9bb2ebf99cf308fe18b`
- Source WIM: the local ADK 10.1.26100.2454 `winpe.wim`
  (SHA-256 `fbcbdb1c6651ab3a69384e9d4f95f2c02321318603849453b252e21e827c8197`),
  unchanged by the build. Built with `build/Invoke-ScoutBuild.ps1 -IncludeIso`
  from Windows PowerShell 5.1 through the reinstalled Scout elevation broker.
- `build/Test-ScoutBuildArtifact.ps1`: `IsValid` true.

## VM boot (disposable Hyper-V Gen 2 UEFI VM `EVAC-Scout-Qualification`)

Booted with `Start-VMFromDvd` from the exact ISO above. Observed from console
screenshots:

- `startnet.cmd` ran the new launcher; "EVAC Prime" bootstrap completed
  (Environment, Storage, Networking, DriverLoading initialized; Diagnostics
  disabled by configuration, as in the previous build).
- Main menu showed "EVAC Prime" with the six entries in the required order.
- `wpeutil UpdateBootInfo` then `PEBootType` = `Ramdisk:OpticalDrive`.
- `X:\EVAC\launcher` contains `config.psd1`, `ConsoleHost.ps1`, `evac.ps1`,
  `Start-Prime.ps1`.
- `evac.ps1 scan` initialized Prime and listed both VM disks read-only.
- The command prompt title reads "EVAC Scout Command Prompt".

## Not covered

Capture, restore, deployment, `.mrimg` restore and Wipe Disk were not run on
this image; wireless, browser and Windows-boot-after-restore were not tested; no
physical hardware was used. The previous stable ISO was not modified. The
Test-PrimePlatform runtime self-test was not run.

## Environment notes

- The first boot attempts failed for host reasons: insufficient free RAM for the
  VM's 6144 MB, then four attached test disks whose files had been deleted when
  the old broker was uninstalled. The four stale disk entries were detached by
  the owner; the VM's two main disks were untouched.

## r2 - candidate for physical testing (includes the portable browser)

The first build above (`EVAC-Scout-1.1.0-20261126`, 535 MB) was built without
`-ChromiumRoot` and therefore lacks the optional portable browser that earlier
1.1.0 builds carried. It is superseded and was not delivered for physical use.

- `dist/EVAC-Scout-1.1.0-20261126-r2.wim`
  SHA-256 `e0a2ceadb5c12c1468022c47efd44acab64377f088673776129defda6b7c6e60`
- `dist/EVAC-Scout-1.1.0-20261126-r2.iso`
  SHA-256 `764f2d685eac49adf9e1b05eb0ecfdf2d8e76411aaf3f80c8eb56b9f1e8c91f2`
- Same source commit and clean tree as above; built with the portable Chromium
  bundle prepared from the pinned local package. The PDH adapter was rebuilt
  with the pinned Zig 0.14.1; its binary hash equals the pinned
  `4e93ae55914ff0c09ef18b69a795f899ffafbf48e54526dd101a05296162ab30`
  (the relicensing only changed a source comment), and the bundle was
  regenerated through `tools/Prepare-ScoutChromium.ps1`.
- `Test-ScoutBuildArtifact`: `IsValid` true. Exact-ISO VM boot: EVAC Prime
  menu, `PEBootType` `Ramdisk:OpticalDrive`, `X:\EVAC\tools\chromium\chrome.exe`
  and `X:\EVAC\launcher\{Start-Prime,evac}.ps1` present. The browser was not
  launched in this check.
- Delivered: `Z:\EVAC-Scout-1.1.0-20261126-r2.iso` and Ventoy
  `/WinPE/EVAC-Scout-1.1.0-20261126-r2.iso`, both hash-verified against `dist/`.
  The stable ISO `/WinPE/winpe-revocery-platform.iso` was not changed.

## r2 - physical hardware test (owner-reported)

Run by the owner from the Ventoy stick on physical hardware. Recorded as
reported; not independently observed.

- A capture was started and was running when reported. Its completion and
  result are not yet recorded.
- Restore from a legacy `.mrimg` backup worked.

Not yet reported: capture completion, wireless, the portable browser, and
Windows booting after a restore.

## 20261128 - rebuild with the clearer VHDX capture messages

Built from clean commit `c3cc29441093fc77252340b4a2a0aaf9ca4b28da` with the same
inputs as r2 (portable browser included); adds the required/available space
detail in the VHDX capture free-space message and removes the product-specific
wording from the capture screens.

- `dist/EVAC-Scout-1.1.0-20261128.wim`: provenance records zero modified or
  untracked files; `Test-ScoutBuildArtifact` `IsValid` true.
- `dist/EVAC-Scout-1.1.0-20261128.iso`
  SHA-256 `7b4ca0f6373bceb884a0e6032b3d61c12b7aa9ee878f7397f171cf6d573b2b5e`
- Exact-ISO boot in the disposable Generation 2 VM reached the EVAC Prime main
  menu (six entries). No capture, restore or wipe was run on this build.
- Delivered to the home-server share root (hash-verified); r2 moved to
  `WinPE Recovery - Old Builds`. Not copied to the Ventoy stick.
