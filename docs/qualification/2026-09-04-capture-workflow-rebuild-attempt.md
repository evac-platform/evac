# Capture-workflow WIM rebuild attempt — 2026-09-04

## Outcome

No new WIM was published. The existing physically boot-tested candidate was
left unchanged.

The rebuild used the immutable ADK source at
`C:\Program Files (x86)\Windows Kits\10\Assessment and Deployment Kit\Windows Preinstallation Environment\amd64\en-us\winpe.wim`
with SHA-256
`fbcbdb1c6651ab3a69384e9d4f95f2c02321318603849453b252e21e827c8197`.
The source hash was unchanged after every attempt.

## Evidence

- Host OS build: `10.0.26200`.
- Installed ADK and WinPE add-on: `10.1.26100.2454`.
- The first run at commit `bfbc3338175f1f6e3d121c555646123f2db02659`
  exposed a package-metadata inspection incompatibility. The code now inspects
  staged CAB identity independently from the mounted image, with a regression
  test.
- The retry at commit `c357c22eb56f9f7c3427ec24495ba47a524a9cc2`
  mounted the staged WIM but failed before the first optional component was
  installed. Both the system DISM provider and the matching ADK DISM executable
  reported that the WinPE provider could not attach to the offline image and
  could not determine its OS version (`0x80070057`, error 87).
- A bounded diagnostic confirmed that both the untouched ADK source and the
  prior boot-tested candidate still mount read-only. Temporary mounts and work
  directories were discarded.
- `C:\WinPE-Recovery-Integration\dist\WinPE-Recovery.wim` remains at SHA-256
  `b71ea11b25752039c8871efc79c198e7362de68057722ff52a79170af7643278`.

Machine-local structured results and logs are retained beneath
`C:\WinPE-Recovery-Integration`. They are generated evidence and are not part
of the repository.

## Qualification boundary

This attempt does not qualify a new artifact and does not extend the prior boot
claim. The recorded physical Ventoy boot and 20-check runtime qualification
continue to apply only to the unchanged candidate hash above.

Before another full rebuild, service the installed ADK with Microsoft's current
applicable patch or run the marked harness on a supported Windows servicing
host. Windows/ADK installers and patches must be obtained and installed outside
this repository under the project's licensing policy.
