# Generated output convention

`dist/` is reserved for release candidates and contains no tracked artifacts.

- `dist/WinPE-Recovery.wim` — primary planned release artifact.
- `dist/WinPE-Recovery.wim.provenance.json` — source/output hashes and declared
  build inputs for the generated WIM.
- `dist/WinPE-Recovery.wim.sha256` — checksum sidecar for independent output
  verification.
- `dist/WinPE-Recovery.iso` — optional future artifact.

Both files are build output and are ignored by Git. The tracked `.gitkeep`
preserves this convention. Do not place licensed source images, ADK content,
drivers, secrets, logs, mount directories, or customer data in `dist/`.

Verify a candidate without modifying it:

```powershell
./build/Test-RecoveryBuildArtifact.ps1 `
    -OutputWim ./dist/WinPE-Recovery.wim `
    -BuildProfilePath ./build/profiles/WinPE-Recovery.amd64.psd1
```

Supplying `-SourceWim` additionally confirms that the operator-selected source
still matches the hash recorded in provenance. Current builds use provenance
schema 1.3, which records platform/Git identity, every runtime payload hash,
and resolved mandatory-package identities and hashes. Supplying
`-BuildProfilePath` confirms that the repository
profile also matches its recorded hash. Validation also checks the adjacent
`.sha256` sidecar. A successful hash/provenance check is not a substitute for
Windows integration and boot qualification.
