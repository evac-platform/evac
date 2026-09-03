# ADR 0005: Image repository marker and disposable catalog

- Status: Accepted
- Date: 2026-09-03

## Context

Image Sets must remain the source of truth while discovery stays fast and safe
on attached storage. Recursive scans and eager WIM hashing would be expensive,
could expose unrelated content, and would make a cached catalog authoritative.
Publication also needs an unambiguous boundary so partially written images are
never presented as usable.

## Decision

The repository marker is `RecoveryImages/repository.json`. Discovery accepts
explicit roots and probes only that location. Image Sets are immediate,
UUID-named children of `RecoveryImages/`; `.staging` and `.trash` are reserved
and excluded from normal catalogs.

Repositories declare `AtomicRename` or `CommitMarker` publication. Atomic mode
uses presence at the final UUID path as the publication boundary. Marker mode
requires `COMMITTED`; an unmarked directory is invisible to normal catalog
discovery. Catalogs are disposable projections with explicit health states.
Browsing validates structure, identities, paths, declared sizes, recorded
checksums, and prior verification status without calculating hashes or opening
image content.

Repository, manifest, metadata, checksum, layout, and catalog schemas evolve
independently. Unsupported versions are reported and are never migrated in
place.

## Consequences

Discovery work is bounded by the number of explicit roots and immediate Image
Sets. Interrupted staging remains available for technician inspection without
accidental publication. A catalog `Available` state means the recorded
structure and prior verification evidence are usable; it does not replace an
explicit current integrity verification. Mutation and capture workflows remain
separate future work.
