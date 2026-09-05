# Disposable VHD capture qualification — 2026-09-04

## Outcome

The complete guarded `WindowsVolumeCapture` workflow passed on a synthetic
offline source hosted by a marked disposable VHDX. Capture, read-only
verification, verification-evidence persistence, atomic publication, and
post-publication catalog discovery all succeeded under Windows PowerShell 5.1.

The successful capture used runtime source commit
`09631c9c5226605cb166846469ed5726447e4df1`. Evidence and publication were run
with the separately committed integration extension at `9807f6b`.

## Exact fixture and operations

- VHDX:
  `C:\WinPE-Recovery-Integration\capture-disposable-2\capture-source.vhdx`
- VHD stable identity: `6002248057AA36FA6383AF6707E1C895`
- source partition stable identity:
  `{30e958bf-0369-48b3-8eed-105e219f6255}`
- source partition size: `1056899072` bytes
- repository identity: `52547b00-847b-4d4b-b0d0-374ca35b6a58`
- capture operation: `d0367b8b-5778-40b6-9a84-cfadc98086b5`
- capture plan fingerprint:
  `5de55c25dda70c9a456f9c8d1cbdb8f5d32b87477dd6972c95dfd92c4e180601`
- capture journal: `53877e65-473b-4d27-a0f5-3cdd7c4d7b4b`
- read-only verification operation:
  `f8856947-d044-4b72-80b8-74015a7852ed`
- evidence operation: `ec8d3154-db3d-4b98-86b1-3f0014215b49`
- evidence plan fingerprint:
  `db0c27d8d71c3ef22c8736692c5ac6b1f45450ff0fd4e1136baed004a3dc5d09`
- evidence journal: `69f8d419-4dbe-4985-bf52-5df6cb87694d`
- publication operation: `93ce3323-9aed-4bf1-9db8-0a12a69a7e6e`
- publication plan fingerprint:
  `0851c5654d0f6a2291e693739252d08c577d562e0922d09524b36daf8a63f787`
- published Image Set: `19dfa665-cb40-41c0-b4c0-e6c38e5a15a7`

Every mutating phase used its separately displayed exact confirmation phrase.
The source was resolved through the exact VHD image and stable partition UUID;
disk numbers were display/provider inputs only after that association.

## Verification evidence

The capture journal completed all three planned mutations. Separate read-only
verification passed all six checks:

1. repository identity and staging path
2. capture-plan custody
3. metadata contracts
4. exact image binding
5. DISM WIM inspection
6. image SHA-256

The resulting one-index WIM is 1845 bytes and has SHA-256
`ea422d8c8f674c1db68bf7a1e39adb5fa2c9cd67cc33e71afed325463fa8f163`.
After confirmed evidence persistence, the manifest status was `Passed` and the
adjacent checksum document matched that hash. Confirmed `AtomicRename`
publication removed the operation staging path and produced one catalog entry
whose state was `Available`.

Repository validation and all 300 PowerShell unit tests passed before the
evidence and publication phases.

## Defect exposed during qualification

The first isolated run, operation
`c8f8b837-c8a5-48e0-b69a-586f6f9d13c4`, successfully created a WIM but failed
before metadata because the native `New-WindowsImage` output and normalized
provider result were both returned to the imaging engine. The failed staging
was preserved for inspection. Commit `09631c9` suppresses native mutation
command output for both capture and apply providers and adds regression tests
requiring one normalized result. The successful qualification used a fresh VHD
and repository rather than deleting or reusing failed staging.

## Qualification boundary

The source contains the minimum offline-Windows marker plus a small fixture
file; it is intentionally not a real or bootable Windows installation. This
run qualifies guarded source binding, DISM capture mechanics, journaling,
metadata, verification, evidence persistence, publication, and discovery on
this Windows host. It does not qualify capture consistency for a real offline
Windows volume, restoration, deployment, physical disks, or boot success.

Both disposable VHDs and the failed and successful generated evidence remain
outside the repository for inspection.
