# ADR 0008: Launcher and qualification boundaries

- Status: Accepted
- Date: 2026-09-04

## Decision

The technician launcher will be a PowerShell-driven, console-hosted text user
interface (TUI).

The TUI is the primary technician experience and is intended to provide a
full-screen, keyboard-first recovery interface with structured navigation,
menus, selection lists, status views, progress presentation, confirmation
screens, and other console-oriented controls.

The launcher is presentation only and must consume the framework-neutral
command layer. TUI input handlers and presentation components may not call
providers or native operating-system tools such as DISM, Storage cmdlets,
DiskPart, BCDBoot, BCDEdit, or SMB commands directly.

The underlying command layer remains independent of the presentation framework
so that the same commands may also be consumed by a basic CLI, automation,
plugins, or a future alternative presentation layer without duplicating
planning, validation, confirmation, or safety logic.

A basic PowerShell/CLI fallback must remain available when the TUI cannot start
or when a technician intentionally bypasses the primary launcher for
diagnostics. The fallback does not bypass command-layer safety or confirmation
requirements.

The TUI must target capabilities available in the supported Windows PE and
Windows PowerShell 5.1 runtime. It must not depend on Windows Forms, WPF, HTA,
WebView, Electron, a browser runtime, or a separately compiled modern .NET UI.

Console rendering must degrade safely when advanced terminal capabilities are
unavailable. Correct operation must not depend on ANSI color, Unicode box
drawing, mouse support, terminal resizing, or other optional presentation
features. Plain-text rendering and keyboard navigation must remain sufficient
to perform supported workflows.

Runtime qualification must verify the console and PowerShell capabilities
required by the selected TUI implementation. Qualification must fail if a
mandatory launcher dependency cannot load or the launcher cannot initialize its
required command-layer context.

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

The current thin launcher will evolve into separable TUI presentation,
navigation, input-handling, and view-model components over the existing shared
command layer.

The primary user experience will remain keyboard-first and suitable for WinPE
rather than evolving into a conventional desktop GUI.

The launcher must preserve the existing architecture in which simulation,
planning, target selection, confirmation, execution, verification, and evidence
remain owned by shared commands and services rather than by presentation code.

The TUI may improve technician usability through structured screens and
navigation, but it must not introduce hidden state or independently retain
authority over operation plans or confirmations.

A minimal CLI/PowerShell recovery path remains available as a fallback, while
the TUI is the normal technician-facing launcher.

The previously selected Windows Forms runtime is no longer a mandatory platform
dependency. Any WinForms-specific qualification checks added solely for the
launcher decision must be removed or replaced with qualification checks for the
actual TUI runtime requirements.

No production WIM rebuild is attempted on an unsupported host, and synthetic
capture evidence does not imply real-Windows qualification. Suitable servicing
and disposable Windows environments are resource prerequisites, not unresolved
architecture decisions.
