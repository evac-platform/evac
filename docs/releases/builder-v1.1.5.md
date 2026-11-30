# EVAC Builder 1.1.5

The installer now offers **Open EVAC Builder and set up missing ADK
prerequisites**, checked by default, when installation finishes. Builder
downloads the required Microsoft setup packages, shows their original Microsoft
license terms and waits for explicit acceptance. After Windows administrator
consent, it installs Deployment Tools first and the WinPE add-on second. Already
installed components are skipped, and the Builder refreshes readiness afterward.
You can also start this flow from **Set up ADK and WinPE** in Builder.

The download and setup work happens outside the MSI installation transaction.
Declining the license or administrator prompt leaves Builder installed and lets
you retry later. A component failure stops the sequence and records its setup
log. Setup passes `/norestart`; a required restart is reported to the user and
does not automatically start another installer.

Automatic setup uses Microsoft's ADK/WinPE 10.1.26100.9457 packages. An existing
Deployment Tools installation in the 26100 family can receive the matching
WinPE add-on. Other existing ADK families and incomplete installations retain
the **Use downloaded installer** fallback; they are not removed or replaced.

No Microsoft setup packages, license files or WinPE images are shipped in the
MSI. They are downloaded directly from Microsoft on the user's computer. See
[ADK setup implementation and provenance](../adk-prerequisite-setup.md).

Builder includes the update checks and conditional prerequisite controls from
[1.1.4](builder-v1.1.4.md). The MSI remains unsigned.
