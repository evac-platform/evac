# Roadmap

## 0. Repository scaffold (complete)

- Establish policies, component boundaries, CI, build placeholder, and tests.
- Make no claim of producing a functional or bootable image.

## 1. Read-only foundation (current)

- Initial configuration, redacted logging, environment detection, stable disk
  and partition models, explicit-root image discovery, and network discovery
  are implemented with unit tests.
- Driver and diagnostic discovery are implemented and opt-in during bootstrap.
- Explicit WIM inspection, hashing, and non-mutating build planning are
  implemented.
- A guarded staged-WIM executor has mocked coverage. Windows/ADK integration,
  artifact inspection, and boot qualification remain outstanding.
- Native Windows integration tests and the long-term structured logging schema
  remain to be implemented.
- Decide the technician launcher framework through an architecture decision.

## 2. Build pipeline (implementation started)

- Pin supported Windows ADK/WinPE versions and architectures.
- Validate isolated mount/copy/customize/unmount behavior on Windows.
- Produce and inspect the primary WIM; add provenance and checksums.

## 3. Guarded recovery workflows

- Add plan/summary/confirm contracts before WIM deployment, installation, boot
  repair, or any storage mutation.
- Exercise all destructive paths only in disposable integration environments.

## 4. Qualification and release

- Boot WIMs directly through Ventoy and in disposable UEFI VMs.
- Test offline/networked scenarios and supported hardware/storage layouts.
- Add optional ISO output after the primary WIM pipeline is qualified.
- Publish signed, reproducible releases only after legal and security review.
