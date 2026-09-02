# Instructions for coding agents

These rules apply to the entire repository.

## Architecture

- Preserve independent boundaries for bootstrap, launcher, shared capability
  modules, and plugins. Do not couple modules through hidden global state.
- Prefer Windows PowerShell 5.1-compatible syntax and APIs. Document exceptions.
- Keep the launcher framework undecided until an architecture decision is
  accepted. Do not introduce a GUI framework as part of incidental work.
- Keep cross-platform validation separate from Windows-only ADK/DISM assembly.
- Treat the WIM as the primary artifact and ISO generation as opt-in.

## Safety

- Discovery and planning are read-only. Never silently select Disk 0 or derive a
  target from a drive letter, volume label, source path, ordering, or heuristics.
- Destructive operations require explicit target selection, a clear summary of
  every planned mutation, and affirmative confirmation immediately beforehand.
- Mock storage mutation in unit tests. Real disk and boot tests require marked,
  disposable, isolated infrastructure.
- Do not log secrets, recovery keys, credentials, or unnecessary personal data.

## Licensing and artifacts

- Do not add or fetch Windows PE, Windows/ADK files, drivers, Macrium software,
  generated WIM/ISO files, or other proprietary/non-redistributable binaries.
- Verify and document provenance, license, and redistribution rights before
  adding any dependency or bundled tool. Apache-2.0 applies to contributions.
- Keep generated content under ignored build, staging, mount, test-result, or
  `dist/` paths. Do not claim an artifact works until it is built and boot-tested.

## Contributions

- Keep changes focused and dependency-light. Use placeholders where a decision
  is pending, with explicit boundaries and status.
- Add Pester tests for PowerShell behavior and ensure host-changing commands can
  be mocked. Run safe Linux checks plus applicable Windows checks.
- Review diffs for fixed device assumptions, destructive defaults, binaries,
  generated output, secrets, and licensing concerns before committing.
- Update architecture, safety, build, and roadmap documentation when contracts
  or project status change.
