# Capture progress visibility

Post-capture work now displays stage names, elapsed time, completion and failure.
Native DISM image-list and per-index inspection receive an elapsed-time heartbeat
every five seconds. DISM metadata inspection exposes no measurable percentage;
its display explicitly says native progress is unavailable. A ticking heartbeat
means the status thread is alive, not proof that the native operation is making
progress. No arbitrary timeout aborts a slow capture or inspection.

Image hashing during verification, evidence recording and publication custody
checks reads in 4 MiB blocks and retains the same SHA-256 result. For files at
least 1 MiB, a five-second display shows actual bytes processed, total bytes,
percentage, average MiB/s and elapsed time. If the byte counter has not advanced
for at least fifteen seconds, the display also reports how long no new bytes
have been processed. Small metadata files hash without extra status noise.

Heartbeat display runs separately from storage operations. The original
operation and its confirmation checks stay on the calling thread. Completion
and errors stop and dispose the heartbeat; errors propagate unchanged. Status
output does not become command result data or change verification decisions.

The shared helper is src/Core/Progress/Recovery.Progress.psd1. This change is
included and native-qualified in CaptureReady.
