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

## Threat boundaries

Future design reviews must cover the build host and supply chain, untrusted
images and drivers, removable media, local disks, network peers, plugin code,
secrets, log export, Secure Boot/signing, and abandoned image mounts. Plugins
are privileged code and require the same review as core modules.

The scaffold contains no destructive implementation. Adding one requires an
architecture and safety review plus tests for cancellation and wrong-target
prevention.
