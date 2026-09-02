# Build layer

Windows-only image assembly belongs here. The current build surface includes a
read-only plan, a guarded staged-WIM executor, read-only preflight and artifact
verification scripts, and an opt-in integration harness. Every entry requires
an explicit user-supplied source or output path; no repository `boot.wim` is
selected automatically. See [`docs/build.md`](../docs/build.md).
