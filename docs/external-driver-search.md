# Loading drivers from a USB or other external drive

Use this when a controller (often storage) has no driver, so the disk and the
offline Windows install are not visible and the Driver Store cannot be searched.

## Technician flow

1. Open the Drivers page and answer **u** (USB/external drive) at the first
   prompt. The same **u** choice is offered if offline recovery leaves targets
   unresolved.
2. The platform lists every lettered drive except the WinPE runtime drive,
   with USB and other external media first. Choose a drive by number. You may
   enter a folder on that drive to narrow the search; blank searches the whole drive.
3. The drive is searched **recursively** (read-only). The preview shows, for each
   device missing a driver, how many matching INFs were found and the best one.
4. Answer **y** to load. Nothing loads before that.

Each candidate is loaded one at a time with `drvload`, PnP is rescanned, and the
device is checked. The first candidate that makes the device start wins; failures
move to the next one. A loaded storage driver adds a note to reopen the Storage
or Windows pages, because disks only appear after the rescan.

## Boundaries

- The drive is always chosen by the technician from a fresh list; it is never
  inferred from a letter, label or order, and the command rejects any drive
  that was not in that fresh list.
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
| `drivers.external.search` | No | Recursively search one listed drive and rank matches. |
| `drivers.auto.recover` with `SearchRoot` | Yes (session only) | Load and verify candidates from that drive. |

## Preparing the USB drive

Copy the vendor's extracted driver package (folders containing `.inf`, `.sys`
and `.cat`) anywhere on the drive. Installers (`.exe`) cannot be loaded; extract
them first. For Intel storage, the "F6" or "VMD" driver folder is the right one.

## Status

Unit tested with mocks. Not yet exercised on hardware: confirm on a machine whose
storage controller lacks a driver that the disk appears after loading.
