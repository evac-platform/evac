# EVAC Builder 1.1.3

Fixes the prerequisite section when the Windows ADK, Windows PE add-on or build
helper is missing. The full status message stays above the download and setup
buttons. Buttons wrap onto another row in narrow windows, and the build fields
scroll when needed. Rechecking prerequisites and resizing update the layout.

This is a maintenance update to the Builder 1.1 release branch. It includes the
same portable browser bundle as Builder 1.1.0. Microsoft ADK and Windows PE files
are not included; install both from Microsoft using **Download prerequisites**.

Run `EVAC-Builder-1.1.3-x64.msi` to upgrade Builder 1.1.0. Windows 10 or 11 x64
and Windows PowerShell 5.1 are required. The MSI is unsigned, as was 1.1.0.

Validation covers missing prerequisites, minimum window width, long ADK paths,
rechecking status and larger text through Windows Forms layout tests. The
repository policy, PowerShell syntax and unit checks must pass before publishing.

See [Builder 1.1.0](builder-v1.1.0.md) for installation, licensing and remaining
build requirements.
