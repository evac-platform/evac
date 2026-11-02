# Experimental WinPE browser compatibility

The pinned Chromium Windows build directly imports DXGI while collecting GPU
information, including on its SwiftShader path. The reviewed software-mode
arguments explicitly disable GL and GPU compositing and select desktop software
output. They are selected only for the exact browser/adapter combination in
`pdh-profile.json`.

Chromium also starts a Windows CPU probe unconditionally. This independently
fails when WinPE lacks PDH. `pdh_unavailable.c` is a small, independently authored
Apache-2.0 adapter for the six PDH functions imported by this browser. It returns
`ERROR_NOT_SUPPORTED` (50), or `ERROR_INVALID_PARAMETER` (87) for required null
outputs. It clears output handles/values and never supplies successful counter
readings. Chromium then reports unavailable CPU samples. This is not an
implementation of Windows performance counters or a Microsoft DLL.

Build with the reviewed Windows AMD64 Zig 0.14.1 compiler:

```powershell
.\tools\Build-RecoveryChromiumPdhFallback.ps1 `
  -ZigPath C:\Tools\zig-x86_64-windows-0.14.1\zig.exe `
  -Destination .\work\pdh-fallback
```

The tool does not download a compiler. The profile records the official archive
URI/checksum and compiler executable checksum. Zig is MIT-licensed; its archive
retains component notices, including LLVM licenses. The compiler remains on the
build host. The adapter is freestanding, AMD64, and imports no runtime libraries.
The build rejects a different compiler, source, license or output binary.
The PowerShell controller supports 5.1; compiling this C component requires the
specified Windows native toolchain. No native build is added to Linux checks.

Pass the resulting directory as `-PdhFallbackRoot` to
`tools/Prepare-RecoveryChromium.ps1`. That opt-in copies only the reviewed
adapter, source and Apache license, and records compatibility metadata. Runtime
validation pins the Chromium DLL and adapter hashes, checks all package files,
and rejects unreviewed PDH or Windows graphics DLLs. Never install the adapter
in System32 or use this browser bundle as a full-Windows browser installation.

Renderer/GPU sandbox flags and TLS validation are preserved. This does not
enable missing Windows services, hardware acceleration, multimedia or every
sandbox feature. See the [qualification record](../../../docs/qualification/2026-11-02-chromium-software-compatibility.md).
