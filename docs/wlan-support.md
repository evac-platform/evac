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
- Build-time changes apply only to the staged boot image. The running host and target disks are untouched.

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

Run the trusted local build from an elevated Windows PowerShell session when
including Wi-Fi. The DISM broker cannot load offline registry hives on behalf
of the build process. Non-Wi-Fi builds do not need this extra elevation.

```powershell
./build/Invoke-ScoutBuild.ps1 ... -WlanRoot work\wlan-package\bundle
```

Planning verifies the package and includes it under tools/wlan. With Wi-Fi selected,
the elevated build stages the files, allowlisted services, svchost groups and netsh
helper into the DISM-mounted image, without replacing existing files or services.
Both offline hives are unloaded before the WIM is committed. Only dependencies
present in the image or provided by the bundle are retained.

## Runtime behavior

WinPE reads the service registrations at boot. When Wi-Fi is requested, Prime
checks the Service Control Manager and starts the staged services on demand.
If the bundle exists but WlanSvc is missing, Prime reports NotRegistered and
asks the operator to rebuild. If the service exists but fails to start, Prime
reports InstalledNotStarted with the startup errors. Discovery includes this
information as WlanSupport. Registration is not a guarantee that the adapter
driver loads or that it can connect.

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
