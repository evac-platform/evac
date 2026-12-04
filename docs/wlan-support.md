# Optional Scout Wi-Fi

Builder Wi-Fi defaults off, like Chromium. With it off, the existing ADK build
is unchanged: no WinRE discovery, source copy or source-helper UAC. Explorer++
uses its existing build flow. Wi-Fi uses this PC's registered local WinRE as
the base image, preserving its native WLAN rather than grafting host files.

The operator reported a successful Framework Wi-Fi join using all-user profiles;
commit `fe64274` retains that runtime behavior. That result does not qualify the
new Builder source helper, MSI, or media produced by this integration.

## Builder workflow

Select **Include Wi-Fi using this PC's registered WinRE**. Review describes the
source preparation and copied-image startup changes without requesting UAC.
Build requests the fixed WinRE copy through the enrolled Scout servicing broker. Administrator approval is required at enrollment, not per build.
It copies the currently registered recovery WIM into protected local staging.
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

## Privilege and distribution boundaries

The compiled, one-shot helper has no arguments, request/config files, plugins,
service or scheduled task. It reads registration through the protected native
`reagentc /info` and validates the protected registration XML. Only a single
local harddisk/partition WinRE location with supported path components is
accepted. It pins and validates ancestors and files, refuses reparse points,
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
