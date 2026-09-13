# ADR 0009: Network time validation and runtime driver recovery

- Status: Accepted
- Date: 2026-09-13

## Context

Physical WinPE evidence showed a usable DHCP network but no trusted timestamps
because the image does not contain `w32tm.exe`. The same run also showed many
ProblemCode 28 devices while the product exposed only a manually selected,
confirmation-heavy single-INF workflow. A native loader accepting an INF does
not prove that the target device became functional.

## Decision

Time validation uses dependency-free SNTP over UDP 123 when networking is
usable. It validates reply structure and request correlation, records all
samples and their median reference, and calculates the runtime/reference UTC
delta. The runtime clock is left untouched within tolerance, corrected with
`Set-Date` only inside a bounded seven-day policy, and never inferred from an
offline Windows timezone. Failure is non-blocking and leaves timestamp trust
false.

Automatic driver recovery is a distinct low-risk execution command. It reads
only discovered offline Windows Driver Stores, targets current ProblemCode 28
devices in recovery-value order, and ranks INF packages by hardware-ID match,
compatible-ID match, class, architecture, and driver date. Every candidate is
hashed, attempted at most once, followed by PnP rediscovery, and judged by a
fresh device-state query. It never loads all INFs and never targets a working
adapter merely because another interface lacks IP configuration.

One technician initiation authorizes this runtime-only candidate cycle. It
does not require destructive-operation language, a typed phrase, or per-INF
approval. Existing strong confirmation remains mandatory for disk, filesystem,
deployment, capture publication, and other persistent or destructive actions.

## Consequences

Evidence written after a successful clock correction uses corrected time.
Networks that block UDP 123 continue with an explicit untrusted-time state and
the manual time menu remains available. Automatic recovery can leave some
low-value devices untouched and reports exhausted/no-match targets without
blocking other recovery work. Detailed ranking and attempt evidence is kept in
analytics while the console presents a short result.
