# Chromium graphics investigation -- 2026-10-30

## Finding

Chromium 156 can parse HTML and paint an off-screen image inside this WinPE
candidate with its sandbox enabled. The interactive browser still exits before
showing a window. The image lacks the normal Direct3D/DXGI/WARP/DirectComposition
runtime, and the tested switches did not yield a working desktop software-output
path. This is more specific than saying that Chromium cannot render in WinPE.

At the end of this October 30 investigation, the first crashing instruction had
not been captured. The [November 2 first-chance trace](2026-11-02-chromium-first-chance-trace.md)
has since identified fatal delayed loads of `dxgi.dll` in GPU children and
`pdh.dll` in the browser parent, both with error 126. A complete sufficient
replacement dependency set remains unverified. Do not treat the inventory below
as a tested recipe for copying Windows DLLs.

## Scope and method

Used the same archived `WinPE-Recovery-Chromium-20261030-r1` ISO from clean
`8c676b1`; hashes and assembly evidence are in the
[initial qualification record](2026-10-30-portable-chromium.md). All experiments
ran in the fixed disposable Generation 2 qualification VM. No physical storage,
host graphics configuration or production browser settings were changed.

A temporary PowerShell/C# probe called `LoadLibrary` on explicit System32 paths,
recording both file presence and actual load success. Missing entries returned
Win32 error 126. The probe suppressed loader error dialogs in its own process.
Existing Windows files were inspected; no Windows DLLs or drivers were fetched
or added. Probe source and screenshots remain under ignored `work/`.

## Native library results

| Area | Libraries | Actual load result |
| --- | --- | --- |
| Text and basic desktop helpers | `dwrite.dll`, `winmm.dll`, `dwmapi.dll`, `oleacc.dll` | Loaded |
| Common controls | `comctl32.dll` | Loaded through loader redirection despite no ordinary System32 file |
| Direct3D 11 and adapter infrastructure | `d3d11.dll`, `dxgi.dll` | Missing; error 126 |
| Windows software Direct3D renderer | `d3d10warp.dll` | Missing; error 126 |
| DirectComposition | `dcomp.dll` | Missing; error 126 |
| Direct3D 12 | `d3d12.dll` | Missing; error 126; only relevant to backends using it |
| Native OpenGL | `opengl32.dll` | Missing; error 126 |
| Media/audio | `mf.dll`, `mfplat.dll`, `mmdevapi.dll`, `avrt.dll` | Missing; error 126 |
| Performance counters | `pdh.dll` | Missing; error 126 |

Media Foundation and audio failures are additional capability gaps, not proof
that those components are necessary for a plain HTML page. Their logged errors
must not be mistaken for a complete explanation of the graphics crash.

## Positive off-screen rendering evidence

With `--headless --disable-gpu --disable-skia-graphite
--disable-direct-composition`, a local data URL produced the expected
`<h1>WinPEProbe</h1>` DOM. A separate local page with background `#123456` produced
a 169-byte, 64 x 64 PNG. `System.Drawing.Bitmap` opened that PNG inside WinPE and
reported pixel (0,0) as `A=255, R=18, G=52, B=86`, exactly the requested colour.
The sandbox remained enabled for both tests. No external website was opened.

GPU crashes and context-creation errors still appeared during these short runs.
Successful one-shot output does not establish a stable long-running headless
browser, working desktop output, or general website compatibility.

Screenshots: `work/browser-investigation-headless-state.png`,
`work/browser-investigation-headless-pixels-state.png` and
`work/browser-investigation-pixel-verify-result.png`. The PNG itself was created
on the disposable WinPE RAM drive; it is not a delivered build artifact.

## Additional isolation tests

None produced an interactive window:

- GPU sandbox disabled while hardware/software GPU rasterization was disabled.
- Chromium sandbox fully disabled, on a local blank page with background
  networking, sync and extensions disabled.
- Browser-package read/execute grants for application-container SIDs
  `S-1-15-2-1` and `S-1-15-2-2`, on the VM RAM drive only.
- Graphite and DirectComposition disabled alongside CPU rendering switches.
- SwiftShader/ANGLE with Graphite and DirectComposition disabled.
- In-process GPU with hardware rendering disabled.
- Explicit `RemoveRedirectionBitmap`, `SkiaGraphite` and `Vulkan` feature
  overrides, plus CPU compositing and disabled accelerated canvas/WebGL.

Security-reducing switches were diagnostic comparisons only, never project
defaults. They did not demonstrate a fix. Normal module arguments retain the
sandbox and TLS validation. Temporary permissions, profiles and processes were
discarded when this VM session was powered off.

## Why disabling the GPU is not enough

The reviewed source matches Chromium `156.0.8078.47`:

- [GPU channel creation](https://raw.githubusercontent.com/chromium/chromium/156.0.8078.47/gpu/ipc/service/gpu_channel_manager.cc)
  reports the observed shared-context failure when GL context creation fails.
- [Output-surface selection](https://raw.githubusercontent.com/chromium/chromium/156.0.8078.47/components/viz/service/display_embedder/output_surface_provider_impl.cc)
  gives headless output a generic software device, while desktop output goes
  through the Windows-specific device factory.
- [Windows software-output selection](https://raw.githubusercontent.com/chromium/chromium/156.0.8078.47/components/viz/service/display_embedder/software_output_device_win.cc)
  includes both GDI/layered-window paths and a DirectX swap-chain path. Therefore
  software rasterization alone does not guarantee a DirectX-free window.
- [Swap-chain backing](https://raw.githubusercontent.com/chromium/chromium/156.0.8078.47/components/viz/service/display_embedder/output_device_backing.cc)
  explicitly calls `CreateDXGIFactory1`, `D3D11CreateDevice` with WARP, and
  `DCompositionCreateDevice`.
- [Feature selection](https://raw.githubusercontent.com/chromium/chromium/156.0.8078.47/components/viz/common/features.cc)
  controls redirection-bitmap behaviour. The tested feature override did not
  establish a working legacy path in this binary.

This source explains a real dependency gap and the headless/desktop distinction.
It does not prove which instruction caused the first GPU-child breakpoint.

## What is needed next

Two technical routes remain:

1. A working, version-matched Windows graphics runtime for the selected backend.
   The Direct3D/WARP route needs more than a GPU driver or the shader-compiler
   DLL excluded from the portable ZIP. Its transitive dependencies and servicing
   requirements need verification, plus explicit licensing/redistribution review
   under [AGENTS.md](../../AGENTS.md) before any packaging change.
2. A verified WinPE-compatible software desktop-output path. Existing Chromium
   source has GDI paths, but no tested command line selected a working browser.
   The next bounded diagnostic is a first-chance GPU-child crash trace or a
   symbolized diagnostic build to identify the failed initialization and assess
   a targeted compatibility patch. Do that before proposing a full browser fork.

Microsoft's [WinPE optional-component list](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/winpe-add-packages--optional-components-reference)
does not list a general DirectX graphics-runtime package. Its
[WARP documentation](https://learn.microsoft.com/en-us/windows/win32/direct3darticles/directx-warp)
describes WARP as part of the DirectX platform. The
[legacy DirectX End-User Runtime](https://www.microsoft.com/en-us/download/details.aspx?id=35)
adds legacy SDK side-by-side libraries; it does not install the operating
system's core Direct3D runtime. It is not a demonstrated fix for this image.

No new recovery image was built or promoted during this investigation. The VM
was powered off and its DVD selection restored to the previous qualified ISO.
Existing retained builds and Desktop/USB delivery were unchanged. Interactive
rendering, networking/TLS browsing, downloads and physical qualification remain
outstanding.
