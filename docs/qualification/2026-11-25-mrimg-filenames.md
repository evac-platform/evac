# MRIMG custom names and renames -- 2026-11-25

Candidate `WinPE-Recovery-MRIMG-preview-20261125-r2` was built from clean
`5b3310003975d65977c562f2be286686d9e2c9f3` on the local
`feature/macrium-restore-preview` branch. The public 1.0 release is unchanged.

## Change and safety boundary

Removed the requirement that the recorded original image name equal the image
ID followed by `-00-00.mrimg`. Custom capture names, disabled image-ID prefixes
and subsequent file renames are accepted. Names are labels; metadata and file
dependencies determine eligibility. Split-file numbering, partition references,
header references, all block file numbers (including zero-length entries),
layout coverage, checksums and restore guards remain enforced.

Only the independent MRIMG reader changed in runtime code. A diff against
`4dcca1d` confirmed no changes to DISM/WIM imaging, capture, deployment, Windows
volume restore, EFI preparation, build code or launcher code. Future builds
inherit this filename policy through the repository instructions.

## Verification

- All 1,070 Windows PowerShell 5.1 unit tests passed, zero failed or skipped.
- All 51 focused MRIMG/parser/menu tests passed under PowerShell 7. Tests
  cover standard names, custom names without prefixes, custom prefixes,
  chain-like names, external renames and refusal of actual foreign-file
  dependencies or split parts even with a custom name.
- Repository policy/link checks passed against a source-only snapshot.
  PowerShell syntax validation, diff checks and source secret scanning passed.
- All 18 artifact checks passed, including source ADK WIM and build-profile
  hashes. The builder reported unchanged source and removed its marked workspace.
- The exact ISO reached the recovery menu in the isolated Generation 2 VM.
  `Start-VMFromDvd` attached this ISO; the guest reported
  `PEBootType = Ramdisk:OpticalDrive`.
- Inside that WinPE boot, the in-image reader compiled and verified a generated
  37,203-byte fixture recorded as `C:\Laptop backup.mrimg`, opened under the
  different external name `X:\mrimg-test.mrimg`. Result: IsSupported=True,
  FullVerification=Passed, VerifiedBlocks=2. Only the RAM disk was written;
  no physical restore target was selected or opened. The VM was stopped afterward.

Full-suite logs/results, artifact report, delivery record and screenshots are
retained under ignored `work/` paths with `macrium-names-` and
`recovery-MRIMG-preview-20261125-r2-` prefixes.

## Artifacts and delivery

| Artifact | SHA-256 |
| --- | --- |
| WIM | `2e56d62e3516ba210ae6cd95fa56558565a40bb52f7cb1db5ea356fed794008c` |
| ISO | `97078fa00554341d285b2fa9f66e316fc3c34911630a641be205792559a854af` |

The 742,985,728-byte ISO was delivered to both
`\\TRUENAS\home-server\WinPE-Recovery-MRIMG-preview-20261125-r2.iso` and
`E:\WinPE\WinPE-Recovery-MRIMG-preview-20261125-r2.iso`. Each destination's
SHA-256 matched the local artifact. The previous server preview was archived;
the preceding preview remains as a fallback locally and on Ventoy.

Ventoy's stable `WinPE/winpe-revocery-platform.iso` (1.0) and its complete
`ventoy.json` were checked before and after delivery and are unchanged. That
stable copy is protected across previews until the operator explicitly chooses
a major replacement such as 2.0. The retained stable local build is also kept.

Native MRIMG restore and Windows boot/sign-in remain pending the operator's
local spare-disk test. See the [format and test guide](../macrium-reflect-image.md).
