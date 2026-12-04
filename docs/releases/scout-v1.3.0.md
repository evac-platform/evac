# EVAC Scout scripts 1.3.0

Requires **EVAC Builder 1.2.7 or newer**. Older installed Builders retain their
compatible script set. The source ZIP contains a minimum Builder version,
source commit, and per-file SHA-256 digests. Users build their own WIM or ISO
from local licensed Windows ADK and WinPE inputs.

- Prime starts via the original WinPE startup script, then the taskbar fits
  the console without taking its keyboard focus. Menu shortcuts use the last
  visible row.
- Browse Files opens Explorer++ from the taskbar or Maintenance & Tools.
  Explorer++ is fetched and verified at build time, not repackaged in the ZIP.
- Disk discovery runs in the background. A single eligible disk goes straight
  to review, never straight to a write; multiple eligible disks still prompt.
- VHDX restore uses bounded, overlapped I/O with 4 MiB defaults for writes and
  verification reads. Full read-back verification remains mandatory. Actual
  throughput depends on the device and workload.

Install [EVAC Builder 1.2.8](builder-v1.2.8.md) before applying the script update.
