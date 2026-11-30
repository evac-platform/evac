# EVAC Builder 1.1.6

Download **EVAC-Builder-Setup-1.1.6-x64.exe** for the complete installation.
The initial setup window has two independent checkboxes, both checked by default:

- Install Windows ADK and WinPE.
- Install the build helper.

You can deselect either. EVAC Builder is always installed. Setup presents the
EVAC license and, when needed, Microsoft's original ADK/WinPE license terms.
After administrator approval, it installs the selected components in order
without opening Builder for a separate prerequisite setup step. Already-ready
ADK components are skipped. The helper is configured for the Windows account
that started setup, including when administrator approval uses another account.

The setup window stays open with an animated activity bar, the current download
or installation stage and elapsed time. It reports failures, exposes setup logs
and stops before subsequent components if an earlier step fails. Completed
prerequisites are retained if a later component fails; setup can be retried.
Windows is never deliberately restarted by setup.

The raw MSI is an advanced Builder-only installation option. It no longer
launches prerequisite setup after finishing. In-app updates choose the unified
setup when the release contains one, and still support older MSI-only releases.

No Microsoft ADK or WinPE files are bundled. Their verified Microsoft setup
packages are downloaded on the user's PC. The setup EXE and MSI remain unsigned.
Full fresh-machine installation still requires qualification. See
[setup implementation](../unified-setup.md) and
[ADK prerequisite setup](../adk-prerequisite-setup.md).
