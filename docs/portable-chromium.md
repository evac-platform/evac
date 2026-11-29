# Portable Chromium

**Status: the software-mode/PDH-adapter bundle passed VM browser checks on
November 2; the operator reported successful physical testing November 25.**
Downloads, saved-profile persistence and DPAPI behavior still need specific
results. Earlier startup failures below describe the unmodified package.

The console menu's **Open Web Browser (Chromium)** action opens an optional
portable browser and returns when its window closes. It starts at `about:blank`
and first asks for a session type:

1. **Temporary session:** an isolated profile under the active WinPE runtime's
   temporary directory, removed on exit when possible; cleanup failure is
   reported. The disk cache is capped at 8 MB because that directory lives in
   the small WinPE scratch space.
2. **Saved profile:** an explicitly selected `EvacBrowser` folder on a
   connected drive. Discovery checks only `<drive>:\EvacBrowser\profile.json`
   and never crawls a volume or selects a profile on its own. A new profile can
   be created on an explicitly selected eligible drive (not the runtime drive,
   read-only, system or boot partitions) after a name and Y/N confirmation.
   Browser data lives in `EvacBrowser\UserData`, the disk cache is capped at
   256 MB, and the folder is never deleted automatically.

Neither mode uses `--incognito` any more. Saved profiles keep bookmarks,
history and settings across boots. Cookies, sign-ins and saved passwords are
encrypted by Chromium with a Windows DPAPI-protected key; WinPE's DPAPI state is
expected to reset each boot, so those are expected to be lost on reboot (not
yet observed). Saved-profile data is readable by anyone with the drive. Close
the browser before shutting down so the profile is written cleanly.

The package is fully hash-verified on the first launch of a session. Later
launches in the same session re-check the manifest hash, file sizes and the
unlisted-file rule, and fall back to full verification on any difference.
Build planning and mounted-payload validation always verify fully.

No installed Windows browser or user profile is discovered or reused.
Browser navigation and downloads are user actions; downloads can write to storage.

## Package and license review -- 2026-10-30

The pinned package is ungoogled-chromium Windows x64 portable ZIP
`156.0.8078.47-1.1`, Chromium version `156.0.8078.47`. Its upstream release asset
SHA-256 is `e8ed1486a88146bf72bfe3d22e198808560e16803a9a1ef62e6e3fc17c979800`.
The acquisition profile is [Chromium.amd64.json](../build/profiles/Chromium.amd64.json).
The upstream Windows packaging source revision is
`258d663c6ee6dd3d4cfe2e05eb8e863627e3a5af`.

Chromium and the Windows packaging use BSD-style licenses permitting binary
redistribution with copyright, conditions and disclaimers retained. Chromium's
other components retain their own licenses. Preparation includes the exact
Chromium and packaging license texts and complete generated `chrome://credits`
HTML. Integration code is GPL-3.0-or-later; this does not relicense browser components.
The package importer extracts a fixed runtime allowlist, excluding installers,
Microsoft Direct3D/system DLLs and proprietary extensions. Browser binaries,
archives, profiles and generated notices stay outside Git under ignored paths.

- [Pinned portable release](https://github.com/ungoogled-software/ungoogled-chromium-windows/releases/tag/156.0.8078.47-1.1)
- [Packaging license](https://raw.githubusercontent.com/ungoogled-software/ungoogled-chromium-windows/156.0.8078.47-1.1/LICENSE)
- [Chromium license](https://raw.githubusercontent.com/chromium/chromium/156.0.8078.47/LICENSE)
- [Chromium license tooling](https://chromium.googlesource.com/chromium/src/+/main/tools/licenses/)
- [User data directories](https://chromium.googlesource.com/chromium/src/+/main/docs/user_data_dir.md)
- [WinPE application customization](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/winpe-mount-and-customize)

The official Chromium snapshot 1731424 was rejected: its generated credits were
a sample placeholder and its archive included `D3DCompiler_47.dll`. No Windows
DLLs may be borrowed or bundled to bypass missing WinPE dependencies. The
integration preserves sandbox and TLS validation; it has no insecure fallback.
The portable browser has no automatic updater. Updating the pinned version
requires a fresh checksum, license review, bundle preparation and qualification.

## Prepare and include

Acquire the pinned upstream ZIP and exact license texts into ignored `work/`.
Export the exact binary's complete `chrome://credits` HTML on an ordinary Windows
host; reject placeholder pages. Preparation never downloads or executes a browser:

```powershell
.\tools\Prepare-ScoutChromium.ps1 `
  -ArchivePath .\work\browser.zip `
  -ChromiumLicensePath .\work\LICENSE.chromium `
  -PackagingLicensePath .\work\LICENSE.packaging `
  -ThirdPartyNoticesPath .\work\THIRD_PARTY_NOTICES.html `
  -Destination .\work\portable-chromium\bundle
```

The destination must be new. Preparation verifies the pinned ZIP hash, checks
notices, extracts permitted files and writes `chromium-package.json` containing
source identity and per-file hashes. Failed staging is preserved for inspection.
Build planning, mounted-payload validation and launch each verify that manifest;
unlisted files and reparse points are rejected.

Pass `-ChromiumRoot .\work\portable-chromium\bundle` to
`build/New-ScoutBuildPlan.ps1` or `build/Invoke-ScoutBuild.ps1` along with
the usual source WIM, index and output arguments. The explicit review includes
copying the package to `tools/chromium` inside the platform payload. Its bytes
and hashes participate in normal payload capacity/provenance checks. Omit the
argument for the ordinary browser-free image. ISO remains opt-in.

For the experimental WinPE software-output mode, first build the independent
PDH unavailable-counter adapter using an explicitly supplied, reviewed compiler:

```powershell
.\tools\Build-ScoutChromiumPdhFallback.ps1 `
  -ZigPath C:\Tools\zig-x86_64-windows-0.14.1\zig.exe `
  -Destination .\work\pdh-fallback
```

Then add `-PdhFallbackRoot .\work\pdh-fallback` to the preparation command above,
using a new destination. The [adapter instructions](../src/Browser/Compatibility/README.md)
record compiler provenance, licensing and scope. The adapter is GPL-3.0-or-later
project code, not a Windows DLL; its source and full license ship with the
package. It supplies no counter readings. Exact source/binary/browser hashes
gate the software-mode arguments. Do not install it in System32 or use this
WinPE-only bundle as an ordinary Windows browser installation.

## Qualification

**November 2 follow-up:** the software-mode/PDH-adapter combination displayed
an interactive window in the WinPE VM. Local rendering, JavaScript interaction,
ordinary relaunch, HTTPS navigation and rejection of an invalid certificate
were observed. Renderer/GPU sandboxing remained active; the network service was
unsandboxed under this package's defaults. See the
[software compatibility record](qualification/2026-11-02-chromium-software-compatibility.md).
The integrated November 2 image passed all 18 artifact checks, booted, launched
from option 17, rendered HTTPS and returned with successful profile cleanup.
The operator reported successful physical browser testing November 25; sites,
downloads and exact build identity were not supplied. Downloads, saved-profile
persistence and DPAPI behavior across boots remain unqualified. The observations
below describe the earlier unmodified package and are superseded for the
qualified software-mode/PDH-adapter bundle.

**WinPE startup failed on 2026-10-30.** The assembled candidate passed all 18
artifact checks and booted, but Chromium exited 255 before displaying a window.
Graphics-disabled and SwiftShader probes also failed. The November 2
[first-chance trace](qualification/2026-11-02-chromium-first-chance-trace.md)
identified fatal delayed loads of missing `dxgi.dll` in GPU children and
`pdh.dll` in the browser parent, both with error 126. This failure was later resolved for the software-mode/PDH-adapter bundle
recorded above; the unmodified package was not qualified. See the [initial qualification record](qualification/2026-10-30-portable-chromium.md).

The candidate is archived under ignored `work/` and was not promoted to Desktop
or USB. Existing qualified builds remain retained. The TUI now displays the
specific browser failure reason; analytics rejects this interactive command.

Follow-up [graphics investigation](qualification/2026-10-30-chromium-graphics-investigation.md)
proved headless HTML output and a correctly coloured 64 x 64 PNG with the sandbox
enabled. Native loading confirmed absent D3D11/DXGI/WARP/DirectComposition and
OpenGL support. Desktop output was unqualified at that checkpoint; disabling sandboxing did
not fix it. The later first-chance trace confirms the failed DLL loads; exact
importing callers and a sufficient dependency set were still unresolved at that
checkpoint, before the qualified software-mode/PDH-adapter follow-up.


Package preparation and host execution do not establish WinPE compatibility.
The exact WIM must be assembled, verified and booted, then the browser must render
with its sandbox intact. Networking, TLS navigation, downloads and physical
hardware require their own observed checks. Until recorded, these remain
unqualified. An absent bundle produces a clear menu error and leaves the console
available.
