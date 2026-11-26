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
