# ADR 0008: Launcher and qualification boundaries

- Status: Accepted
- Date: 2026-09-04

## Decision

The technician launcher will be a PowerShell-driven Windows Forms application.
WinForms is presentation only and must consume the framework-neutral command
layer; event handlers may not call providers or native operating-system tools
directly. WPF, HTA, WebView, Electron, and a separately compiled modern .NET UI
are outside the selected design. Runtime qualification must fail when the
required WinForms runtime cannot load.

Production/current WinPE WIM servicing belongs on a dedicated, supported
Windows host with the intended matching ADK and WinPE add-on. Provenance must
distinguish that future artifact from the existing boot-tested candidate and
record servicing-tool, source-image, architecture, component, and qualification
identity where practical.

Real-content qualification may use a genuine disposable Windows VM/VHD. It
must be shut down and presented offline for capture. Generalized-image testing
additionally requires Sysprep. Capture, evidence, publication, deployment, and
boot claims remain separate qualification gates.

## Consequences

The current thin launcher will evolve into separable WinForms presentation,
navigation, and view-model components over existing commands. No production
WIM rebuild is attempted on an unsupported host, and synthetic capture evidence
does not imply real-Windows qualification. Suitable servicing and disposable
Windows environments are resource prerequisites, not unresolved architecture
decisions.
