# Loading drivers from a USB or other external drive

Use this when a controller (often storage) has no driver, so the disk and the
offline Windows install are not visible and the Driver Store cannot be searched.

## Technician flow

1. Open the Drivers page and press Enter (or **y**) at the single start prompt.
   **n** cancels.
2. The platform first searches **this computer** (the offline Windows Driver
   Store, when a Windows install is readable). If no install can be read, for
   example because the storage driver is missing, it moves straight on.
3. For every device still unresolved it then searches **every connected,
   lettered drive** (USB sticks and other volumes, except the runtime drive and
   the Windows volumes already searched) recursively and read-only.
4. Each candidate is loaded one at a time with `drvload`, PnP is rescanned, and
   the device is checked. The first candidate that makes the device start wins;
   failures move to the next one. A loaded storage driver adds a note to reopen
   the Storage or Windows pages, because disks only appear after the rescan.

There are no drive pickers, folder prompts or preview confirmations. If anything
remains unresolved the console still offers the manual INF-path fallback.

## Boundaries

- The drives searched come from a fresh storage listing taken at search time
  (falling back to the OS drive list if the storage inventory fails).
  An explicit `SearchRoot` is rejected unless it is on that fresh list.
- The search is bounded (10 folder levels, 5,000 INF files) and reports when it
  stops early. It skips reparse points, `$RECYCLE.BIN` and
  `System Volume Information`.
- Candidates are matched on hardware and compatible IDs, device class and
  architecture (amd64), ranked by match strength, class and driver date. An
  INF whose bytes change between ranking and load is refused.
- Loading affects only the running WinPE session. Nothing is written to a disk.

## Commands

| Command | Mutating | Purpose |
| --- | --- | --- |
| `drivers.external.sources` | No | List drives that can be searched. |
| `drivers.external.search` | No | Recursively search all listed drives (`SearchAllDrives`) or given `SearchRoot` drives and rank matches. |
| `drivers.auto.recover` with `IncludeConnectedDrives` (computer, then drives), `SearchAllDrives` or `SearchRoot` | Yes (session only) | Load and verify candidates from those drives. |

## Preparing the USB drive

Copy the vendor's extracted driver package (folders containing `.inf`, `.sys`
and `.cat`) anywhere on the drive. Installers (`.exe`) cannot be loaded; extract
them first. For Intel storage, the "F6" or "VMD" driver folder is the right one.

## Status

Unit tested with mocks. Not yet exercised on hardware: confirm on a machine whose
storage controller lacks a driver that the disk appears after loading.
