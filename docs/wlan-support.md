# Optional Scout Wi-Fi

Builder Wi-Fi defaults off, like Chromium. With it off, the existing ADK build
is unchanged: no WinRE discovery, source copy or source-helper UAC. Explorer++
uses its existing build flow. Wi-Fi uses this PC's registered local WinRE, or an
explicit administrator-provisioned WinRE, preserving its native WLAN rather
than grafting host files.

The operator reported a successful Framework Wi-Fi join using all-user profiles;
commit `fe64274` retains that runtime behavior. That result does not qualify the
new Builder source helper, MSI, or media produced by this integration.

## Builder workflow

Select **Include Wi-Fi using native WinRE**. Review describes the
source preparation and copied-image startup changes without requesting UAC.
Build requests the fixed WinRE copy through the enrolled Scout servicing broker. Administrator approval is required at enrollment, not per build.
It copies the selected recovery WIM into protected local staging.
The ordinary build worker hashes and copies that image into its disposable
workspace, validates architecture, language and build compatibility with the
selected ADK profile, then uses the existing servicing path. An unsupported
WinRE/ADK combination fails; EVAC does not repair WinRE or install packages on
the host. The installed recovery image stays untouched.

On the mounted copy, Builder checks native WLAN files and valid Microsoft
signatures. The existing fixed `Set-ScoutStartnet` servicing operation accepts
one Boolean `SuppressWinreShell` option: only after validating an active,
healthy read/write mount, it removes the copy's fixed
`Windows/System32/winpeshl.ini`, then writes and verifies Scout startnet.
Builder refuses publication if the original shell remains. No general file,
registry or command execution operation was added to the servicing broker.

The CLI switch is `-IncludeWifi` on `build/Invoke-ScoutBuild.ps1`; the selected
ADK `SourceWim` argument is replaced by the protected source when enabled.
Do not combine it with legacy `-WlanRoot`. Source checkouts can use the trusted
MSI helper when installed; checkout or downloaded scripts are never elevated.
The initial implementation requires the default protected MSI location.

## Hosts whose recovery partition fails validation

Do not take ownership of, mount, alter, or weaken the installed recovery
partition just to make this feature work. Wi-Fi off remains available.
To build with Wi-Fi on such a host, an administrator can provision the
original WinRE from matching, trusted Microsoft Windows installation media.
[Microsoft's Windows RE guide](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/customize-windows-re?view=windows-11)
describes where to find `Windows\System32\Recovery\winre.wim` inside the Windows
image. The administrator should use a read-only mount of the Windows
installation image, verify the media using Microsoft's published digest when
available, and record the extracted source's SHA-256. A WIM is not authenticated
merely because some files it contains are signed: never provision a third-party
WIM or one from an unverifiable source.

Copy (don't link) the extracted image as
`%ProgramFiles%\EVAC\WinreInput\source.wim`. The dedicated directory and file
must be administrator/SYSTEM/TrustedInstaller-owned, with read access for the
needed operator and no write or replacement rights for standard users. Do
not change recovery-partition permissions or broaden permissions anywhere
else. The helper checks and pins the protected path and rejects redirected,
multiply-linked, or user-writable input. Do not create the provisioning
directory until ready to provide the image: an existing `WinreInput`
directory explicitly selects its `source.wim` and any missing or rejected
source stops the build. With no provisioning directory, the normal registered
WinRE path is used. Wi-Fi work still requires the matching Builder MSI and
enrolled broker, and the original WinRE/ADK compatibility and native WLAN
signature checks still apply.

## Privilege and distribution boundaries

The compiled, one-shot helper has no arguments, request/config files, plugins,
service or scheduled task. For the registered-source path it reads registration
through protected native `reagentc /info`, validates the protected registration
XML, and accepts only one local harddisk/partition WinRE location with supported
path components. The alternate source is limited to the single fixed
administrator-provisioned location above. It pins and validates ancestors and files, refuses reparse points,
hard links, untrusted owners and user-write ACLs, and writes only its fixed
protected local staging directory. Existing protected output is validated and
replaced with a fresh copy. The request carries no operation arguments. The broker validates the helper's protected path and exact MSI-pinned hash before launching it; the helper independently revalidates.
No trust or permission checks are disabled, and existing ACLs are never repaired.

The MSI compiles project helper code only. It contains no Windows/OEM images,
WLAN binaries, profiles, credentials or local registration values. Local WinRE
sources and resulting media are not redistributable project payloads. The old
`tools/Prepare-ScoutWlan.ps1` / `-WlanRoot` prototype remains a separate manual
legacy path; Builder no longer invokes it.

Missing/disabled WinRE, unsupported layouts or ADK skew, redirected paths,
untrusted ACLs, missing WLAN and signature failures stop the Wi-Fi build with
an error. Without administrator-approved broker enrollment, preparation cannot start. There is no fallback that silently
builds media without the requested Wi-Fi support.

## Verification still required

Safe mocked tests cover option selection, off/review/on behavior, failure and
cancellation, signature checks, path/ACL checks, startup suppression, packaging
and PowerShell parsing. They do not establish Windows build or boot success.
Still required in a separately authorized environment: MSI installation and
upgrade protection, actual enrollment and unaided fixed-action execution, registered WinRE copy on
supported Windows recovery layouts, matching ADK servicing, exact-image optical
boot with Scout startup and native WLAN services, then hardware association and
DHCP using all-user profiles. No such build, elevation or boot was run for this
implementation.

## Connecting from Scout PowerShell

Load the adapter driver if needed, then use `launcher/Connect-ScoutWifi.ps1`
with `-List` or `-Ssid`. The connection command prompts securely for credentials.
Confirm association and DHCP with `netsh wlan show interfaces` and IP inspection.
