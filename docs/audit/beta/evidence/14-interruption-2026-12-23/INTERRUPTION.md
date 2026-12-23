# Interruption evidence (2026-12-23, JDK 21.0.11-oracle)

Byte-identical to the JVM throughout, on both the default-JDK and
`--no-default-jdk` paths (harness: `Interrupt` MATCH, 23 MATCH total).

- `Interrupt`: a 5s sleep interrupted at 50ms throws `InterruptedException`
  promptly (0.2s wall, not 5s); the throw clears the flag
  (`interruptedFlag=false`); `join` returns; exit 0.
- `InterruptNoSleepName`: interrupting a finished worker sticks
  (`isInterruptedAfterJoin=true`); the main thread can interrupt itself.
- `SleepFull`: uninterrupted sleeps keep full duration (300ms measured),
  `sleep(0)` returns at once.

## What changed for this slice

- `runtime/spacebound_runtime.c`: sticky `_Atomic interrupted` flag plus a
  per-thread condvar/mutex. `sleep` is a timed wait that throws (clearing
  the flag) on delivery, including the already-interrupted case.
  `join` waits on a death broadcast with 10ms granularity so interrupting
  the joiner throws promptly; the implementation is fully portable (the
  first cut used `pthread_timedjoin_np`, which this toolchain does not
  declare — replaced by a `finished` flag under the join mutex).
- `Sources/Codegen/{Codegen,Layout}.swift`: `interrupt`, `isInterrupted`,
  and static `interrupted` hooks with declares and intrinsic entries; the
  `stop`/`suspend`/`resume` relics still reject precisely.
