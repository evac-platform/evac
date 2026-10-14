# Capture priority

The Capture TUI offers one priority selection before the combined review.
Enter defaults to Speed for testing; Q cancels before planning.

| Choice | Plan value | Native DISM compression | Tradeoff |
| --- | --- | --- | --- |
| 1. Speed / testing (default) | Speed | None | Avoids compression CPU work; largest image |
| 2. Balanced | Balanced | Fast | Light compression |
| 3. Smallest image | Maximum | Max | More compression work for a smaller image |

The selected value is bound into the immutable capture plan and shown in its
confirmation review. Verification, identity validation and publication remain
part of the same workflow. Space checks still assume no compression savings.
Library callers default to Balanced, now mapped to DISM Fast; previously the
only supported Balanced value was mapped to Max. Select Maximum explicitly
for that earlier compression behavior. No speed or fan-noise guarantee is made;
source reads and destination writes can still limit throughput.

Included in CaptureReady alongside automatic module initialization time sync
and the Eastern timezone default; native qualification passed.
