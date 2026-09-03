# ADR 0003: Canonical runtime tree and dependency direction

- Status: Accepted
- Date: 2026-09-03

## Decision

`src/` is the single runtime source tree. The former top-level `modules/`
implementations are moved, not copied. Build code remains top-level. Runtime
dependencies flow from presentation through commands and services to providers.
Bootstrap imports explicit module manifests without `-Global` and returns a
versioned `PlatformContext` for the launcher handoff.

## Consequences

Build planning and mounted-payload validation use `src/`. Tests import the same
files that are copied into a WIM. Compatibility build APIs currently remaining
in ImageManagement are documented debt, not a second source tree. A TUI or CLI
must be added above a shared command layer rather than calling native tools.
