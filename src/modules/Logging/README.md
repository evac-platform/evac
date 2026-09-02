# Logging

The initial logging module is implemented at
`modules/Logging/Recovery.Logging.psm1`. It provides console and UTF-8 file
logging at `Debug`, `Information`, `Warning`, and `Error` levels.

`Initialize-RecoveryLogging` accepts the platform configuration and selects a
writable target in this order:

1. `Logging.Path`, when configured. A path ending in `.log` is treated as an
   exact file; any other path is treated as a directory.
2. A `logs` directory beneath the discovered platform root.
3. A platform-specific temporary directory.

Relative configured paths resolve from the platform root. Generated filenames
include a UTC timestamp and process ID. Every event also carries a UTC timestamp
and is kept on one physical line to prevent log-entry injection.

Callers must never pass secrets, credentials, recovery keys, or unnecessary
personal data to the logger. Broader structured redaction remains an
architecture decision rather than an implicit promise of the current module.
