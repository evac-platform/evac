# r2 boot-source investigation -- 2026-11-25

Candidate: `WinPE-Recovery-20261125-r2`, built from clean
`f20d3bb0d48fd03bbf10c3cd8bc6bd26d9a5cedd`. It includes the grouped TUI
and cleaned-disk restore discovery fix. The image did not need modification
to resolve the reported PowerShell startup failure.

## Cause and reproduction

The earlier broker records show `Start-VM` at 11:47, 11:51 and 11:55 local
time, without `Start-VMFromDvd`. Leaving the DVD boot prompt unanswered
lets firmware boot the existing WinPE restore fixture from a virtual disk.
Attaching a different ISO therefore appeared to produce the same failure.

Reproduced with r2 still attached: plain `Start-VM` reached a bare command
prompt. Guest `bcdedit /enum {current}` reported `device partition=X:` and
`osdevice partition=X:`. `X:\canary.txt` contained
`CANARY-20261020-ORANGE-PELICAN-7731`, matching the documented October 20
restore fixture. Starting its PowerShell reproduced the side-by-side error.
These observations identify the running environment as the old fixture;
the presence of a recovery payload on its disk does not identify the ISO.

Using `Start-VMFromDvd` on the same VM and unchanged r2 ISO reached the new
seven-item main menu and Home / Platform Status Succeeded on two boots. The
Deployment submenu opened and Escape returned to the main menu. The first item,
Open Diagnostic PowerShell, is intentional in the reorganized main menu.
This is not evidence of an Enter key changing the menu structure.

In the successful ISO session, `wpeutil UpdateBootInfo` followed by querying
`HKLM\SYSTEM\CurrentControlSet\Control\PEBootType` reported
`Ramdisk:OpticalDrive`. `PEBootRamdiskSourceDrive` was absent. Plain
`bcdedit /enum` displayed the attached fixture's disk BCD and `{current}` was
invalid in that store, so BCD enumeration alone is not sufficient for ISO boot
identity. Use Microsoft's documented
[UpdateBootInfo registry values](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/wpeutil-command-line-options#updatebootinfo)
and correlate them with the broker's selected DVD path.

## Artifact checks

All 18 artifact checks passed against the local ADK source and build profile.
Build provenance records clean source and the build reports unchanged source
WIM and removal of its marked staging workspace.

| Artifact | SHA-256 |
| --- | --- |
| WIM | `ab2e7cc38ba77e17ceca8a060c05ee1639a425c7f9358c6bc15f9b2e8d518613` |
| ISO | `9a9b265f4602e4d98e1a96193bdbc6f17763bcac1ae8b2a1777bca0b1d6f7bc9` |

Ignored local evidence includes `work/recovery-validation-20261125-r2.json`,
`work/recovery-20261125-r1-sxs-start.png`,
`work/recovery-20261125-r1-fallback-bcd.png` and
`work/recovery-20261125-r1-fallback-error.png`. The older screenshot prefix is
from the reused capture helper, not the ISO selected during this investigation.
Further screenshots record the second successful menu, Deployment submenu and
optical RAM-disk identity under `r2-confirmed-menu`, `r2-deployment-menu` and
`r2-iso-source` suffixes. No guest disk mutation was performed. The VM was
stopped afterward; share and USB copies were unchanged during the investigation.

Use the explicit DVD-start operation and inspect the guest boot information when
qualifying an ISO. Do not diagnose an ISO from a fallback disk boot. The
fixture's standalone boot is not a valid real-Windows restore qualification.
