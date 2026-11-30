# VHDX source-protection diagnostic kit

Run this portable kit from the attached tools drive while booted into EVAC on
the laptop. It works with Windows PowerShell 5.1 and the existing Scout media;
no ISO rebuild or installation is required.

1. Open Command Prompt and run `Start-Diagnostics.cmd` from this folder on the
   tools drive. Drive letters can differ between WinPE and ordinary Windows.
2. Select the laptop source disk from the numbered inventory. No disk is
   selected automatically, even when only one is listed.
3. Select a separate drive for the report, normally the tools USB partition.
   The baseline is saved before any optional test.
4. Choose **4. Both checks** to investigate the refusal, or select discovery
   only or one individual test.
   Temporary state tests display the selected source and planned changes and
   require one Y confirmation. Both checks run under that one review; the
   second is skipped if cleanup or source identity is uncertain. Windows must
   have been shut down cleanly.
5. Return the drive for inspection, or attach the JSON files saved under
   `EvacEvidence\EvacVhdxDiagnostics` on the selected report drive.

The disk-flag test attempts read-only and offline separately, restoring each
before the next test. This establishes whether only one flag or both are
refused. The report retains the exact error chain and the actual before/after
flags, including partial changes and restoration failures. If restoration
fails, further flag tests stop. Source identity is checked before every change;
missing, changed or ambiguous identities stop changes.

The volume-lock test holds every discovered source volume lock together before
releasing them in reverse order. A failed acquisition releases all previously
acquired locks. It does not force-dismount volumes. A lock flushes cached writes
and briefly blocks volume access; successful locking is a candidate mechanism
for further investigation, not qualification of a capture or disk-wide write
exclusion. See Microsoft's [FSCTL_LOCK_VOLUME contract](https://learn.microsoft.com/en-us/windows/win32/api/winioctl/ni-winioctl-fsctl_lock_volume).

Protection tests require WinPE and refuse disks reported boot/system or with
unknown state flags. If that refusal occurs, retain the baseline: these flags
are themselves diagnostic evidence. Discovery also works on ordinary Windows;
`Start-Diagnostics.ps1 -ListOnly` lists disks without prompting or saving files.

Reports include disk/partition/volume identities and geometry, mount paths,
page-file information, protection-test results and the plan/failure JSON records
from up to ten partial captures per report-eligible drive. Record discovery is
limited to the standard `EvacVhdxCaptures` folder, with no recursive search or
VHDX content reads. The kit does not capture disks, repair filesystems, change
boot settings, publish partial images or relax verification. Report files are
written only to the explicitly selected separate destination.

Keep the kit's four executable/source files together. It uses inbox Windows
Storage cmdlets and compiles the included lock helper locally; no downloaded
dependency is required. Project source is GPL-3.0-or-later; retain the repository
LICENSE file with a copied kit.
