# Single-confirmation capture and DISM diagnostics qualification

Candidate: WinPE-Recovery-CaptureSimple-20261011. Built from the installed AMD64
ADK 10.1.26100.2454 profile, base commit 5a34648866eccd8448ef2e00d72ea6a70d1aca84
with uncommitted changes recorded in provenance. Build plan
aa8fbac5-4040-438f-b563-e9cc0f86196c. Source WIM unchanged; marked workspace removed.

- WIM SHA-256: 8c5e222dccfc0bd3d8d4e4e9d70b8a1a445a2c207383ae5cd937e1b92f77eb79
- ISO SHA-256: 0dee211a26466239b12bb17ddd5e5e7475b6c7f3ea68e67ff0ba36e06260375d
- 129 distinct focused Windows PowerShell 5.1 tests passed across TUI, capture
  planning, storage binding, execution, imaging, workflow and repository search.
  Syntax, source snapshot policy validation and whitespace checks passed.
- Independent artifact verification passed all 18 checks.
- Exact standard ISO booted in the fixed disposable Generation 2 Hyper-V VM.
  Home reported Succeeded, required modules initialized, wired Internet and
  trusted network synchronization. VM was returned to Off after testing.
- The production confirmed-capture TUI handler and shared services completed
  native DISM capture, read-only verification, verification evidence persistence,
  atomic publication and catalog discovery using one affirmative Y. A preceding
  cancellation used one negative response and created no staging directory.
- Native DISM used disk-backed staging scratch and retained capture-dism.log.
  The published manifest was Passed and catalog entry Available. Staging was
  empty after atomic publication. No qualification script was added to the ISO.
- Synthetic published ImageSetId: 8796945e-1025-4db2-8299-fd4c71e2a713.
- Synthetic WIM SHA-256: 5432b1f5e48324b0ce4b9c7af3be34e1eabfac81322eecd81a14ded9c0fb475a.

Native testing used explicitly revalidated disposable source disk
60022480F327721DA88633673BB801AD, partition
{2a3e5b2c-8ccb-491d-ac8d-802b4be3532b}, and destination disk
60022480620C979CAB51449D431984E5, partition
{a8b24596-d8d3-403f-8d8f-7a4ce0033f2c}. A temporary synthetic SYSTEM fixture was
removed after testing. Published qualification content remains on the disposable
disk. Evidence was exported through Export-QualificationLogFiles request
ab939e89-cf7f-4760-a405-608663806db8 and copied into the chat work directory.

The new ISO was copied to Ventoy and SHA-256 verified. USB serial
03046424112125063741 was checked before retention cleanup. Superseded platform
artifacts in local dist, older qualification ISO/WIM copies, and the prior USB
ISO were removed, reclaiming 6,369,493,982 bytes. Other rescue tools, captured
images, analytics, failed physical staging and qualification records remain.

The latest physical analytics confirmed successful network time correction and
a native capture failure approximately five minutes after execution began.
The previous build retained no native error or DISM log, and its staging had no
WIM. That original cause remains unproven. This build adds repository-backed
scratch and persistent failure diagnostics; it does not establish successful
capture of the user's full offline Windows installation. Physical retesting is
still required.
