# Tests

`unit/` contains Pester tests whose host interactions are mocked and which do
not require ADK. `integration/` is reserved for explicitly provisioned Windows
and boot-test infrastructure. The repository does not automatically operate on
real disks.

Capture-planning tests use disposable directory fixtures and contain no DISM
capture or filesystem mutation implementation. Future capture execution tests
must remain opt-in, marked, and isolated.
