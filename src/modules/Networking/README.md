# Networking

The initial implementation is `modules/Networking/Recovery.Networking.psm1`.
It provides read-only adapter, driver, and IP configuration discovery with
NetAdapter/NetTCPIP and CIM fallbacks. Connectivity probes require an explicit
target and are never run during startup. Network configuration remains future,
opt-in work; offline operation and credential redaction must remain supported.
