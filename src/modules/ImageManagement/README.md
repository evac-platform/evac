# Image discovery and management

The initial implementation is
`modules/ImageManagement/Recovery.ImageManagement.psm1`. It validates and
hashes an explicitly supplied WIM, normalizes image-index metadata through the
native DISM PowerShell provider when available, and creates declarative,
non-mutating build plans. No fixed source directory, drive letter, or volume
label is assumed.

`build/New-RecoveryBuildPlan.ps1` is the thin command-line entry point. It
requires an explicit source WIM and image index. Plans preserve the source,
describe every future mutation, require confirmation, and include ISO output
only when explicitly requested.

`build/Recovery.ImageBuild.psm1` and `build/Invoke-RecoveryBuild.ps1` implement
the guarded Windows-only executor. The executor services only a verified staged
copy, generates startup with `%SystemDrive%`, writes provenance, and uses
plan-marker-gated cleanup. It is not considered qualified until Windows/ADK and
isolated boot tests pass.
