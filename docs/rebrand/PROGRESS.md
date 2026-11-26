# EVAC rebrand progress

Source of truth for resuming across sessions. Handoff: Phase 2 execution
(8 steps, one commit each). `docs/rebrand/PHASE1-AUDIT.md` was not present in
the repository when Phase 2 started.

## Step 1 - Baseline: complete

- Base commit: `07e3b22`.
- Pester 6.1.0 on PowerShell 7.7.0, `tests/unit`: 1117 passed, 0 failed,
  0 skipped, 0 failed containers (about 5m15s).
- `tools/Test-PowerShellSyntax.ps1`: passed.
- `tools/Test-Repository.py`: exits 1, but only for "missing final newline" in
  ignored, untracked paths (`work/`, `dist/*.provenance.json`). Pre-existing
  and unrelated to tracked source.
- Windows PowerShell 5.1 run of the unit suite was not repeated in this step.
- Build (ADK) was not rerun at baseline; it is exercised in Step 6.

Next: Step 2 (docs and license).
