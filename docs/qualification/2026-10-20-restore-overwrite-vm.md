# Restore with wipe or partition replacement -- VM qualification, 2026-10-20

Build: WinPE-Recovery-OverwriteRestore-20261020-r3 (ISO SHA-256
31689bcfe2c0fb5f3a3ebc2828cdfbe358d7d775f3825fbbcd0a6ca2636781ca; all 18
artifact checks passed), booted in the fixed Generation 2 WinPE-Qualification VM
([ADR 0010](../decisions/0010-restore-target-preparation.md)).

Target: the VM's disposable restore-target disk (Disk 2, SCSI 0:3, a broker-owned
VHDX), confirmed by `detail disk` before each run. Image: the synthetic 1.2 GiB
volume capture from the 2026-10-20 rehearsal, with a canary file
(`CANARY-20261020-ORANGE-PELICAN-7731`). It is not a real Windows installation.

## Result

- **Option 3, wipe a whole disk.** Image verified before the erase (about 3.9 GiB
  required). Disk 0 was not offered because it holds the repository. The review
  named the disk and listed the three partitions to be destroyed and the new
  layout. After one `y`: disk erased and rebuilt as EFI 260 MiB, MSR 16 MiB and
  Windows 15.7 GiB; layout verified; drive letters assigned automatically; image
  applied; boot files written; evidence written; structural verification passed.
  The canary was present and `S:\EFI\Microsoft\Boot\BCD` existed.
- **Option 2, replace a Windows partition.** The EFI partition had its drive letter
  removed first. The partition list showed "7 item(s) will be erased" and
  explained why the repository partition and a disk with no EFI partition were not
  offered. After one `y`: the Windows partition was formatted, `S:` assigned to the
  EFI partition, the image restored and verified. EFI and MSR partition identities
  were unchanged and the canary was present.

## Defects found and fixed during qualification

1. The existing layout provider's normalize step failed on a disk with no
   partitions: `Get-Partition` throws "No MSFT_Partition objects found" and WinPE
   adds no automatic MSR. This was the first run of that executor on a real disk.
   Fixed; tests added.
2. The wipe flow used `.Count` on a one-element `if`-expression result, which
   Windows PowerShell 5.1 under strict mode rejects. The disk had already been
   erased and rebuilt when it stopped, and the message said so and how to retry.
   Fixed; the new tests reproduce it under 5.1.
3. Earlier in the same effort: restore failed after applying an image that carried
   a stale or zero-filled `restore-evidence.json` (see the rehearsal record).

## Notes

- The first wipe attempt (defect 1) erased the target disk, as approved, and left
  it empty. The failure message told the technician to inspect the disk before
  retrying and that the image was untouched.
- Nothing here boots the restored volume: the fixture is WinPE content, not a
  Windows installation. BootTested remains false. Physical hardware qualification
  of options 2 and 3 is still required.
- Image hashing runs three times per restore in options 2 and 3 (inspect, plan,
  execute). For a large image that is the dominant cost.
- Unit tests pass under both PowerShell 7 and Windows PowerShell 5.1 (707 tests).
