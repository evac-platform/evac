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

## Step 2 - Docs and license: complete

- LICENSE replaced with the unmodified GPL-3.0 text (copied from the local Git
  for Windows xz license directory; no download). Manifests, C#/C headers,
  CONTRIBUTING, AGENTS.md and live docs now say GPL-3.0-or-later.
- README rewritten header (name, expansion, tagline, description), architecture
  (Prime/Prime TUI/Prime GUI planned/Scout/Voyager planned/modes), contributing-
  a-mode stub, vendor disclaimers. docs/architecture.md gained an EVAC
  components section. ROADMAP gained the Voyager note and mode-regression note.
- New docs/FORMAT-PROVENANCE.md (facts only). "Clean-room" wording in
  docs/macrium-reflect-image.md and CHANGELOG.md replaced by a pointer.
- Historical records left as written: docs/releases/*, docs/qualification/*,
  docs/initial-scaffold-plan.md still say Apache-2.0 for the period they cover.
- **Deferred / surprising:** the PDH adapter profile pins the LICENSE hash and
  adapter source hash. Both were regenerated with sha256sum and the profile's
  License field set to GPL-3.0-or-later. `BinarySha256` was NOT re-pinned: no Zig
  compiler is available here. Only a comment line changed in `pdh_unavailable.c`,
  so the binary should be bit-identical, but `tools/Build-RecoveryChromiumPdhFallback.ps1`
  must be run with the pinned Zig (0.14.1) to verify; it throws if the hash differs.
- Tests: full unit run 1116 passed, 1 failed (Repository.Tests README assertion for the removed intro sentence). Sentence restored under Scout; Repository.Tests re-run 10/10. Full suite not re-run after that one-line README fix. Syntax check passed.

Next: Step 3 (engine rename).
