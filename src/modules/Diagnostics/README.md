# Diagnostics

The initial implementation is
`modules/Diagnostics/Recovery.Diagnostics.psm1`. It provides read-only computer
system, processor, memory, and firmware evidence through CIM with a Windows
PowerShell WMI fallback. It omits serial numbers and other unnecessary asset or
personal identifiers.
