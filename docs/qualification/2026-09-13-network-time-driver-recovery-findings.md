# 2026-09-13 network-time and driver-recovery findings

## Evidence reviewed

The authoritative physical evidence is the 2026-09-14T16:26:30Z set copied
from the qualification media. It was produced by embedded commit `d2933f0` and
passed runtime qualification, preflight, and discovery.

The run proved that the Realtek USB GbE controller was usable with DHCP address
a private LAN address, its gateway, and DNS configuration. The Intel AX210 was
visible without IP configuration. This is not sufficient evidence of a missing
Wi-Fi driver and the working Realtek driver must not be replaced.

Time evidence showed the correct Eastern timezone, `-240` minute offset, active
DST, and matching offline Windows context, while the absolute runtime clock was
approximately one day ahead. Synchronization was skipped solely because
`w32tm.exe` was absent, leaving timestamp trust false despite usable networking.

## Implemented correction

Startup now validates UTC with dependency-free SNTP, calculates and records the
delta, and corrects an in-policy delta before later evidence timestamps and
filenames are generated. Failure remains non-blocking and produces one concise
warning. Offline timezone data never authorizes the correction.

Automatic driver recovery now selects current ProblemCode 28 targets in
network/storage/USB priority order, searches only discovered offline Driver
Stores, ranks compatible architecture/class/hardware-ID packages, revalidates
hashes, and cycles candidates. Every `drvload` attempt is followed by PnP
rediscovery and fresh target-state verification. A successful native exit code
without a started device is recorded as a failed candidate and recovery moves
on. Low-value devices are excluded unless explicitly requested.

## Qualification status

Implementation and automated validation do not constitute a physical pass.
The next WIM must be booted on the same laptop with wired networking to verify
UDP 123 reachability, one-day correction, corrected evidence filenames, actual
offline Driver Store matching, candidate cycling, and PnP state transitions.
