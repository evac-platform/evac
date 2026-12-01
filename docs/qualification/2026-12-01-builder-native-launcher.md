# Builder 1.2.5 native launcher -- 2026-12-01

## Scope

The source candidate replaces the installed shortcut's direct PowerShell target
with `EVAC-Builder.exe`, a Windows-subsystem x64 executable compiled using the
existing Windows .NET Framework compiler. Setup's Open Builder action uses the
same entry point. Scout remains 1.2.1.2 and its minimum Builder remains 1.2.4.
The build engine, release updater, broker and script-set selection are unchanged.

The launcher resolves only its sibling `build/Start-EvacBuilder.ps1`, starts
inbox Windows PowerShell 5.1 with no visible console, STA, no profile and no interactive
console input, and waits for it to exit. Its `asInvoker` manifest preserves the
caller token; normal startup does not request administrator consent. Inherited
PowerShell module paths are removed so Windows PowerShell initializes its own.
Output pipes are drained and a bounded stderr tail is saved only for failures
under the user's local application data. A native error dialog provides the
failure and log location. Unsupported arguments and missing entry points fail
visibly without an invisible persistent host.

## Native fixture evidence

Windows tests compile the real launcher through the same helper used by MSI
packaging. The harmless fixture entry point records console handle, Windows
PowerShell version, STA apartment, caller elevation, exact script path and
working directory. Its directory contains spaces, non-ASCII characters,
apostrophe, ampersand and brackets. The parent supplies an incompatible module
search path to check environment isolation.

The compiled image is x64 with GUI subsystem 2. The child has console handle
zero, Windows PowerShell 5.1, STA and the same elevation as its parent. The
launcher stays alive until the child exits, then returns its code. Pipe-pressure
and failing-entry fixtures produce a readable error with a bounded log. Missing
script and unsupported-argument cases exit without launching another script.
Error dialogs are closed only for the fixture PID and its logs are cleaned up.
The setup finish-page UI test opens the native target without RunAs.

The focused launcher/setup suite passed 10 tests under Windows PowerShell 5.1
and Pester 6.1.0. Native startup tests are Windows-only; Linux can check syntax,
manifest/shortcut wiring and the existing platform-independent suite.

## Candidate artifact and staged application

Clean source `7b6e8c4de12772a1d33b763096054591054a6d92` produced:

| Artifact | SHA-256 |
| --- | --- |
| MSI 1.2.5 | `acea4311b8eb2337d9cee3d4b68bcee9d98ee4be012bc67d95412c7ee0a49f6e` |
| Setup EXE 1.2.5 | `bafdb09d7077815a362a21f8c4cd37d017e6e7d5e4214344911bb79c194a80d2` |
| Packaged native launcher | `2297fdc6f929a014c4167d4fe3a616a7436a113548317ff388f9478992fa7e0b` |

The MSI contains 207 files. Read-only database inspection confirmed its shortcut
targets `[INSTALLFOLDER]EVAC-Builder.exe` with no arguments and the launcher
file version is 1.2.5.0. The native file extracted from the MSI matches the
tested staging bytes and embeds an asInvoker/uiAccess=false manifest. The setup
payload/version, embedded MSI hash and checksum sidecar were verified.

The actual staged application opened as EVAC Builder 1.2.5 with one direct
PowerShell child and closed normally, returning zero and ending the launcher.
One hidden console host was observed during startup helpers, with no visible
console window. This is distinct from the fixture's initial console handle of
zero; a hidden host's existence alone does not indicate a visible flash.

Repository policy, PowerShell syntax and all 1,305 Windows PowerShell 5.1/Pester
6.1.0 unit tests passed across 96 files in four independent process groups.
There were no failures or failed containers. Linux CI checks the PR commit.

## Installed qualification scope

The initial 1.2.5 candidate was delivered for installed upgrade and shortcut
checks. The final 1.2.6 installed results below supersede that pending gate.
No new recovery-media build or boot qualification is claimed for this Builder
entry-point and layout change.

## Follow-up candidate 1.2.6

Builder 1.2.5 was installed on the qualification machine. Read-only inspection
confirmed one registered Builder product (1.2.5), one common Start Menu shortcut
targeting the installed native executable without arguments, native version
1.2.5.0 and a running window titled EVAC Builder 1.2.5. The setup log records
successful removal of the prior product and recreation of that shortcut. A
reported 1.1.7 search result was traced by the owner to a different PC; no
installer defect was reproduced and no cache reset or extra cleanup was added.

Candidate 1.2.6 keeps the launcher and hides healthy ADK/WinPE/helper details
from the header. Missing prerequisites and inspection failures remain visible;
the script version and update actions remain available. The version increment
allows a major upgrade from the already installed 1.2.5 candidate. Scout remains
1.2.1.2 with minimum Builder 1.2.4. Windows layout tests cover the collapsed
healthy header and restoration of missing-prerequisite messages/actions.

The installed upgrade and final UI checks passed; see the installed results below.

### Verified 1.2.6 artifact

Clean source `ad0240be99680cfc91a285227ab2cb56f043865a` produced:

| Artifact | SHA-256 |
| --- | --- |
| MSI 1.2.6 | `5e7a56dc6c0fa709c4871f7cbc1252e039bf30e892784b0e73b1d71923e14f54` |
| Setup EXE 1.2.6 | `7d94ba1c16a4357cb8d14c69b061398433d02b45154a4fbb6da344bee6677437` |
| Packaged native launcher | `161c783496955bfd7da54848a973f3c9efbf8e77b7b59bebbaaf22d196564a55` |

The setup payload version, embedded MSI hash, sidecar and delivered Desktop/output
copies match. Read-only MSI inspection confirms 207 packaged files, native version
1.2.6.0, unchanged shortcut target/working directory, asInvoker manifest, and
extracted native bytes matching staging. Its Upgrade table retains the product
family and includes both 1.1.7 and 1.2.5 for removal; RemoveExistingProducts runs
before InstallFiles. The product code differs from installed 1.2.5. This package
inspection is supplemented by the installed-upgrade check below.

All 1,305 Windows PowerShell 5.1/Pester 6.1.0 tests passed again across 96 files,
including all 15 layout cases and the native-launcher/setup coverage. Repository
policy and PowerShell syntax passed. The Windows-only cases still need Windows;
Linux CI covers the platform-independent cases. No new recovery-media boot test
is claimed here.

### Installed 1.2.6 results

The owner installed 1.2.6 over the earlier candidate and confirmed that the UI
opens correctly, the extra header details are gone, and no PowerShell window
flashes. Read-only inspection confirms that both uninstall registration and the
Windows Installer upgrade family contain only Builder 1.2.6. The common Start
Menu shortcut points to the installed native launcher with no arguments and the
correct working directory. Its SHA-256 matches the packaged launcher above.

The selected script set remains 1.2.1.2 with its original archive digest; all 164
files pass manifest/hash verification under the installed 1.2.6 shell. The
legacy migration probes in both work and outputs retain their original hashes.
The data root and script store retain explicit Administrators/SYSTEM full control
and Users read/execute access; the existing work/output folders remain writable.
Native lifecycle/failure tests, the actual 1.2.5 staged application and the
installed 1.2.6 owner report establish the entry-point/layout scope. Setup's
finish-page wiring is covered by the real handler test; no new recovery-image
build, DISM assembly or hardware boot qualification is inferred from this work.
