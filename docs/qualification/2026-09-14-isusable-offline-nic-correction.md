# IsUsable and offline NIC recovery correction — 2026-09-14

## Physical evidence and root cause

The physical run of `WinPE-Recovery-NicRecovery-8452554.wim` loaded
`netwtw6e.inf` for `PCI\VEN_8086&DEV_2725`, then the TUI failed with:

`The input name "IsUsable" cannot be resolved to a property.`

The failing expression was in `src/Tui/Host.ps1` after `network.recover`:
it piped `AfterInventory.Adapters` through `Where-Object IsUsable`. The
networking contract places `IsUsable` on the `AfterInventory` envelope; its
normalized adapter records do not contain that property. Windows PowerShell
5.1 therefore rejected the property-name filter. The earlier mock incorrectly
put `IsUsable` on each adapter and concealed the production-shape defect.

The renderer now reads the inventory-level flag and counts its adapter array
without resolving an adapter `IsUsable` property. The regression fixture uses
the physical object shape and runs under both PowerShell 7 and Windows
PowerShell 5.1.

## Offline Driver Store workflow

The Drivers action now discovers accessible offline Windows installations and
searches `Windows\System32\DriverStore\FileRepository` read-only. Only valid
`Class=Net` INFs with a compatible missing-NIC identifier are returned. Exact
hardware-ID matches rank above exact compatible IDs and compatible prefixes;
ties are deterministic and all matches remain visible for technician choice.

The chosen single INF is passed unchanged to the existing simulation,
SHA-256 snapshot, confirmation challenge, pre-execution re-hash, and `drvload`
execution path. No Driver Store directory is ever submitted wholesale. Missing,
locked, inaccessible, or malformed stores/INFs produce bounded warnings and
lead to the existing external INF/folder fallback.

After loading, recovery performs PnP rediscovery and WinPE network
initialization. If the recovery environment exposes working WLAN commands,
visible wireless networks can be selected before DHCP. The credential is
accepted as a secure string, exists in plaintext only while a temporary WLAN
profile is created, is never returned in results, and the temporary file is
removed in a `finally` block. Wired recovery skips association.

The ADK WinPE base used for this project contains `netsh.exe` and
`wlanutil.dll`, but not `wlanapi.dll` or `wlansvc.dll`; the installed ADK has no
general WinPE WLAN optional component. Microsoft documents general wireless
networking as unsupported in WinPE and limits `WinPE-WiFi-Package` to built-in
Windows RE functions. This candidate must therefore report
`WlanCommandsUnavailable` and require Ethernet on the supported platform. It
must not prompt for a Wi-Fi credential when the WLAN stack is unavailable.

## Qualification status

Source tests and offline WIM inspection can qualify a new candidate for a
physical run. They cannot close physical qualification. The new WIM must be
booted on the same laptop and its dumped evidence reviewed before field success
is recorded.
