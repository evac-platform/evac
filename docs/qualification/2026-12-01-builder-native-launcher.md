# Builder 1.2.5 native launcher -- 2026-12-01

## Scope

The source candidate replaces the installed shortcut's direct PowerShell target
with `EVAC-Builder.exe`, a Windows-subsystem x64 executable compiled using the
existing Windows .NET Framework compiler. Setup's Open Builder action uses the
same entry point. Scout remains 1.2.1.2 and its minimum Builder remains 1.2.4.
The build engine, release updater, broker and script-set selection are unchanged.

The launcher resolves only its sibling `build/Start-EvacBuilder.ps1`, starts
inbox Windows PowerShell 5.1 with no console, STA, no profile and no interactive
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

## Remaining qualification

Full-suite, packaged MSI/setup inspection, actual staged-app launch and installed
1.2.4-to-1.2.5 Start Menu/finish-page checks are recorded as they complete.
The installed test must confirm that opening and closing the Builder leaves no
console or invisible launcher host, and that the existing selected script set,
work/output data and update/build actions remain usable. No new recovery-media
build or boot qualification is claimed for this Builder-only entry-point change.
