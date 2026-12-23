# 12 — Agent execution plan

Self-contained packages for later coding agents. Do not re-audit from scratch; start from `docs/audit/beta/` and `evidence/`. Do not expand scope to Spring until P0 is done.

Workspace: `/Users/alex/Developer/spacebound`. Not a git repo. Write production changes only when a coding task is explicitly requested. This audit itself must not be treated as permission to ship.

Pinned tools from the audit: Swift 6.4.4, Apple Clang 21, JDK 21.0.11-oracle for `--release 17/21` JVM runs, Temurin 25 as the host default (no jmods), JDK 27.0.1 for phase5 AccessHook.

Release binary: `.build/release/spacebound`.

## WP0 — Reproduce blockers

```
# bastore
python3  # see evidence/04-runtime/bastore-raw.txt
# concat / format / err / sync / currentThread / sockets / messages / crashes
python3 docs/audit/beta/evidence/03-differential/run_isolated.py
```

DoD: each B1–B12 still fails the same way before a fix, and matches JVM after.

## WP1 — Array narrowing (T1)

Edit `emitArrayStore` in `Sources/Codegen/Codegen.swift`. Add a Swift or script test that builds the patched class in `evidence/04-runtime`. DoD: native prints 0 for bastore 256.

## WP2 — Strings (T2, T3, T5)

Fix concat null, format, float/double concat/print. Re-run `ConcatNull`, `StringFormat`, `ConcatFloat`, `PrintThird`. DoD: MATCH or explicit reject for format if unimplemented.

## WP3 — Streams and assertions (T4)

Give `System.err` a real stream. Decide assertion policy. Tests: `SystemErrPrintln`, `Assertions` with `java -ea`.

## WP4 — Runtime headers and atomics (T8)

Set `cls` in `spacebound_atomic_long_new`, `spacebound_file_reader_new`, `spacebound_buffered_reader_new`. Make `AtomicInteger` CAS a real compare-exchange. Tests: `BuiltinHeaders`, `AtomicCas`.

## WP5 — Threads (T9, T16)

Stop returning the main thread from workers. Either implement monitors or fail the build on `monitorenter`. Tests: `WorkerSimple`, `SyncRace`.

## WP6 — Exceptions and crashes (T6, T7, T11)

Stack overflow, record vtables, `getMessage`. Tests: `Recursion`, `Modern`, `UserMessageCaught`, `NpeMessage`.

## WP7 — Driver/JDK (T12, T13, T14)

Pass real `isStatic` in `Build.swift`. Expand default admit closure until `ArrayListOnly` and `HashMapOnly` MATCH on JDK 21. Document jmod requirement.

## WP8 — Sockets (T10)

Honor requested `ServerSocket` port. Test: `ServerPortSimple`.

## WP9 — Tests and DX (T15, T20)

Make `swift test` skip or obtain `test.jar`. Fix InventoryModeTests JDK assumption. README, LICENSE, GitHub URL, missing docs.

## WP10 — Re-audit gate

Re-run plan.md sections 2–6. Update matrix statuses only with new compile+run evidence. Verdict stays NO-GO until checklist G3–G9 pass.

## Out of scope for the first coding wave

GC, full JMM, method handles, Spring Boot, PetClinic, multi-OS, Jackson/Guava.
