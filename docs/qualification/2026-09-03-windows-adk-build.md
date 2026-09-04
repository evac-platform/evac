# Windows/ADK build qualification — 2026-09-03

## Scope

This record captures the first successful Level 2 Windows/ADK integration run
and the subsequent physical Ventoy boot/runtime result for the exact output.
It does not establish representative hardware compatibility.

## Environment and inputs

- Host: Windows 11 Pro for Workstations, running as a QEMU virtual machine
- Build shell: elevated Windows PowerShell 5.1.26100.9168
- DISM: Windows 10.0.26100 servicing stack
- ADK and WinPE add-on: 10.1.26100.2454
- Profile: `winpe-recovery-amd64-26100` version 1.0.0
- Architecture and language: AMD64, `en-US`
- Source image: ADK `amd64\en-us\winpe.wim`, index 1,
  `Microsoft Windows PE (amd64)` version 10.0.26100.1
- Source SHA-256:
  `fbcbdb1c6651ab3a69384e9d4f95f2c02321318603849453b252e21e827c8197`
- Repository Git identity recorded by provenance:
  `45407faaa17882485bc60893dcce6df40879a133`
- The source tree contained the qualification fixes under test; runtime payload
  file hashes in provenance identify the exact injected content.

## Result

The marked integration harness completed successfully with plan ID
`65416a81-799b-448f-9a3e-397e4743c079`.

- all six mandatory neutral PowerShell components and their six `en-US`
  language packages were validated and serviced in profile order;
- mounted-image package state and required offline runtime files passed the
  executor's pre-commit checks;
- the immutable source hash was unchanged after execution;
- the marked work directory was removed after successful unmount and commit;
- the generated WIM, checksum sidecar, and schema 1.3 provenance were written;
  and
- the harness's elevated post-build artifact verifier returned `IsValid=true`.

Output WIM SHA-256:
`b71ea11b25752039c8871efc79c198e7362de68057722ff52a79170af7643278`

The generated Microsoft-derived test artifact and machine-readable integration
result remain outside the repository under the disposable local integration
root. They must not be committed or published.

## Remaining qualification

At `2026-09-04T10:01:00.3403824Z`, this exact WIM booted through Ventoy on
physical hardware. The startup path completed bootstrap and retained its
platform context. Windows PowerShell 5.1.26100.1 then ran the embedded
qualification with `IsWinPE=true` and `Passed=true`.

All 20 checks passed:

- the WinPE MiniNT marker and PowerShell runtime;
- `Get-Disk`, `Get-Partition`, `Get-Volume`, and `Get-WindowsImage`;
- `Get-WmiObject`, `Get-CimInstance`, and live WMI/CIM queries;
- Storage 2.0.0.0 and DISM 3.0; and
- all eight tested Recovery Platform module imports.

The qualification was run with an explicit platform root because the candidate
predated the fix that resolves `$PSScriptRoot` after parameter binding. That
workaround does not change the code or checks under qualification.

A disposable UEFI VM run remains desirable for reproducibility. Broader
physical testing remains necessary before claiming representative hardware,
storage, network, or Ventoy compatibility.
