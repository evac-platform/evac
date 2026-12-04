# Technician TUI interaction model

The TUI follows one rule: **no input without a decision**. Enter selects or
executes, Escape cancels or returns, and Q quits where appropriate. Routine
success remains visible without an acknowledgement key.

## Console presentation

The console TUI is the priority; a future GUI can use the same Prime commands
without changing the recovery engine. On Windows console hosts that support
buffer writes, Scout highlights the selected row and updates only changed rows
in place. The accent uses CSO yellow (#FFC700) where the console palette is available. Narrow consoles keep the active shortcut visible. Other hosts keep
the plain-text renderer. Restore review and confirmation are unchanged.

Scout draws its detailed ASCII logo from `launcher/StartupLogo.Large.txt` when
the console has room, and falls back to the compact `launcher/StartupLogo.txt`.
The replaceable logo appears after
WinPE starts. Its progress bar advances as existing startup stages resolve and
hands off directly to the menu. Startup warnings remain visible and the normal
log files still capture the routine details. Noninteractive starts and small
consoles keep the plain-text startup path.

## Historical interaction audit

These counts describe recorded checkpoints, not current per-workflow input
counts. Current repository/image selectors discover choices; Capture and
Restore use a complete review/Y followed by guarded execution and verification.
Generalized-deployment/layout planning still has manual stable-target fields;
replacing those with discovered numbered choices remains a usability gap.

Counts are semantic technician inputs/screens from the 2026-09-13 physical-test
path, not individual characters typed inside a required value.

| Workflow | Before inputs / screens | Required decisions | Removed | After inputs / screens |
|---|---:|---|---|---:|
| Home/status | 1 / 2 | Select status | success acknowledgement pattern | 1 / 1 |
| Storage inventory | 1 / 2 | Select inventory | routine continuation | 1 / 1 |
| Network inventory | 1 / 2 | Select inventory | routine continuation | 1 / 1 |
| Network driver recovery | 7 / 7 | Select action; provide INF path | open-before-start, typed low-risk confirmation, recovery yes/no, external-IP target, DNS target | 2 / 2 |
| Diagnostics/providers | 1 / 2 | Select inspection | routine continuation | 1 / 1 |
| Images catalog | 2 / 2 | Select Images; enter one explicit repository path | none; repository selection is required | 2 / 2 |
| PowerShell/CMD | 1 / 1 | Select tool | none | 1 / 1 |
| Time status/sync | 2 / 2 | Select Time & Date; choose operation | none; the submenu choices are real decisions | 2 / 2 |
| Dump Analytics, one destination | 2 / 3 | Select dump | destination acknowledgement | 1 / 2 |
| Dump Analytics, multiple destinations | 2 / 3 | Select dump; select destination | none; destination is ambiguous | 2 / 3 |
| Capture planning | 8 inputs / 1 result | numbered offline Windows installation; repository and destination identities; friendly name | fresh discovery supplies source root, stable disk/partition identities, and byte size together | 5 inputs / 1 result |
| Deployment planning | placeholder | repository and generalized Image Set; stable repository/target identities; target roots; replacement acknowledgement when applicable | fresh inventory supplies target sizes and rejects active boot/system targets | 11 inputs / 1 result |
| Boot-repair diagnosis/planning | 6-7 inputs / 1 result | numbered offline Windows installation; numbered EFI partition on the same disk; existing-BCD acknowledgement only when applicable | fresh discovery supplies all roots and stable identities | 2-3 inputs / 1 result |
| Bare-metal layout planning | placeholder | repository; available Image Set UUID; target stable disk identity | layout is read through the command surface and fresh inventory rejects unsafe disk state | 3 inputs / 1 result |
| Staged capture execution | new | one complete review and Y/N confirmation | none | verification, evidence and publication run automatically |
| Deployment execution | new | explicit execution review and exact target-bound phrase | none | prepared empty target only; separate structural verification |
| Boot-repair/layout execution | unchanged | explicit source/target, plan review, and confirmation choices | none | unavailable in TUI |

Destructive workflows retain content-bound plan review and exact affirmative
confirmation immediately before disk wipe, format, repartition, image apply,
boot mutation, or other material data-loss risk. Runtime driver loading remains
content-revalidated but does not borrow destructive-operation confirmation UX.

## Network and driver state

Driver recovery reports the ordered chain independently:

1. `DRIVER_PACKAGE_LOADED`
2. `DEVICE_FUNCTIONAL`
3. `NETWORK_CONFIGURED`
4. `NETWORK_CONNECTED`

A zero `drvload` exit code establishes only the first state. After each
compatible candidate, the workflow rescans PnP and inspects device problem
codes. A non-zero PnP problem code produces
`DRIVER_LOADED_DEVICE_FAILED` and automatically advances to the next candidate.
Only functional verification may produce `NETWORK_ADAPTER_RECOVERED`.

Connectivity is classified from a fresh adapter/IP snapshot, default route,
bounded gateway probes, bounded probes to more than one external IP, and DNS:

- `OFFLINE`: no adapter is available.
- `LINK_ONLY`: an adapter exists without usable IPv4 and a default route.
- `LOCAL`: usable IPv4/default route and gateway reachability, without external connectivity.
- `LIMITED`: partial or contradictory reachability, including external IP without DNS.
- `INTERNET`: at least one external IP is reachable and DNS succeeds.

The TUI displays only cached connectivity in its header. A background
PowerShell invocation refreshes the snapshot every 30 seconds, in one
long-lived runspace that imports the networking module only once; the first
refresh starts 10 seconds after the TUI opens so it never competes with the
first page load. Redraw and key handling never run the full probe. Driver
recovery promotes its just-verified snapshot immediately.

## Responsiveness

- **Frame writes.** A frame is padded once and written with a single console
  call. Identical frames are skipped, and when only some rows changed (normally
  the clock) only those rows are repainted. Prompts, a changed line count or a
  failed cursor move fall back to a clear-and-repaint of the whole frame, and
  any workflow that prompts below the frame forces that clean repaint when it
  returns, so no prompt text is left behind.
- **Immediate acknowledgement.** Opening a read-only page paints a
  `Loading <page>...` message before its command runs.
- **Load time and cache.** The status line shows `(loaded in N.Ns)` for the
  current read-only page. Home, Storage, Network, Diagnostics and Imaging
  Providers keep their last successful view for 15 to 300 seconds (`CacheSeconds`
  in the page definition); a reused view says `(cached Ns ago - press R to
  refresh)`. `R` reloads the current read-only page. Failed loads are never
  cached, and every interactive workflow clears the cache when it returns
  because it may have changed what those pages describe. Pages that start
  workflows or consoles are never cached. Planning, execution and confirmation
  flows always take their own fresh inventories; the cache only serves the
  read-only display pages.
- **Volume lookup.** Storage inventory resolves every partition's volume from
  one `Get-Volume` call instead of one query per partition (about 1.0 s down to
  0.1 s for six partitions in WinPE). A partition whose volume cannot be matched
  unambiguously still uses the original per-partition query.
- **Startup.** The installed-driver inventory, the slowest module initializer
  (about 10 s in WinPE), runs in a background runspace alongside Environment,
  Storage, Networking and Diagnostics and is joined in its original position, so
  module order, context shape and failure handling are unchanged. The diagnostic
  PowerShell starts a fresh launcher context and benefits equally.

## Persistent status and clock

Every normal frame displays `NET: <state> | <transport> | <IPv4>` when those
fields are known. The latest recovery or analytics outcome is retained in the
footer as `LAST:` after navigation.

The clock is derived again on every timed redraw and includes seconds and the
runtime local timezone abbreviation. It carries `[UNVERIFIED]` until the
retained time state says trusted network synchronization succeeded. Offline
Windows timezone discovery remains diagnostic evidence only and is never
applied to the WinPE runtime automatically.

## Guarded staged capture

The Capture page displays one review of the selected Windows source and stable
identities, repository, staging writes (including disk-backed DISM scratch and
diagnostics), verification/checksum/evidence writes, and final publication path.
One affirmative `Y` or `yes` starts the sequence; other input cancels before
capture. No exact phrase needs to be typed by the technician.

Shared services still enforce content-bound challenges, fresh storage identity
validation, immutable plans and checkpoint journals. The TUI uses those service
challenges internally only within the approved capture sequence. Verification,
evidence and publication plans must match the approved capture operation,
ImageSetId, repository and paths. Verification must pass before evidence is
recorded, and evidence must succeed before publication. Failures stop the
sequence and preserve staging without retry. No approval or challenge is saved
in TUI state. DISM uses scratch storage and a persistent native log beneath the
owned staging directory. Capture failures also retain `capture-failure.json`
and show technical details in the result and analytics history.

## Restore target preparation

Restore asks one extra question after the image: `1` use an existing empty Windows
partition (default, nothing erased), `2` replace a Windows partition (format it),
`3` wipe a whole disk and rebuild it. Options 2 and 3 verify the image first, show
what is not offered and why, then show one review (disk model, size, bus and
serial; every partition that will be destroyed; the new layout; the image
checksum) and ask a single `y`. No typed phrase is needed; the service challenges
are generated and consumed internally. After the erase, drive letters are
assigned and the restore continues without a second prompt. When no target is
eligible, the screen lists the reason for each candidate (at most six lines).
## Restore completion choices

WIM/Windows volume, MRIMG and VHDX restores include the completion choice in the
existing final review/confirmation. No second erase confirmation is added:

- **Y/y**: restore, verify, and stay in recovery (the normal completion behavior).
- **R/r**: restore, verify, and reboot.
- **S/s**: restore, verify, and shut down.

`yes`, `reboot` and `shutdown` are also accepted in either case. Blank or any
unrecognized response cancels the restore; it never silently approves a write
or selects a power action. WIM erase/format/missing-EFI preparation carries the
choice through to the final restore without asking again. Choices apply to one
attempt only, not later restores.

Failure, cancellation or absent/failed verification keeps recovery available.
WIM requires its separate, operation-bound structural verification to pass;
MRIMG must complete its verified read-back, and VHDX must report verified logical
read-back. Restore success still does not establish that Windows boots.

The UI queues a selected action only in a confirmed WinPE context. The launcher
performs it using the context-owned `wpeutil.exe` after restore cleanup, source
custody release and TUI-worker cleanup. The `evac rollout` launcher follows the
same completion choice. Missing utilities or a native power-command failure are
reported instead of being treated as a successful power action. Reboot does not
choose a firmware boot device or change the VHDX destination-offline policy.

## Guarded deployment

The Deployment page keeps plan-only use as the default. `E` opens a separate
review of the exact generalized image and index, repository disk/partition,
target disk, Windows and EFI partition identities and roots, every mutation,
and warnings. The exact target-bound phrase is required immediately before
`deployment.execute`. The shared service revalidates the image and fresh target
state and requires an empty prepared Windows root; it never clears or formats
an existing installation. Planning acknowledgement does not bypass this rule.

Successful execution passes its returned verification plan to
`deployment.verify`. The result distinguishes failed or cancelled execution,
possible partial changes, and offline structural verification. Passing that
verification does not establish that Windows boots. No automatic retry occurs,
and no plan or challenge is retained in TUI state.

## Windows installation selection

Capture and Boot Repair begin with fresh read-only `windows.installations`
discovery. The technician chooses a numbered accessible offline installation;
its root, disk and partition stable identities, and source byte size travel
together from that snapshot. No disk identity or size is typed manually.
The running recovery environment is explicitly labelled using its actual runtime
root, including when its RAM disk is absent from physical storage inventory.
It cannot be selected. Locked volumes are shown as inaccessible with Windows
presence unknown; they are not presented as confirmed installations.

Boot Repair then asks for one numbered accessible EFI partition on that same
disk. Its path and stable identity are supplied together. No partition is
mounted, unlocked, formatted, or selected by default. No available installation,
invalid choices, and failed discovery stop the workflow. Blank selection cancels.
Existing execution reviews and content-bound confirmation remain required.
Capture destination repository identity prompts are unchanged.
These presentation changes require a new WIM/ISO and do not qualify Windows
capture, deployment, or boot behavior on additional hardware.

## Connected repository search

Images, Capture, Deployment, and Bare-Metal Layout repository prompts accept
`S` to search connected local partitions for `EvacImages/repository.json`.
The shared read-only `images.repositories` command uses fresh storage inventory,
checks only known marker locations, prefers drive-letter access paths, and
avoids duplicate entries for aliases of the same partition. It neither crawls
files recursively nor creates, unlocks, mounts, or connects storage.

The numbered list shows repository friendly names, current paths, disks, and
partitions. Invalid markers and missing stable identities are not selectable;
unreadable roots are reported while other roots remain searchable. There is
no automatic selection, including when only one repository is found. Blank
selection cancels, and arbitrary repository path entry remains available.

A searched Capture or Deployment selection carries its stable disk/partition
identities into planning, removing the manual repository identity prompts.
The fresh catalog must retain the selected repository UUID. Service-level
source/destination revalidation and exact execution confirmation still apply.
Capture planning through search takes four inputs: Windows choice, S, repository
choice, and image name, followed by the existing separate execution review.
Typed paths and previously remembered paths retain manual identity entry.
Repository creation remains outside the TUI; a repository must be provisioned
before search can discover it.


## Combined capture and restore candidate (2026-10-12)

Scout opens the main menu before starting read-only disk detection. In Deployment,
press **S** to rescan drives after connecting or disconnecting media. Restore
and Deploy Generalized Image share the inventory for source discovery. VHDX and Macrium
also use it to list candidate destination disks. No image search runs at startup.
The inventory is not an authorization to write: planning and execution still
recheck live identities and require explicit confirmation.

Restore Windows Volume (Deployment menu) uses automatic repository search, numbered image/empty Windows/EFI selection, one full review and Y/N approval, then automatic structural verification. Existing source/target data is not erased. Repository search starts on entry; S in Deployment rescans drives.

## Image selection (2026-11-24)

Deployment and Bare-Metal Layout list available catalog images by friendly name,
identity and capture type, and require a numbered selection instead of UUID entry.
Deployment lists only generalized deployment images. When none exist, it directs
ordinary Windows captures to Restore Windows Volume (Deployment menu). Blank cancels;
unavailable images cannot be selected and no single entry is chosen automatically.
Layout eligibility is still validated after selection, before any layout plan.
Prefer discovering and listing choices throughout future workflows; keep manual
entry as a fallback when discovery is unavailable.

## Full failure details (2026-11-24)

Queued progress update: checksum and inspection activities redraw one console
line instead of printing periodic heartbeat records. Measured byte work shows
a bounded completion bar and percentage; stages without native measurements
show an animated activity bar and elapsed time. WIM application suppresses
native progress repaint records within that call's scope and uses the same
bar. Integrity/verification flags, scratch paths, DISM logs and original errors
are preserved. Redirected output receives bounded start/end stage summaries.
This source change is for the next build; it is not present in r2.

Result text wraps to the console width, including long paths and identifiers.
Overflow is marked with a full-details hint. Press D from the main screen to
read a paged snapshot of the complete current result, latest operation detail
and footer message. Enter advances a page (or closes on the last page), P goes
back and Q closes the viewer. Viewing details never refreshes or reruns the
operation. Closing preserves the original result and returns to the menu.
The viewer uses the console dimensions and does not require scrollback or
additional Windows applications.

## Menu layout (v1)

The main menu lists only the terminals and submenus. Pages stay
a flat registry; `Get-PrimeTuiMenuDefinitions` decides where each is listed.
Number entry, Up/Down and Enter act on the current menu. Esc returns to the
main menu. First boot and Esc show only the menu, with no status text
underneath; Platform Status is under System Information.

- Main Menu: Capture >, Deployment >, Open Diagnostic PowerShell,
  Open Command Prompt, Maintenance & Tools >, System Information >
- System Information is always the last main-menu option (currently number 6).
  Place future main-menu additions above it.
- Capture: Capture, Capture Whole Disks to VHDX
- Deployment: Restore Windows Volume, Deploy Generalized Image,
  Bare-Metal Layout Plan. Add future deployment workflows here.
- System Information: Home / Platform Status, Storage, Network, Diagnostics,
  Imaging Providers, Images, Dump Analytics
- Maintenance & Tools: Boot Repair Plan, Automatic Driver Recovery, Time & Date,
  Open Web Browser
