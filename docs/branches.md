# Repository branches and pull requests

Snapshot checked against the GitHub branch list and pull-request metadata on
2026-12-02. Remote branches, retained local branches and qualification media
have different status; a local branch or tested ISO does not establish a merge
or public release.

## Current GitHub branches

| Branch | Observed head | Purpose and PR status |
| --- | --- | --- |
| `main` | `b5a505b` | Protected default/production branch. Includes merged product-model documentation and development-tool speedups. |
| `feature/vhdx-physical-restore` | `f821387` | VHDX physical restore; [draft PR #17](https://github.com/evac-platform/evac/pull/17), targeting `main`. |
| `feature/host-qualification-broker` | `734b9f7` | Separate fixed-fixture host qualification broker; [draft PR #18](https://github.com/evac-platform/evac/pull/18), targeting `feature/vhdx-physical-restore`. |
| `feature/vhdx-restore-qualification` | `dc74669` | Synthetic WinPE restore qualification; [draft PR #19](https://github.com/evac-platform/evac/pull/19), targeting `feature/host-qualification-broker`. |

The open stack is **#17 -> #18 -> #19**. Qualification evidence in a later PR
supplements its parent work; it does not mean the parent has merged. Retarget
children after their parents merge, preserving the existing no-rebase/no-force-push
plan. Applicable checks, Windows qualification and owner merge approval remain
required. Do not enable auto-merge.

## Merged work

- [PR #20](https://github.com/evac-platform/evac/pull/20),
  `docs/product-model`, merged into `main` on 2026-12-02. Its remote branch is
  deleted. It documents Prime, Scout and Ranger; it does not implement Ranger.
- [PR #21](https://github.com/evac-platform/evac/pull/21),
  `perf/speed-optimizations`, merged into `main` on 2026-12-02. Its remote branch
  is deleted. It speeds repository checks, syntax validation and unit-test/CI
  execution, including child-host module-path isolation. It does not change
  recovery-runtime performance or VHDX page initialization.

## Local work and retained branches

These branches existed locally at inspection time but were absent from the
current GitHub branch list. They must not be presented as published remote work.

- `fix/vhdx-restore-large-disk`: based on the qualification branch; contains the
  Scout 1.2.2.1 progress-overflow correction, tests, qualification/delivery record
  and this documentation follow-up. No GitHub PR exists for it at this snapshot.
  See [exact qualification and limits](qualification/2026-12-02-vhdx-progress-overflow.md).
- `feature/wlan-diagnostics`: separate read-only portable Wi-Fi diagnostic-kit
  work. No GitHub PR exists for it at this snapshot.
- `docs/product-model` and `perf/speed-optimizations`: retained local copies of
  merged topics; their deleted remote branches are not active work.
- `feature/version-1.2`: retained local branch from earlier Builder/version work;
  its former upstream is absent. Do not describe it as a pending remote feature.
- `release/1.1`: retained locally for the legacy 1.1 line only, not the production
  branch for new 1.2 work. New releases use tags on `main`.
- `backup/pre-merge-qualified-362e3c0`: local preservation reference, not an active
  feature or public release branch.

This inventory does not authorize branch deletion, retargeting, merging or release
publication. Refresh GitHub metadata and remote-tracking refs before the next
status update; local `main` and retained local topics can lag the remote.

See [contribution rules](../CONTRIBUTING.md), [project context](project-context.md)
and [roadmap](roadmap.md).
