# Experimental Wi-Fi support

Status: **prototype, unbuilt and unqualified.** Stock WinPE has no WLAN service,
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
./tools/Prepare-RecoveryWlan.ps1
# optional: -WindowsRoot D:\Windows  -Destination work\wlan-package\bundle
```

It copies 17 files (WLAN service, API, media-specific module, netsh helper, 802.1X
and EAP libraries, `nwifi.sys`, and English MUI files), exports the `WlanSvc`,
`NativeWifiP` and `EapHost` registrations as data, and writes `wlan-package.json`
with SHA-256 hashes. The source build is recorded; WinPE is 10.0.26100.1, so a
newer host build is a version-skew risk to confirm on hardware.

## Building

```powershell
./build/Invoke-RecoveryBuild.ps1 ... -WlanRoot work\wlan-package\bundle
```

Planning verifies the package and hashes every file into the payload under
`tools/wlan`. The build copies and re-verifies it in the mounted image. The
elevation broker is unchanged: no System32 or registry edits happen at build time.

## Runtime behavior

`Install-RecoveryWlanStack` (module `Recovery.Wlan`) runs only when a technician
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
3. Confirm adapter driver families: NDIS native Wi-Fi works with this stack;
   WifiCx-based drivers also need `WifiCx.sys`, which is not yet packaged.
4. Record build skew effects between WinPE 26100.1 and the host build.
