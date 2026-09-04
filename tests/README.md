# Tests

`unit/` contains Pester tests whose host interactions are mocked and which do
not require ADK. `integration/` is reserved for explicitly provisioned Windows
and boot-test infrastructure. The repository does not automatically operate on
real disks.

Capture-planning tests use disposable directory fixtures. Real capture, build,
layout, deployment, or boot tests remain opt-in, marked, and isolated. The
layout harness uses a separately marked, newly created VHDX and requires a
second target-bound confirmation invocation before partition mutation.
The capture harness likewise uses a new marked VHDX and isolated repository;
its persisted plan requires a separate exact confirmation before DISM capture.
