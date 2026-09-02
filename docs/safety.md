# Safety model

Recovery media runs with high privilege around valuable data. Safe behavior is
a product requirement, not merely a user-interface concern.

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

The repository contains no disk, partition, deployment, or boot-repair mutation
implementation. The guarded image-build executor changes only marked staging,
mounted staged-WIM, and explicit output paths; it remains unqualified until it
passes Windows/ADK integration and isolated boot testing. Adding any storage
mutation requires a separate architecture and safety review plus tests for
cancellation and wrong-target prevention.
