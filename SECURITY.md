# Security Policy

## Reporting a vulnerability

Do not open a public issue for a suspected vulnerability. Use GitHub's private
security advisory feature for this repository. Include affected versions,
reproduction steps, impact, and any suggested mitigation. Do not include real
credentials, recovery keys, or customer data.

Maintainers will acknowledge a report when possible, assess scope, coordinate a
fix, and publish remediation information after affected users can update. No
specific response deadline is promised while the project is in its scaffold
stage.

## Scope and operational safety

No release is currently supported and no generated image is security-qualified.
Treat future recovery media as privileged administrative software. Build only on
a trusted Windows host, review inputs and logs, and test images on disposable
systems before touching real equipment. See [docs/safety.md](docs/safety.md).
