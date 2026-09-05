# Phase 1 reuse assessment

Reviewed 2026-09-04 (WS01 local date). No external code or binaries were imported.
Keep the Microsoft DISM provider for Phase 1. Preserve command, plan,
confirmation, stable identity, evidence, journal, and repository boundaries.

| Component / inspected revision | Existing value and maintenance | Runtime / dependencies / license | Safety and overlap | Decision |
| --- | --- | --- | --- | --- |
| [wimlib](https://wimlib.net/), 1.14.5 (2026-01-29); README, COPYING, capture/apply/verify manuals | Maintained WIM capture, apply, inspection, split and archive verification engine; native Windows metadata handling | Native Windows executable callable from PS 5.1; adds executable/library and distribution obligations. CLI GPL-3.0-or-later; Windows libwim also offers LGPL-2.1-or-later. Not Apache-2.0 code | Explicit path arguments are a useful provider boundary, but it supplies no project identity, confirmation or repository safety. Capture/apply overlap current DISM | Worth evaluating later as optional provider, especially full archive verification; do not write a new WIM parser/compressor. No replacement needed for first DISM capture |
| [Fefeco scripts](https://github.com/Fefeco/dism-winpe-imaging-scripts/tree/c56fc140b007859d0c820f976271407a475b932a), README, capture.cmd, deploy.cmd | Three-commit project; latest push 2026-07-13. Native DISM workflow and cloud-placeholder exclusion example | CMD in WinPE; DISM/DiskPart/BCDBoot already native. No LICENSE in inspected tree or detected repository license: redistribution not established | Defaults target disk to 0; storage derives from script drive; source scan uses drive letters. Simple confirmation does not bind full plan. Duplicates orchestration | Reject adoption. Exclusion-policy behavior is a useful research/test topic only; never silently exclude user content or copy unlicensed code |
| [Hexalon Imaging-Win10.ps1](https://gist.github.com/Hexalon/09518dd60aa811499998), revision 40e62fa08b79edf53e1f2e20242f37b7360a181b | Historical 2016 script, gist updated 2017-08-17; capture/deploy/partition/menu example, no evidence of current maintenance | Requires PS 4, Storage/DISM and administrator; author records WinPE 10/PS 5 testing. Native tools, no need for added engine. No clear whole-script redistribution license; isolated helper comment says no license | Assumes one physical disk, uses RAW/bus filters and fixed boot paths, broad confirmation suppression; capture Start-Process lacks explicit native exit-code validation | Reject adoption. Existing provider wrappers and orchestration are stronger; no maintenance reduction |
| [RecastOSDCloud](https://github.com/RecastSoftware/RecastOSDCloud/tree/6ad3b7d8699d40683835070207da8a6a62c6026e), README, manifest, CLI entry and tree | Actively maintained cloud OS/driver deployment framework; latest push at review 2026-09-05 UTC | Manifest PS 5.1; WinPE/Windows deployment with cloud content and substantial module surface, optional GUI; repository GPL-3.0 | Full deployment framework rather than a small imaging provider. Review does not establish targeting/confirmation equivalence to this project. Duplicates and expands orchestration | Reference for future driver/runtime interoperability only. Do not embed or substitute its workflow; no demonstrated Phase 1 reliability gain |

The wimlib [license text](https://raw.githubusercontent.com/ebiggers/wimlib/master/COPYING)
distinguishes the CLI from the dual-licensed library. Any future distribution
must retain notices and satisfy the applicable source/relinking requirements;
do not relabel upstream code Apache-2.0. An independently invoked optional CLI
is the preferred evaluation boundary. No binary redistribution is approved by
this survey.

The [capture manual](https://wimlib.net/man1/wimcapture.html) and
[apply manual](https://wimlib.net/man1/wimapply.html) describe native Windows
metadata support. The [verify manual](https://wimlib.net/man1/wimverify.html)
describes checking archive structure and file data, which is useful beyond the
current project's metadata inspection plus whole-WIM SHA-256. Future adoption
requires representative ACL/ADS/reparse/hard-link and DISM interoperability
tests in the pinned WinPE environment, strict exit/warning handling and exact
provider binding. It does not replace a real capture/restore/boot qualification.

Ventoy's [WIM boot plugin documentation](https://www.ventoy.net/en/plugin_wimboot.html)
was also reviewed for boot instructions. Its `ventoy_wimboot.img` contains
Microsoft-derived boot files; use operator-provided media, never add that image
to this Apache-2.0 repository.
