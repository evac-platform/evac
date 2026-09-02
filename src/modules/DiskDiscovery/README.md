# Disk and partition discovery

The initial implementation is `modules/Storage/Recovery.Storage.psm1`. It
normalizes read-only disk and partition enumeration, preserves provider-issued
stable identities, discovers offline Windows installations, and finds native
image files beneath explicit search roots. It never selects or recommends a
target disk, including Disk 0.
