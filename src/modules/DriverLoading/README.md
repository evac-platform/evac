# Driver loading

The initial implementation is
`modules/DriverLoading/Recovery.DriverLoading.psm1`. It inventories installed
signed drivers through CIM with a Windows PowerShell WMI fallback. It does not
stage, install, remove, or load drivers. Future loading must be explicitly
authorized, and bundled drivers require documented provenance and
redistribution rights.
