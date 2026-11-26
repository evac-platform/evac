# Wipe Disk (quick partition clear)

Open **Maintenance & Tools > Wipe Disk (clear partitions)** in WinPE.
Choose a disk from the numbered list, review its model, capacity, bus, serial,
identity and every existing partition, then answer `Y` once. Blank selection
or any other confirmation answer cancels. No disk is selected automatically.

This is the quick partition-clear operation used to prepare a blank-disk
restore test, equivalent in purpose to DiskPart `clean`. It removes partition
information, including EFI and OEM partitions, and leaves the disk RAW with no
partitions. Existing volumes become inaccessible. It does **not** zero every
sector (`clean all`), securely erase an SSD, initialize a new layout or restore
an image. Afterward, use a whole-disk restore workflow under Deployment.

USB/removable media, Ventoy, the running recovery environment, boot/system
disks, technician-protected disks or partitions, and disks with missing or
unsafe identity/state/health information are refused. This initial tool offers
supported internal ATA/SATA/NVMe/SCSI/SAS/RAID disks only. Keep backup images
on a separate disk; review all partitions before clearing the selected disk.

Discovery and planning are read-only. The shared confirmation service binds
approval to the complete reviewed plan. Execution requires WinPE, takes fresh
inventory and rejects changes to hardware, disk numbering, partition geometry
or the clear contract. The native boundary checks WinPE and hardware/state
again and passes the newly queried native disk object to `Clear-Disk` with
`RemoveData` and `RemoveOEM`. It does not run DiskPart or change DISM behavior.

An already RAW, empty disk is verified without calling `Clear-Disk` again.
After clearing, a rescan must identify the same hardware as RAW with no
partitions before success is reported. Mutation/rescan failures preserve an
operation journal and flag possible changes; reinspect before another attempt.
Full errors are available through the normal details view and analytics.

Commands: `storage.wipe.targets`, `storage.wipe.plan` (explicit
`TargetDiskStableId`) and `storage.wipe.execute` (plan, challenge, plan ID and
confirmation). This service is independent of both DISM and MRIMG engines.
