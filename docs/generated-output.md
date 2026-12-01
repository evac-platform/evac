# Generated output convention

For source builds, `dist/` is ignored output, not tracked release content.
Installed Builder uses its data/output root or an operator-selected folder. The tracked
`.gitkeep` preserves the directory. Current default media names include the
selected Scout script version:

- `EVAC-Scout-<version>.wim`: primary recovery artifact.
- `.wim.provenance.json` and `.wim.sha256`: input/output identity and checksum.
- `EVAC-Scout-<version>.iso`: implemented, explicit opt-in bootable output.
  Its SHA-256 is returned in the build result; the image executor does not
  automatically write an ISO checksum/provenance sidecar. Record the ISO hash
  separately when qualifying or delivering media.

Builder installers use their independent Builder version:
`EVAC-Builder-<version>-x64.msi` and `EVAC-Builder-Setup-<version>-x64.exe`.
Script releases use `EVAC-Scripts-<version>.zip` with `script-set.json` inside.
The MSI packager reports its SHA-256; the setup packager writes its checksum
sidecar. Release publication verifies GitHub asset digests against local files.

Keep licensed source images, ADK content, drivers, secrets, customer data and
mount/work directories out of `dist/` and Git. The installer may contain only
reviewed redistributable bundles with their required notices.

Verify a candidate without modifying it:

```powershell
$version = (Import-PowerShellDataFile ./launcher/config.psd1).Platform.Version
./build/Test-ScoutBuildArtifact.ps1 `
    -OutputWim (Join-Path ./dist ("EVAC-Scout-$version.wim")) `
    -BuildProfilePath ./build/profiles/EVAC-Scout.amd64.psd1
```

`-SourceWim` additionally verifies the original selected source hash. Current
provenance schema 1.3 records platform/Git identity, runtime payload hashes and
resolved mandatory-package identities/hashes. `-BuildProfilePath` verifies the
profile hash, and validation checks the adjacent checksum. This is artifact
verification, separate from boot and recovery qualification.

Operators explicitly choose delivery destinations and compare copy hashes.
The owner's home-server/Ventoy moving and retention convention is a personal
test workflow, described in the [roadmap](roadmap.md#retention-and-delivery).
