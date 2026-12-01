# Documentation alignment audit -- 2026-11-30

## Scope and evidence

Reviewed the 125 Markdown files tracked at main commit
`72428600ca9e0d469bf448083614348e58d82276`: 53 current/mixed guides, 10 accepted
architecture decisions and 62 dated release/qualification/design records.
The inventory below records disposition for every starting file. This report
and the Builder 1.2.4 guide are new documents, not part of that starting count.

Current contracts were cross-checked against the Builder/version modules,
release updater/manifest allowlist, data-root initializer, installer and ADK
setup, build/profile/output code, TUI command dispatch and VHDX capture code.
Local links, text policy and PowerShell syntax are checked by repository tools.
Historical hardware/boot results are preserved as reported, not independently
retested or promoted to a newer release. External pages are not exhaustively
link-checked by this audit.

## Findings and changes

| Area | Alignment |
| --- | --- |
| Current versions | Builder 1.2.4 and Scout 1.2.1.2 have independent tags/version sources; next numbers are not consumed by documentation work. |
| Shipped versus planned | MSI/setup, verified script delivery and guarded Capture/Deployment execution are implemented; Prime GUI, Ranger and console-free Builder startup remain future work. |
| Live script result | First 1.2.1.2 activation passed: 164 files, selected root, preserved canaries and protected ACLs verified. Previous is null; installed baseline remains available. |
| Limits | Second downloaded-set rollback, adversarial/concurrent/interrupted activation, live network cutoff and fresh applied-set media builds are not newly qualified. |
| Broken candidates | Local Builder 1.2.3 installers removed; no public Builder 1.2.3 existed. Scout 1.2.1.1 is unpublished and its public asset returns 404. |
| ADK | Current pin is 10.1.26100.9457. Setup downloads/verifies bootstrappers and presents licenses before installation; mismatched installed versions require explicit replacement consent. |
| Processes and trust | BuilderRoot and ScriptSetRoot are separate; inspection/builds are unelevated. Protected activation never executes downloaded scripts as administrator. The broker remains ten fixed DISM operations. |
| Outputs | Versioned WIM plus its sidecars; optional ISO with hash returned in the result, not automatic ISO sidecars. Installer/script names use their own product versions. |
| Personal lab | Home-server, Ventoy and media-file retention/moving instructions apply only to the owner's testing setup. Operators choose destinations; no runtime delivery enforcement was found. Script-store fallback retention and Ventoy boot-media protection remain separate product features. |
| Interaction | Updated stale simulation-only claims for Capture/Deployment. Boot Repair uses discovered Windows/EFI choices; some Deployment/Layout target fields remain manual and are recorded as a usability gap. |
| Confirmation | Service/API exact challenges remain enforced; Capture/Restore TUI uses one bound review/Y and internal challenges rather than typed UUID phrases. |
| History | Old media/checkpoint results keep exact dates and hashes. Current summaries link to them without claiming a new 1.2 ISO or retroactively completing missing evidence. |
| Decisions | ADR 0001 points to the current ADK pin and ADR 0004 to the current module name; accepted architectural boundaries remain intact. |
| Tests | Windows qualification used Pester 6.1.0; CI uses its workflow's 5.5--5.x range. A particular personal host is not a product/developer requirement. |

## Current release receipts

- [Builder 1.2.4](../releases/builder-v1.2.4.md): clean main tag, verified MSI/setup
  and GitHub digests. An update query from 1.1.7 finds the official 1.2.4 setup.
- [Builder/script qualification](builder-script-roots.md): accepted local candidate
  installation and first downloaded-set activation; explicit remaining cases.
- [Roadmap](../roadmap.md): current priorities, personal-lab scope and future
  console-free startup. This audit changes documentation only.

## Starting-file inventory

Validation for this documentation branch: repository policy/local links and
PowerShell syntax passed. All 1,298 Windows PowerShell 5.1/Pester 6.1.0 tests
passed across 95 files in four independent process groups, with no failures or
failed containers. Remote CI is reported by the PR checks for its exact commit.
No runtime, installer or build implementation files are changed by this audit.

| File | Disposition |
| --- | --- |
| [.github/pull_request_template.md](../../.github/pull_request_template.md) | Scope/status checked; retained |
| [AGENTS.md](../../AGENTS.md) | Current guidance/status aligned; original dated evidence preserved |
| [CHANGELOG.md](../../CHANGELOG.md) | Current guidance/status aligned; original dated evidence preserved |
| [CLAUDE.md](../../CLAUDE.md) | Scope/status checked; retained |
| [CONTRIBUTING.md](../../CONTRIBUTING.md) | Scope/status checked; retained |
| [README.md](../../README.md) | Current guidance/status aligned; original dated evidence preserved |
| [SECURITY.md](../../SECURITY.md) | Scope/status checked; retained |
| [broker/README.md](../../broker/README.md) | Scope/status checked; retained |
| [broker/VM/README.md](../../broker/VM/README.md) | Scope/status checked; retained |
| [build/README.md](../../build/README.md) | Current guidance/status aligned; original dated evidence preserved |
| [docs/FORMAT-PROVENANCE.md](../../docs/FORMAT-PROVENANCE.md) | Scope/status checked; retained |
| [docs/adk-prerequisite-setup.md](../../docs/adk-prerequisite-setup.md) | Current guidance/status aligned; original dated evidence preserved |
| [docs/architecture.md](../../docs/architecture.md) | Current guidance/status aligned; original dated evidence preserved |
| [docs/boot-repair-planning.md](../../docs/boot-repair-planning.md) | Current guidance/status aligned; original dated evidence preserved |
| [docs/build.md](../../docs/build.md) | Current guidance/status aligned; original dated evidence preserved |
| [docs/capture-planning.md](../../docs/capture-planning.md) | Current guidance/status aligned; original dated evidence preserved |
| [docs/capture-priority.md](../../docs/capture-priority.md) | Scope/status checked; retained |
| [docs/capture-progress.md](../../docs/capture-progress.md) | Scope/status checked; retained |
| [docs/command-surface.md](../../docs/command-surface.md) | Current guidance/status aligned; original dated evidence preserved |
| [docs/decisions/0001-supported-winpe-build-profile.md](../../docs/decisions/0001-supported-winpe-build-profile.md) | Current guidance/status aligned; original dated evidence preserved |
| [docs/decisions/0002-imaging-provider-architecture.md](../../docs/decisions/0002-imaging-provider-architecture.md) | Accepted boundary reviewed; retained |
| [docs/decisions/0003-canonical-runtime-tree.md](../../docs/decisions/0003-canonical-runtime-tree.md) | Accepted boundary reviewed; retained |
| [docs/decisions/0004-build-planning-and-publication.md](../../docs/decisions/0004-build-planning-and-publication.md) | Current guidance/status aligned; original dated evidence preserved |
| [docs/decisions/0005-image-repository-catalog.md](../../docs/decisions/0005-image-repository-catalog.md) | Accepted boundary reviewed; retained |
| [docs/decisions/0006-repository-lifecycle.md](../../docs/decisions/0006-repository-lifecycle.md) | Accepted boundary reviewed; retained |
| [docs/decisions/0007-layout-mutation-provider.md](../../docs/decisions/0007-layout-mutation-provider.md) | Accepted boundary reviewed; retained |
| [docs/decisions/0008-launcher-and-qualification-boundaries.md](../../docs/decisions/0008-launcher-and-qualification-boundaries.md) | Accepted boundary reviewed; retained |
| [docs/decisions/0009-network-time-and-runtime-driver-recovery.md](../../docs/decisions/0009-network-time-and-runtime-driver-recovery.md) | Accepted boundary reviewed; retained |
| [docs/decisions/0010-restore-target-preparation.md](../../docs/decisions/0010-restore-target-preparation.md) | Accepted boundary reviewed; retained |
| [docs/deployment-planning.md](../../docs/deployment-planning.md) | Current guidance/status aligned; original dated evidence preserved |
| [docs/disk-wipe.md](../../docs/disk-wipe.md) | Scope/status checked; retained |
| [docs/evidence-storage.md](../../docs/evidence-storage.md) | Scope/status checked; retained |
| [docs/external-driver-search.md](../../docs/external-driver-search.md) | Scope/status checked; retained |
| [docs/generated-output.md](../../docs/generated-output.md) | Current guidance/status aligned; original dated evidence preserved |
| [docs/gpt-layout-inspection.md](../../docs/gpt-layout-inspection.md) | Scope/status checked; retained |
| [docs/image-repositories.md](../../docs/image-repositories.md) | Current guidance/status aligned; original dated evidence preserved |
| [docs/initial-scaffold-plan.md](../../docs/initial-scaffold-plan.md) | Historical checkpoint retained with its original scope |
| [docs/layout-planning.md](../../docs/layout-planning.md) | Scope/status checked; retained |
| [docs/machine-capture-preparation.md](../../docs/machine-capture-preparation.md) | Scope/status checked; retained |
| [docs/machine-recovery.md](../../docs/machine-recovery.md) | Scope/status checked; retained |
| [docs/macrium-reflect-image.md](../../docs/macrium-reflect-image.md) | Scope/status checked; retained |
| [docs/operation-confirmation.md](../../docs/operation-confirmation.md) | Current guidance/status aligned; original dated evidence preserved |
| [docs/operation-contracts.md](../../docs/operation-contracts.md) | Scope/status checked; retained |
| [docs/operation-journals.md](../../docs/operation-journals.md) | Scope/status checked; retained |
| [docs/portable-chromium.md](../../docs/portable-chromium.md) | Scope/status checked; retained |
| [docs/project-context.md](../../docs/project-context.md) | Current guidance/status aligned; original dated evidence preserved |
| [docs/qualification/2026-09-03-windows-adk-build.md](../../docs/qualification/2026-09-03-windows-adk-build.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-09-04-capture-vhd-integration.md](../../docs/qualification/2026-09-04-capture-vhd-integration.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-09-04-capture-workflow-rebuild-attempt.md](../../docs/qualification/2026-09-04-capture-workflow-rebuild-attempt.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-09-04-layout-vhd-integration.md](../../docs/qualification/2026-09-04-layout-vhd-integration.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-09-05-discovery-only-laptop.md](../../docs/qualification/2026-09-05-discovery-only-laptop.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-09-05-phase1-rebuild.md](../../docs/qualification/2026-09-05-phase1-rebuild.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-09-06-field-qualification-candidate.md](../../docs/qualification/2026-09-06-field-qualification-candidate.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-09-06-physical-discovery.md](../../docs/qualification/2026-09-06-physical-discovery.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-09-06-post-field-correction-rebuild.md](../../docs/qualification/2026-09-06-post-field-correction-rebuild.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-09-07-field-qualification-findings.md](../../docs/qualification/2026-09-07-field-qualification-findings.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-09-07-interactive-fixes-candidate.md](../../docs/qualification/2026-09-07-interactive-fixes-candidate.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-09-13-network-time-driver-recovery-findings.md](../../docs/qualification/2026-09-13-network-time-driver-recovery-findings.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-09-14-isusable-offline-nic-correction.md](../../docs/qualification/2026-09-14-isusable-offline-nic-correction.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-09-28-inline-iso-build.md](../../docs/qualification/2026-09-28-inline-iso-build.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-09-28-vm-broker-analytics.md](../../docs/qualification/2026-09-28-vm-broker-analytics.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-10-05-capture-tui-vm.md](../../docs/qualification/2026-10-05-capture-tui-vm.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-10-06-capture-publish-tui-vm.md](../../docs/qualification/2026-10-06-capture-publish-tui-vm.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-10-06-deployment-tui-vm.md](../../docs/qualification/2026-10-06-deployment-tui-vm.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-10-10-capture-space.md](../../docs/qualification/2026-10-10-capture-space.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-10-10-repository-search.md](../../docs/qualification/2026-10-10-repository-search.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-10-10-time-capture-identity.md](../../docs/qualification/2026-10-10-time-capture-identity.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-10-10-windows-selection.md](../../docs/qualification/2026-10-10-windows-selection.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-10-11-capture-ready.md](../../docs/qualification/2026-10-11-capture-ready.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-10-11-capture-simple.md](../../docs/qualification/2026-10-11-capture-simple.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-10-11-physical-capture.md](../../docs/qualification/2026-10-11-physical-capture.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-10-12-capture-restore.md](../../docs/qualification/2026-10-12-capture-restore.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-10-20-restore-overwrite-vm.md](../../docs/qualification/2026-10-20-restore-overwrite-vm.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-10-20-vm-capture-restore-rehearsal.md](../../docs/qualification/2026-10-20-vm-capture-restore-rehearsal.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-10-30-chromium-graphics-investigation.md](../../docs/qualification/2026-10-30-chromium-graphics-investigation.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-10-30-portable-chromium.md](../../docs/qualification/2026-10-30-portable-chromium.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-11-02-chromium-first-chance-trace.md](../../docs/qualification/2026-11-02-chromium-first-chance-trace.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-11-02-chromium-software-compatibility.md](../../docs/qualification/2026-11-02-chromium-software-compatibility.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-11-04-vhdx-capture.md](../../docs/qualification/2026-11-04-vhdx-capture.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-11-24-numeric-repository-restore.md](../../docs/qualification/2026-11-24-numeric-repository-restore.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-11-24-restore-overflow-release.md](../../docs/qualification/2026-11-24-restore-overflow-release.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-11-25-menu-r5.md](../../docs/qualification/2026-11-25-menu-r5.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-11-25-mrimg-filenames.md](../../docs/qualification/2026-11-25-mrimg-filenames.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-11-25-mrimg-preview.md](../../docs/qualification/2026-11-25-mrimg-preview.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-11-25-r2-boot-investigation.md](../../docs/qualification/2026-11-25-r2-boot-investigation.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-11-25-raw-disk-release.md](../../docs/qualification/2026-11-25-raw-disk-release.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-11-25-release-1.1.0.md](../../docs/qualification/2026-11-25-release-1.1.0.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-11-25-restore-usability-release.md](../../docs/qualification/2026-11-25-restore-usability-release.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-11-25-status-menu-r4.md](../../docs/qualification/2026-11-25-status-menu-r4.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-11-26-evac-scout-vm-boot.md](../../docs/qualification/2026-11-26-evac-scout-vm-boot.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-11-29-offline-vhdx-capture.md](../../docs/qualification/2026-11-29-offline-vhdx-capture.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-11-29-operator-status.md](../../docs/qualification/2026-11-29-operator-status.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-11-29-scout-1.1.1.md](../../docs/qualification/2026-11-29-scout-1.1.1.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-11-30-evidence-folder-layout.md](../../docs/qualification/2026-11-30-evidence-folder-layout.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-11-30-scout-1.1.2.md](../../docs/qualification/2026-11-30-scout-1.1.2.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/2026-11-30-vhdx-capture-records.md](../../docs/qualification/2026-11-30-vhdx-capture-records.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/builder-script-roots.md](../../docs/qualification/builder-script-roots.md) | Current guidance/status aligned; original dated evidence preserved |
| [docs/qualification/phase1-implementation-inventory.md](../../docs/qualification/phase1-implementation-inventory.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/phase1-laptop-runbook.md](../../docs/qualification/phase1-laptop-runbook.md) | Historical checkpoint retained with its original scope |
| [docs/qualification/phase1-open-source-survey.md](../../docs/qualification/phase1-open-source-survey.md) | Historical checkpoint retained with its original scope |
| [docs/rebrand/BROKER-MIGRATION.md](../../docs/rebrand/BROKER-MIGRATION.md) | Scope/status checked; retained |
| [docs/rebrand/PROGRESS.md](../../docs/rebrand/PROGRESS.md) | Current guidance/status aligned; original dated evidence preserved |
| [docs/releases/builder-v1.1.0.md](../../docs/releases/builder-v1.1.0.md) | Historical checkpoint retained with its original scope |
| [docs/releases/builder-v1.1.3.md](../../docs/releases/builder-v1.1.3.md) | Historical checkpoint retained with its original scope |
| [docs/releases/builder-v1.1.4.md](../../docs/releases/builder-v1.1.4.md) | Historical checkpoint retained with its original scope |
| [docs/releases/builder-v1.1.5.md](../../docs/releases/builder-v1.1.5.md) | Historical checkpoint retained with its original scope |
| [docs/releases/builder-v1.1.6.md](../../docs/releases/builder-v1.1.6.md) | Historical checkpoint retained with its original scope |
| [docs/releases/builder-v1.1.7.md](../../docs/releases/builder-v1.1.7.md) | Historical checkpoint retained with its original scope |
| [docs/releases/v1.0.0.md](../../docs/releases/v1.0.0.md) | Historical checkpoint retained with its original scope |
| [docs/releases/v1.1.0.md](../../docs/releases/v1.1.0.md) | Historical checkpoint retained with its original scope |
| [docs/roadmap.md](../../docs/roadmap.md) | Current guidance/status aligned; original dated evidence preserved |
| [docs/safety.md](../../docs/safety.md) | Current guidance/status aligned; original dated evidence preserved |
| [docs/testing-and-qualification.md](../../docs/testing-and-qualification.md) | Current guidance/status aligned; original dated evidence preserved |
| [docs/time-correctness.md](../../docs/time-correctness.md) | Scope/status checked; retained |
| [docs/tui-interaction-model.md](../../docs/tui-interaction-model.md) | Current guidance/status aligned; original dated evidence preserved |
| [docs/unified-setup.md](../../docs/unified-setup.md) | Current guidance/status aligned; original dated evidence preserved |
| [docs/vhdx-capture.md](../../docs/vhdx-capture.md) | Current guidance/status aligned; original dated evidence preserved |
| [docs/volume-restore.md](../../docs/volume-restore.md) | Scope/status checked; retained |
| [docs/wlan-support.md](../../docs/wlan-support.md) | Scope/status checked; retained |
| [plugins/README.md](../../plugins/README.md) | Scope/status checked; retained |
| [src/Browser/Compatibility/README.md](../../src/Browser/Compatibility/README.md) | Scope/status checked; retained |
| [tests/README.md](../../tests/README.md) | Current guidance/status aligned; original dated evidence preserved |
| [tests/integration/README.md](../../tests/integration/README.md) | Scope/status checked; retained |
| [tests/qualification/README.md](../../tests/qualification/README.md) | Current guidance/status aligned; original dated evidence preserved |
| [tools/VhdxDiagnostics/README.md](../../tools/VhdxDiagnostics/README.md) | Scope/status checked; retained |
