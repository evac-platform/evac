# Roadmap

## 0. Repository scaffold (current)

- Establish policies, component boundaries, CI, build placeholder, and tests.
- Make no claim of producing a functional or bootable image.

## 1. Read-only foundation

- Define configuration, structured redacted logging, and stable device models.
- Implement and test read-only disk, partition, image, driver, network, and
  diagnostic discovery.
- Decide the technician launcher framework through an architecture decision.

## 2. Build pipeline

- Pin supported Windows ADK/WinPE versions and architectures.
- Implement isolated mount/copy/customize/unmount behavior on Windows.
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
