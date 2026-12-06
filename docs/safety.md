# Safety model

Standalone [Wipe Disk](disk-wipe.md) is a WinPE-only quick partition clear.
It requires numbered explicit disk selection, a complete partition review and
one content-bound confirmation. Fresh inventory and native hardware/state
checks precede clearing; RAW/no-partition verification follows a rescan.
USB/recovery media, boot/system/protected disks and uncertain states are refused.
It does not zero every sector or perform secure erasure.

Missing-EFI preparation never clears a disk or formats an existing EFI partition.
It is restricted to a selected safe GPT disk, a selected empty NTFS Windows
partition and an image repository on another disk. A free 260 MiB extent is used
first; any necessary Windows shrink is reviewed and checked against native
supported size and restore capacity. All original partition geometry is rebound
before execution, and the new partition GUID/extent is checked before format.
Partial failures are journaled and stop; no automatic retry/rollback changes
other partitions.

Restore verification reuse is confined to one explicitly identified in-process
attempt. A held read-only file handle blocks ordinary writes/deletion and fresh
Windows handle identity checks bind the pathname to the verified file. Small
metadata documents and physical target identities are still revalidated; source
inspection is refreshed before an approved erase. Unknown/expired attempt IDs,
unavailable file identity or lost custody require full hashing. File dates and
persisted verification status never authorize skipping the attempt's first hash.
The handle is disposed on cancellation, failure and success. DISM integrity
checks and post-restore verification remain required.

[Whole-disk VHDX capture](vhdx-capture.md) requires explicit source disks and a
different destination disk/partition. One review/Y covers temporary source
read-only/offline flags, new images, read-only verification attachment, flag
restoration and publication. Unknown encryption, unsupported backing and changed
identities fail closed. Verification/restoration failure retains staging and
blocks publication. No source partition/filesystem writes or overwrite are planned.
For WMI-omitted NTFS WinRE/active boot partitions, capture requires a freshly
identity-bound plain NTFS boot-header check. Known encrypted/suspended,
failed/unknown assessments and ordinary data volumes cannot use this exception.
The active TUI mode, UsedSpaceOffline, locks the bound source volumes, obtains
a fresh NTFS allocation map, checks its reviewed digest and takes the selected
disk offline before releasing locks. It does not request the read-only disk
attribute. Other retained engine/API modes have separate state requirements
and are not menu choices. A changed map aborts capture and triggers restoration. Only free clusters inside validated NTFS areas may be omitted.
Disk and NTFS boundary regions are preserved. Verification checks both the
preserved bytes and zero reads from omitted ranges before publication.

Full-machine source assessment is exposed through `machine.capture.assess`, a
read-only source blueprint with explicit stable disk/Windows-partition selection.
All partitions remain visible, including unsupported data/OEM content; unknown
encryption/access/identity/geometry blocks the initial source scope. Its
`AuthorizesMutation`, `ExecutionSupported`, `ReadyForCapture` and `BootQualified`
flags are always false. It cannot serve as a backup, operation plan or execution
approval. Future multi-partition capture/recovery must retain complete mutation
review, one affirmative confirmation, verified publication and fresh identity
checks. See [full-machine recovery](machine-recovery.md).

`storage.gpt-layout` adds a separate read-only metadata query. Only an explicitly
selected stable disk identity can resolve to the private native device number;
native disk/partition GUIDs and geometry must match discovery before and after
the query. No write access, mount, unlock or mutating control code is exposed.
The result is Windows-reported metadata with `AuthorizesMutation=false` and
`ContentVerified=false`, never a backup or execution approval. Native disposable
VM qualification is pending; see [GPT inspection](gpt-layout-inspection.md).

`machine.capture.prepare` composes fresh protected source discovery, native GPT
metadata and exact repository UUID/path/disk/partition binding. It requires a
different discovered destination disk, known healthy writable NTFS/unencrypted
state, aggregate estimated capacity and stable marker contents. Source geometry,
native partition numbering and repository bindings are rechecked after native
inspection. Its detached preparation record creates no staging, grants no
mutation authority and cannot substitute for an operation plan or confirmation.
See [preparation](machine-capture-preparation.md).

Recovery media runs with high privilege around valuable data. Safe behavior is
a product requirement, not merely a user-interface concern.

Storage inventory separates whether an object can be addressed from whether it
is protected. `AddressableForMutation` means only that identity, size and online
state are sufficient to name the object. `ProtectedReasons` records independent
policy facts such as `InternalDisk`, `ContainsDetectedWindowsInstallation`,
`BootCritical`, `ContainsRecoveryEnvironment`, `BitLockerEncrypted`, reserved
partition role, or technician protection. The legacy
`IsEligibleForGuardedMutation` summary remains for compatibility, is never
authorization, and is not consumed by execution modules. Every mutation still
requires role-compatible targets, stable parent/child identity,
operation-specific validation and immediate pre-mutation revalidation.
Materially destructive mutations additionally require a bound exact-confirmation
challenge immediately before execution.

GPT partition GUIDs remain native stable identities. MBR partitions without a
GUID receive a deterministic SHA-256-derived correlation identity bound to the
parent disk stable ID, partition number, starting offset, size and MBR type. It
is explicitly labeled `DerivedMbrPartition` with `IdentityIsNative=false` and
must never be represented as a native provider identity. Disk number and drive
letter remain display/association data only.

Structural partition roles are explicit. A Microsoft Reserved partition has
`VolumeSemanticState=NotApplicable`; absence of filesystem or volume health is
normal and does not create a false health warning. EFI, Windows Recovery, and
recognized OEM/reserved roles are protected and reported independently from
their observable volume state.

## Non-negotiable rules

- Discovery is read-only and displays stable identifiers and relevant metadata.
- No command silently chooses Disk 0, the first enumerated device, a particular
  drive letter or label, or a disk based on where an image was found.
- Source and target selection are independent and explicit.
- Every future destructive action must present an operation summary identifying
  the target and effects, then require affirmative confirmation.
- A failure or ambiguous identity stops execution rather than selecting a
  fallback target.
- Unit tests mock all disk, partition, boot, and image mutation commands. Real
  mutation tests run only against marked disposable media or isolated VMs.
- Logs redact credentials, tokens, recovery keys, and sensitive user data.
- There is no universal `--force` bypass. Risk-tiered confirmation ranges from
  none for read-only work to a deliberate phrase such as `ERASE` for a reviewed
  disk-destructive plan. Stable target identity is revalidated immediately
  before the first destructive command.

Shared confirmation challenges fingerprint the complete displayed plan and
repeat its operation identity, provider, warnings, and every mutation target.
Validation requires the same plan ID, an unchanged fingerprint, and an exact,
case-sensitive phrase. Confirmation never substitutes for immediate target
revalidation and does not itself invoke an operation.

## Runtime operation rules

Capture source records use stable disk, partition, and volume identities plus a
current access path; a drive letter is never durable identity. A capture cannot
write to its source volume. A different partition on the same physical disk is
allowed only with a strong warning; another physical disk is preferred.

BitLocker is a separate read-only Storage assessment. Discovery reports
`NotEncrypted`, `EncryptedUnlocked`, `EncryptedLocked`,
`ProtectionSuspended`, `Unknown`, `AssessmentFailed`, or `Unsupported` without
unlocking, suspending, decrypting, changing protectors, or recording secrets. A
locked installation is reported as inaccessible/unknown, not as a broken
Windows installation. Reading encrypted content requires an unlocked volume.
An approved bare-metal plan may erase a locked target only
when it explicitly states that encrypted contents will be destroyed. Recovery
secrets are never persisted, serialized, or logged.

Mutations use immutable plans and checkpoint journals. Journal snapshots bind
the full plan fingerprint and enforce consecutive mutation transitions. Their
closed fields exclude plan parameters and arbitrary messages, reducing the risk
of persisting secrets. Immutable on-disk snapshots form a linear predecessor
chain and are never overwritten. A journal does not imply resumability: capture
is restart-only initially, interrupted deployment needs target reinspection,
and unattended work stops unless an exact continuation path has been designed
and qualified. DISM is not force-killed for ordinary cancellation.

Unattended activation is explicit and fails closed on hardware, image,
repository, target, or boot-source ambiguity. Profiles do not activate merely
by being present. Guarded activation should bind to the physical boot device
when it can be verified; `Unknown` confidence falls back to the TUI. Persistent
per-machine/profile state prevents failure retry loops and redeployment after
success.

Startup may initialize hardware and DHCP. It does not mount SMB, authenticate,
unlock a vault, probe the Internet, check for updates, or send telemetry.
Plugins are manifest-driven and never executed merely because a script exists.
Trusting a technician plugin binds the exact version and content hash.

Runtime driver loading uses a content-bound plan without destructive-style
technician confirmation. Only top-level
INF files in an explicit directory, or one explicit INF, are hashed into the
plan. Optional hardware-ID matching is advisory and recorded. Exact confirmation
is accepted from legacy API callers but is not required by the TUI; immediate
path/hash revalidation is always required before `drvload`. Recursive
media scanning, package downloads, and automatic loading are prohibited. The
separate `network.recover` command can then perform runtime PnP/network/DHCP
initialization, functional device verification, and bounded DNS/connectivity
tests. Time confidence is upgraded only if external connectivity and DNS are
both established and synchronization itself succeeds.

Repository browsing probes only `EvacImages/repository.json` beneath
explicit roots and enumerates only immediate Image Set directories. It does not
recursively crawl volumes, hash WIMs, or inspect user content. `.staging` and
`.trash` are excluded, and a commit-marker repository never exposes an Image
Set without `COMMITTED`. Catalog creation performs no repository mutation.

Repository publication, trash, and restoration are separate high-impact
commands. Planning
binds the repository UUID, permanent ImageSetId, publication mode, and exact
paths. Execution requires the displayed plan ID and immediately revalidates the
repository and selected Image Set. Publication calculates actual staged hashes
and refuses content drift or a UUID already present in either the repository or
trash. Marker-mode copy failures remain uncommitted and undiscoverable for
technician inspection. Trash and restoration are exact atomic moves beneath the
same repository; there is no permanent-delete implementation.

Offline deployment planning accepts only an available generalized Image Set
and one explicit image index. It binds recorded image integrity to stable
repository disk/partition and target disk/partition identities. Disk numbers
and drive letters are never durable identities. A semantic layout snapshot must
bind both target partitions to the selected GPT/UEFI disk. The repository
partition cannot be a target, existing Windows replacement requires a separate
acknowledgement, and the plan formats or repartitions nothing. Its effects are
image application to an existing Windows partition and UEFI boot-file creation
on an existing system partition. The executor requires both the plan identity
and `DEPLOY <TargetDiskStableId>`, then immediately revalidates every bound
identity before mutation.
The fresh execution inventory must also report the target disk, Windows
partition, and EFI partition as explicitly addressable, online, writable, and
not part of the active boot or system environment. Unknown or incorrectly
typed safety state fails closed. The partition roles are rechecked before DISM
or BCDBoot can run.

Boot repair begins with a bounded, read-only diagnosis of one explicit
GPT/UEFI disk, Windows partition, and system partition. The diagnosis checks
only required offline file presence and fingerprints its identity/path evidence;
it does not parse BCD or claim boot health. A repair plan accepts only
`Repairable` evidence, declares one UEFI boot-file mutation, and formats or
repartitions nothing. An existing BCD store requires separate replacement
acknowledgement. The executor requires the plan identity and
`REPAIR BOOT <DiskStableId>`, then repeats identity, evidence, fresh target
safety state, and data/EFI partition-role validation before BCDBoot.

Bare-metal layout planning is non-executing but classified as destructive. It
binds a full current snapshot of one explicit stable disk identity and refuses
unknown safety state, the boot/system disk, read-only media, and offline media
without an override. Only an exact GPT/UEFI EFI/MSR/Windows/optional-WinRE
layout is accepted. Sizes and formats are explicit, unallocated space is shown,
and the plan enumerates every clear, initialize, create, format, and attribute
mutation. The initial executor requires `ERASE <TargetDiskStableId>` and an
exact snapshot match immediately before clearing the disk. It accepts only the
EFI/MSR/Windows subset and rejects WinRE until its required GPT attributes can
be implemented through an accepted provider contract. Because Windows Storage
may create an automatic MSR during GPT initialization, the plan separately
displays a bounded normalization mutation that removes only one returned MSR
and refuses any other post-initialization partition state.

## Image-build safeguards

- A build requires an explicit source WIM and image index. Presence or ordering
  never selects an image automatically. There is no default repository
  `boot.wim`; operator-supplied WIM paths are first-class inputs.
- The reference WIM is hashed when planning and immediately before execution.
  Only a verified staged copy may be mounted or serviced.
- Plans enumerate working, mount, payload, startup, output, provenance, and
  optional-component mutations before confirmation.
- Normal execution requires a matching plan ID and affirmative confirmation.
  Replacing an existing output requires separate explicit permission.
- Work directories carry a plan-specific marker. Recursive cleanup refuses any
  directory without the matching marker.
- Mount failures attempt discard. If discard fails, the work directory is kept
  for manual recovery rather than deleting a potentially active mount.
- Required optional components come from a versioned repository profile and an
  explicit local CAB root. Their hashes and order are recorded. Before package
  installation, DISM metadata must match the planned identity, architecture,
  language, and version. The build never downloads or bundles packages.
- Preflight and post-build verification are read-only. The marked Windows
  integration harness refuses a source inside its disposable work/output root
  and verifies the source hash again after execution.

## Threat boundaries

Future design reviews must cover the build host and supply chain, untrusted
images and drivers, removable media, local disks, network peers, plugin code,
secrets, log export, Secure Boot/signing, and abandoned image mounts. Plugins
are privileged code and require the same review as core modules.

Disk-layout mutation is isolated in a fixed Microsoft Storage provider and may
only receive a disk number after the executor uniquely revalidates the selected
stable identity and complete snapshot. It retains created partition objects for
formatting and does not select by drive letter or enumeration order. Automated
tests mock every native mutation; real execution is restricted to marked
disposable isolated infrastructure. The initial capture workflow can write
only to an explicit repository staging directory, record verified metadata
there, and publish that exact staged set within one reviewed capture approval; it never
selects or changes a disk layout. The initial deployment executor can apply one explicit WIM index
only to an explicitly selected empty Windows root, provision boot files only on
the separately selected EFI root, and write its declared evidence marker. It
rejects targets where existing Windows was detected, revalidates stable target
identity, fresh disk and partition safety state, and required data/EFI roles
immediately before mutation, and remains restricted to disposable integration
infrastructure. The boot-repair executor runs one confirmed
BCDBoot operation only after repeating diagnosis, stable-target, fail-closed
safety-state, and partition-role checks; it does not edit partitions or load
registry hives. Journal persistence changes
only an explicit journal root and never executes a recovery mutation. The
guarded image-build executor changes only marked staging, mounted staged-WIM,
and explicit output paths; it remains unqualified until it
passes Windows/ADK integration and isolated boot testing. Adding any storage
mutation requires a separate architecture and safety review plus tests for
cancellation and wrong-target prevention.

Deployment success requires separate apply, Windows filesystem, offline
registry/OS, boot files/BCD, and boot-critical-driver checks and is named
`OfflineDeploymentVerification: Passed`; it is not a claim that Windows booted.
Boot repair separates bounded diagnosis, immutable BootRepairPlan, approval,
mutation, and structured verification. Artifact presence is not a boot claim.

The Capture page displays one review of the selected Windows source and stable
identities, repository, staging writes (including disk-backed DISM scratch and
diagnostics), verification/checksum/evidence writes, and final publication path.
One affirmative `Y` or `yes` starts the sequence; other input cancels before
capture. No exact phrase needs to be typed by the technician.

Shared services still enforce content-bound challenges, fresh storage identity
validation, immutable plans and checkpoint journals. The TUI uses those service
challenges internally only within the approved capture sequence. Verification,
evidence and publication plans must match the approved capture operation,
ImageSetId, repository and paths. Verification must pass before evidence is
recorded, and evidence must succeed before publication. Failures stop the
sequence and preserve staging without retry. No approval or challenge is saved
in TUI state. DISM uses scratch storage and a persistent native log beneath the
owned staging directory. Capture failures also retain `capture-failure.json`
and show technical details in the result and analytics history.

The Deployment TUI requires an explicit execution-review choice, displays the
exact source and target identities plus every mutation, and requires the
content-bound target phrase immediately before shared-service execution.
Only a prepared empty Windows target is supported; existing-installation
acknowledgement does not authorize clearing or formatting. Cancellation after
execution begins can leave partial changes. Separate read-only structural
verification does not establish that Windows boots.


## Windows volume restore (updated 2026-10-20)

The default Windows volume restore uses an explicitly selected empty prepared
NTFS target and accessible FAT32 EFI partition on the selected GPT disk. Optional
partition replacement formats only the selected Windows partition; optional
whole-disk wipe rebuilds EFI/MSR/Windows through the guarded layout executor.
Neither destructive mode is selected implicitly. Image hashing/native inspection
and expanded-capacity checks precede erase. Target discovery explains exclusions
and never selects a target; repository disks, detected Ventoy boot media and
unsafe or unknown-state disks are excluded from overwrite candidates.

One review names the target, every partition affected, the replacement layout
when applicable, image checksum and retained diagnostics. One affirmative Y
approves the displayed preparation and restore sequence. Content-bound service
challenges remain internal and source/target identities are freshly revalidated
before apply and later boot/evidence writes. Access-path assignment is checked
separately. Failure after erase explicitly reports the changed disk and directs
inspection before retry. Inherited evidence is preserved rather than trusted or
deleted. See [ADR 0010](decisions/0010-restore-target-preparation.md) and the
[restore contract](volume-restore.md).

The [October 20 VM result](qualification/2026-10-20-restore-overwrite-vm.md)
qualifies bounded native integration with synthetic WinPE content only. Genuine
restored Windows boot and physical overwrite qualification remain outstanding.


Mounted EFI read-only assessment: WinPE can omit the partition IsReadOnly value
for a mounted FAT32 EFI volume. Storage then reads GetVolumeInformationW flags
through the native volume GUID path; FILE_READ_ONLY_VOLUME supplies the boolean.
Missing or failed native results remain unknown and block Restore. Disk-level
read-only checks are independent. Discovery performs no test writes.
Reference: https://learn.microsoft.com/en-us/windows/win32/api/fileapi/nf-fileapi-getvolumeinformationw

## Portable browser

Browser package integrity is checked before launch. The action starts blank,
uses an isolated temporary WinPE profile and preserves sandbox/TLS validation.
Navigation and downloads are user-controlled and can write files; the browser
is not a read-only storage inspection tool. No installed user profile is reused
and no URLs or browser contents are copied into platform analytics. Cleanup
failure is reported; temporary state can remain until the recovery runtime exits.
No Windows DLLs or proprietary browser dependencies are bundled. The optional
GPL-3.0-or-later PDH adapter is an independent unavailable-capability implementation,
not a Microsoft DLL: it never reports successful performance-counter readings
and remains inside the browser package. Its exact binary, source, notice and
Chromium DLL are pinned. Software mode preserves renderer/GPU sandboxing and
TLS validation; the qualification record separately reports sandbox features
that are disabled in the browser package's defaults. See
[package licensing and qualification](portable-chromium.md).

## Builder script roots

The 1.2.6 release's installed launcher runs as its caller and requests no
elevation. It starts only inbox Windows PowerShell with its own sibling Builder
entry point, accepts no alternate-script arguments and shows no startup console.
The existing explicit setup/update consent paths retain their responsibilities.
Failure diagnostics go to user-local logs; they are not script-store state.

Payload inspection and image builds run outside the Builder window in separate
ordinary-user processes. The selected payload root does not select browser,
wireless, work or output folders. Release activation is an explicit Apply/Later decision. The elevated shell
worker verifies files into protected ProgramData storage, without executing
downloaded scripts. Unsafe ACLs/owners or redirected paths prevent loading;
existing writable data-child permissions are preserved during migration. The elevation broker runs only its fixed operations, never
build scripts. See [build design](build.md).

## VHDX-to-disk restore candidate

The [initial restore](vhdx-restore.md) rejects mismatched capacity/sectors, image
storage, boot/recovery media, removable targets and unknown or changing identity.
A complete source file hash is verified under attempt-local read-only custody
before the target goes offline. The raw handle is checked again before writes;
complete logical read-back includes sparse zeros. Partial failure/cancellation
retains a report and an offline destination, without automatic rollback/resume.
This feature remains unqualified for physical use until marked WinPE write and
Windows boot testing pass. Host-side qualification privileges must stay separate
from runtime restoration and the Builder's unchanged fixed DISM broker.

## Optional WinRE source preparation

The Wi-Fi source helper accepts no caller paths or commands and is never
executed from checkout or downloaded scripts. The existing admin-enrolled broker starts only the pinned protected MSI executable. It validates local registered recovery source and
protected output ownership/ACLs, pins paths, and refuses reparse/hard-link
redirection or untrusted writers. It never repairs host ACLs or recovery
settings. Build servicing changes only a disposable image copy, including its
fixed original shell/startnet files. No profiles or credentials are exported.
See [Wi-Fi support](wlan-support.md) for exact boundaries and verification gaps.
