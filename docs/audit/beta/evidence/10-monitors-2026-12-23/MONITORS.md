# Monitors evidence (2026-12-23, JDK 21.0.11-oracle, `--release 17` probes)

## Verdict: synchronized blocks MATCH

- `SyncRace.build.log`: build exit 0. `SyncRace.sb.out` is byte-identical to
  `SyncRace.jvm.out` (`counter=200000`), and the image printed `counter=200000`
  on 5/5 repeat runs. Without a working lock two threads doing 100k
  increments each would essentially never land on exactly 200000.
- `SyncMethod.build.log`: build exit 1, still precisely out of subset
  (`SyncMethod.inc: synchronized methods are outside the Beta subset`).
  Implicit receiver/class monitors stay out; blocks are in.

## What changed for this slice

- `runtime/spacebound_runtime.{c,h}`: `spacebound_monitor_enter/exit` over a
  per-object recursive-mutex table (reentrant, as Java requires). Null
  monitors throw `NullPointerException` from the runtime.
- `Sources/Codegen/Codegen.swift`: `monitorenter`/`monitorexit` lower to the
  runtime calls (pending check after enter); class sweep now rejects only
  synchronized methods, and method emission still rejects them too.
