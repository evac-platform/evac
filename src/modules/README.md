# Shared modules

Capability modules are independently testable Windows PowerShell 5.1 modules.
Implemented runtime modules live beneath `modules/`; directories here retain
the planned capability boundaries for later work. Discovery APIs must be
read-only; mutation APIs require the guardrails in
[`docs/safety.md`](../../docs/safety.md).
