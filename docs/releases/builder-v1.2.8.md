# EVAC Builder 1.2.8

Fixes the **USB list unavailable: Argument types do not match** error in
Windows PowerShell 5.1. Refresh lists the connected USB volumes without
selecting a target automatically. The existing FAT32 and confirmation checks
still apply; Builder does not format or partition the drive.

This release includes the Scout 1.3.0 baseline, with verified Explorer++ fetched
from upstream by confirmed builds. See the [Builder build-time bundling
details](builder-v1.2.7.md) and [Scout release guide](scout-v1.3.0.md).
