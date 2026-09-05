# Physical discovery qualification: second pass

The disposable laptop booted artifact SHA-256
`0e342f4969aa398e8d11655a6909c2b822b4fb102039526c9fda702e0e3b9fd0`
from commit `7fa232745c81bda442336c185d7e7baffd65648f`. Boot, platform
initialization, console maximization, TUI input, retained fallback context,
runtime qualification, preflight, and offline Windows discovery passed.

The operator-retained evidence is `RecoveryDiscovery-20260906-043417Z.json`,
SHA-256 `ea7045464cae7876ca40820c9b6fe21767136263eec8c9861a6997d784afa4ea`.
It identifies the internal Samsung NVMe disk and Windows partition, but the
repository inventory omitted a second online SanDisk USB disk that the same
evidence's later raw Storage snapshot contained.

Root cause was snapshot lifetime, not friendly-name deduplication.
`storage.inventory` returned the state retained at platform bootstrap; the
second device appeared or became ready afterward. The Storage module did not
group by friendly name. The command now takes a fresh read-only inventory on
every invocation. Bootstrap storage remains startup evidence, and execution
services retain separate immediate pre-mutation revalidation.

The second USB volume reported `Warning` and `Full Repair Needed`. Revised
inventory records disk and volume health separately. Missing or ambiguous
identities, zero-byte/no-media devices, offline/read-only state, and unhealthy
volume state produce explicit safety flags. Capture storage binding rejects a
physical destination that is not `Healthy/OK`; no repair is attempted.

Discovery evidence schema 2.0 intentionally flattens runtime/build identity,
disk, partition, volume-health, and Windows-installation data. It does not
serialize CIM graphs. Windows installations are deduplicated by stable
partition identity. BitLocker status is explicitly `NotAssessed` until a
bounded read-only detector is implemented.

The TUI storage view now shows useful disk and partition rows instead of array
counts. Command `platform.diagnostic-shell` opens a separate plain PowerShell
console; optional read-only rehydration remains explicit. Collector, DISM
provider, and WIM build operations emit start/step/completion timing without
inventing percentages.

This record does not qualify capture. A fresh WIM and another physical
discovery-only pass are required before capture planning is authorized.
