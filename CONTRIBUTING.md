# Contributing

See the [branch and pull-request snapshot](docs/branches.md) for current remote
work, merged topics and retained local branches.

## Development workflow

1. Discuss significant architecture, destructive behavior, or new dependencies
   before implementation.
2. Branch from `main` and keep each pull request focused. `main` is
   production: merge only after the change is shown to work, including the
   Windows checks Linux CI cannot run.
3. Target Windows PowerShell 5.1 unless a component explicitly says otherwise.
4. Run the available checks and document any Windows-only checks not run.
5. Explain safety and licensing effects in the pull request.

Use four spaces in PowerShell files, LF line endings in source, and UTF-8 text.
Public PowerShell commands should use approved verbs and include help. Keep host
interactions behind functions that Pester can mock.

Follow the qualification levels in
[docs/testing-and-qualification.md](docs/testing-and-qualification.md). A green
Linux suite is Level 1 evidence only; report Windows/ADK, VM boot, physical, and
Ventoy qualification separately.

## Safety requirements

Discovery and planning must remain read-only. Never infer a target from Disk 0,
a drive letter, a volume label, or the location of the source image. Any future
mutation must require explicit target selection, show a complete operation
summary, and require confirmation. Destructive tests must use isolated,
disposable infrastructure and an explicit test marker.

## Dependencies and legal review

Prefer platform facilities and avoid unnecessary dependencies. Do not commit or
download Windows PE, ADK content, WIM/ISO outputs, drivers, Macrium software,
proprietary binaries, secrets, or customer data. Document the source, version,
license, and redistribution terms of any proposed third-party component.

## Pull requests

Include a concise summary, commands run, environment limitations, and any
follow-up work. Changes to disk operations, boot configuration, image servicing,
network access, logging/redaction, plugins, or CI require especially careful
review. By contributing, you agree that your contribution is provided under the
GNU General Public License, version 3 or (at your option) any later
version (GPL-3.0-or-later). Include the SPDX header
`SPDX-License-Identifier: GPL-3.0-or-later` in new source files.
