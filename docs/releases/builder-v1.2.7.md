# EVAC Builder 1.2.7

Use the setup EXE for normal Windows installation or upgrade; the MSI installs
Builder alone. Both packages include the Scout 1.3.0 baseline and the prepared
Chromium bundle, but no Windows ADK, WinPE or recovery image.

Confirmed Scout builds fetch the latest stable x64 Explorer++ from its official
upstream release, verify its SHA-256 digest, and record the exact package in
the built image. Planning does not download Explorer++, and Builder does not
rehost or ship the executable in its installer. An unavailable or unverifiable
download stops the confirmed build.

See the [Scout 1.3.0 release guide](scout-v1.3.0.md).
