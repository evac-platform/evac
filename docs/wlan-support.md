# Experimental Wi-Fi support

Status (operator report, 2026-11-29): **Wi-Fi still does not work.**
Hardware association remains unqualified; no adapter, exact build or error detail
was supplied with this report. See the
[operator update](qualification/2026-11-29-operator-status.md).
The implementation remains a prototype; do not infer a successful service or
adapter test from source coverage. Stock WinPE has no WLAN service,
and the ADK ships no `WinPE-WiFi-Package` for this profile. This optional
package adds the missing pieces from a Windows install you are licensed to use.

## Boundaries and licensing

- The package contains Microsoft binaries. It is written only under the ignored
  `work/` tree, is never committed, and must not be redistributed. Images built
  with it carry those binaries and are for your own use.
- Default builds are unchanged. Nothing is included unless `-WlanRoot` is given.
- Nothing is written to a disk volume. At runtime files go to the WinPE RAM disk.

## Preparing the package

From Windows PowerShell 5.1 on the Windows install to copy from:

```powershell
./tools/Prepare-ScoutWlan.ps1
# optional: -WindowsRoot D:\Windows  -Destination work\wlan-package\bundle
```

It copies 20 files (WLAN service, API, media-specific module, netsh helper, 802.1X
and EAP libraries, `nwifi.sys`, the WifiCx stack `WifiCx.sys`, `WdiWiFi.sys` and
`NetAdapterCx.sys`, and English MUI files), exports the `WlanSvc`, `NativeWifiP`,
`EapHost`, `NetAdapterCx`, `WifiCx` and `WdiWiFi` registrations as data, and writes `wlan-package.json`
with SHA-256 hashes. Host-only registry State and SharedState subkeys are not exported. Preparation
stages a full bundle before publishing it, preserves an incomplete destination as
a backup, and leaves any existing manifest in place. Builder reports the prep
error if it cannot complete the bundle. The default installed Builder requests
administrator approval for the local prep helper only. Builder stays unelevated.
Source checkouts do not auto-elevate.

The source build is recorded; WinPE is 10.0.26100.1, so a
newer host build is a version-skew risk to confirm on hardware.

## Building

```powershell
./build/Invoke-ScoutBuild.ps1 ... -WlanRoot work\wlan-package\bundle
```

Planning verifies the package and hashes every file into the payload under
`tools/wlan`. The build copies and re-verifies it in the mounted image. The
elevation broker is unchanged: no System32 or registry edits happen at build time.

## Runtime behavior

`Install-PrimeWlanStack` (module `Prime.Wlan`) runs only when a technician
starts `network.wifi.discover` or `network.recover` with a Wi-Fi SSID. It
re-verifies the package, copies files into `%SystemRoot%` without replacing any
existing file, registers allowlisted services (never replacing an existing one,
and dropping `DependOnService` entries that do not exist), adds the svchost group
entries and the `netsh wlan` helper, then starts `NativeWifiP`, `EapHost` and
`WlanSvc`. It is idempotent and reports `NotIncluded`, `AlreadyInstalled`,
`Installed` or `InstalledNotStarted` with warnings. The result appears as
`WlanSupport` in the discovery output. Existing capability reporting
(`WlanCommandsAvailable` / `WlanCommandsUnavailable`) is unchanged.

## Still to qualify

1. Build, then boot in the VM and confirm `WlanSvc` registers and starts.
2. On hardware with a real Wi-Fi adapter: load its driver, discover SSIDs and
   associate. VM boots cannot show this.
3. WifiCx-based adapters (for example Intel AX210) failed with problem code 37
   (`0xC00000BB`) when the dependency services were missing. The stack is now
   prepared before any network driver loads and the device is restarted after a
   load; confirm on hardware that the AX210 starts.
4. Record build skew effects between WinPE 26100.1 and the host build.

## Connecting from a Scout PowerShell session

Boot the Wi-Fi-enabled ISO and load the Wi-Fi adapter driver if Scout has not
already loaded it. The launcher can list networks or request a connection
without rerunning the driver-recovery menu:

```powershell
& 'X:\EVAC\launcher\Connect-ScoutWifi.ps1' -List
& 'X:\EVAC\launcher\Connect-ScoutWifi.ps1' -Ssid 'My network'
netsh wlan show interfaces
```

The connection command prompts securely for a WPA2-Personal passphrase. Scripts
may supply a SecureString with the Passphrase parameter, or use OpenNetwork for
an explicitly open network. The command reports a submitted request; check the
interface status and IP configuration to confirm association and DHCP.
