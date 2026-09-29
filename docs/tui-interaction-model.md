# Technician TUI interaction model

The TUI follows one rule: **no input without a decision**. Enter selects or
executes, Escape cancels or returns, and Q quits where appropriate. Routine
success remains visible without an acknowledgement key.

## Interaction audit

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
| Capture planning | placeholder | source root; stable source/destination identities; byte size; repository; friendly name | none; all values bind the immutable simulation | 8 inputs / 1 result |
| Deployment planning | placeholder | repository and generalized Image Set; stable repository/target identities; target roots; replacement acknowledgement when applicable | fresh inventory supplies target sizes and rejects active boot/system targets | 11 inputs / 1 result |
| Boot-repair diagnosis/planning | placeholder | stable disk/Windows/system partition identities; Windows/system roots; existing-BCD acknowledgement only when applicable | fresh inventory binds the explicit pairing before bounded diagnosis | 6-7 inputs / 1 result |
| Bare-metal layout planning | placeholder | repository; available Image Set UUID; target stable disk identity | layout is read through the command surface and fresh inventory rejects unsafe disk state | 3 inputs / 1 result |
| Capture/deployment/boot-repair/layout execution | unchanged | explicit source/target, plan review, and confirmation choices | none | unavailable in TUI |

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
PowerShell invocation refreshes the snapshot every 30 seconds; redraw and key
handling never run the full probe. Driver recovery promotes its just-verified
snapshot immediately.

## Persistent status and clock

Every normal frame displays `NET: <state> | <transport> | <IPv4>` when those
fields are known. The latest recovery or analytics outcome is retained in the
footer as `LAST:` after navigation.

The clock is derived again on every timed redraw and includes seconds and the
runtime local timezone abbreviation. It carries `[UNVERIFIED]` until the
retained time state says trusted network synchronization succeeded. Offline
Windows timezone discovery remains diagnostic evidence only and is never
applied to the WinPE runtime automatically.
