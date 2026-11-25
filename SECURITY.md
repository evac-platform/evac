# Security Policy

## Reporting a vulnerability

Do not open a public issue for a suspected vulnerability. Use GitHub's private
security advisory feature for this repository. Include affected versions,
reproduction steps, impact, and any suggested mitigation. Do not include real
credentials, recovery keys, or customer data.

Maintainers will acknowledge a report when possible, assess scope, coordinate a
fix, and publish remediation information after affected users can update. No
specific response deadline is promised; maintenance is provided on a best-effort
basis.

## Scope and operational safety

The current 1.0.x source release is the supported release line. Report issues
against the latest patch release. No generated image is security-qualified.
Treat recovery media as privileged administrative software. Build only on
a trusted Windows host, review inputs and logs, and test images on disposable
systems before touching real equipment. See [docs/safety.md](docs/safety.md).

The 1.0 scope is Windows-volume WIM capture and restore. Other workflows retain
the qualification limits in the README and release notes. An accepted bug report
or a successful test on one machine is not a guarantee for other hardware.
