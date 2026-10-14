# Windows installation selection candidate - October 10, 2026

Capture now asks for one numbered offline Windows installation. The selected
root, stable disk/partition identities, and byte size come from the same fresh
read-only snapshot. Boot Repair uses that chooser followed by a numbered EFI
partition on the same disk. Neither workflow selects a default target.

`windows.installations` uses the existing Storage discovery service, reports
locked volumes without claiming Windows is present, and excludes the running
environment by runtime root and partition association, including path aliases.
The TUI labels the running recovery environment separately even when its RAM
disk is absent from physical storage inventory. Drive-letter access paths are
preferred for presentation when present on the identified partition.

## Validation

- All 535 unit tests passed under Windows PowerShell 5.1 / Pester 6.1.0.
- Seven new tests cover identity binding, runtime partition aliases, locked
  volumes, numbered selection, cancellation, invalid choices, and no available
  installations. Existing capture and boot-diagnosis workflow tests passed.
- PowerShell syntax and diff whitespace checks passed.
- Source-only repository policy/link validation passed on an isolated snapshot;
  no separate Linux-host run is claimed.
- All 18 independent artifact-verification checks passed.
- The standard ISO booted to Home / Platform Status in the fixed disposable
  Generation 2 qualification VM. Home reported Succeeded with required modules
  initialized, wired Internet connectivity, and trusted network time.
- The VM was returned to Off. No disk layout, deployment, boot-repair, or native
  capture mutation was performed in this run.
- The ISO was copied to the physical USB Ventoy volume and SHA-256 verified.

## Exact candidate

- Base commit: `5a34648866eccd8448ef2e00d72ea6a70d1aca84` plus existing and new
  uncommitted changes recorded in provenance.
- Build plan: `09e12f17-e7cf-44c8-8118-9f6cb91aca30`.
- WIM: `WinPE-Recovery-WindowsSelection-20261010.wim`.
- WIM SHA-256: `787a920360547c551b88019286833161cf9a9b421f80eebc9ddce74d76f9f4ad`.
- ISO: `WinPE-Recovery-WindowsSelection-20261010.iso`.
- ISO SHA-256: `a63b7bc9405c7b0e6b48000db670911d2ca78a45c16b45b112e1b697a572f630`.
- Pinned AMD64 en-US ADK `10.1.26100.2454`; source WIM unchanged and marked
  workspace removed by the guarded builder. Previous candidates preserved.

Artifact verification JSON, USB-copy verification JSON, and the inspected VM
Home screenshot are retained in the October 10 `what-x20/work` chat workspace.
This is an uncommitted field-test candidate, not a signed release. The new
selection interaction has automated coverage and the candidate has a standard
ISO VM boot result; real offline Windows selection/capture on physical hardware
remains the user's next test. Capture destination repository identity prompts
are unchanged. Boot-repair execution remains unavailable from the TUI.
