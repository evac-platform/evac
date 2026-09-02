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
- A guarded staged-WIM executor, read-only preflight, provenance verifier, and
  marked integration harness have mocked coverage and accept an explicit
  operator-supplied WIM. Running that harness on Windows/ADK and boot
  qualification remain outstanding.
- The long-term structured logging schema remains to be implemented.
- Decide the technician launcher framework through an architecture decision.

## 2. Build pipeline (implementation started)

- The initial AMD64, ADK `10.1.26100.2454`, and `en-US` optional-component
  profile is pinned by ADR 0001 and enforced during planning and execution.
- Validate isolated mount/copy/customize/unmount behavior on Windows.
- Run the marked integration harness against licensed test inputs and inspect
  the primary WIM; provenance and checksum verification are implemented.

## 3. Guarded recovery workflows

- Add plan/summary/confirm contracts before WIM deployment, installation, boot
  repair, or any storage mutation.
- Exercise all destructive paths only in disposable integration environments.

## 4. Qualification and release

- Boot WIMs directly through Ventoy and in disposable UEFI VMs.
- Test offline/networked scenarios and supported hardware/storage layouts.
- Add optional ISO output after the primary WIM pipeline is qualified.
- Publish signed, reproducible releases only after legal and security review.
