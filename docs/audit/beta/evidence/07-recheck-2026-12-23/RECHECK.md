# Recheck 2026-12-23 — current release binary vs frozen Beta contract

Binary: `.build/release/spacebound` (2026-12-23 01:20, post-audit sources).
JDK for parity: 21.0.11-oracle, `--release 21`. Beta path: `build --no-default-jdk`.

## Narrow-path probes (all --no-default-jdk unless noted)

- ByteStore (source casts): MATCH
- ConcatNull: MATCH (concat-npe, indy=xnull)
- StringFormat: REJECT `String.format is outside the Beta subset` (was silent mismatch)
- SystemErrPrintln: MATCH (stdout/stderr split correct)
- ConcatFloat: MATCH (was SIGSEGV)
- Recursion fib+SOF: MATCH (was SIGSEGV)
- Modern records/sealed/pattern: REJECT `records/sealed/pattern switch outside Beta subset` (was abort)
- UserMessageCaught: MATCH
- NpeMessage: MATCH
- IntValueOf: MATCH (was reject)
- PrintDouble: MATCH
- Assertions: REJECT `assertions are outside the Beta subset` (was silent pass)
- SyncRace: REJECT `monitorenter/monitorexit outside Beta subset` (was silent race)
- WorkerSimple: REJECT `Thread.start outside Beta subset` (was wrong identity)
- ServerPortSimple: REJECT `sockets outside Beta subset` (was wrong port)
- AtomicCas: REJECT `atomics outside Beta subset` (was lost updates + NPE)

## Still failing gates

- `swift test` EXIT 1 on JDK21: only failures are 2 ParserTests needing missing `test.jar`.
- Default `spacebound build` on Temurin 25 (no jmods): EXIT 1, `--jdk did not contain jmods/java.base.jmod`. README quick-start still fails on host default.
- ArrayListOnly default-admit with JDK21: EXIT 1, missing iterator/ConcurrentModificationException implementations.
- No LICENSE, GitHub install URL 404, `test.jar` absent, README `docs/*.md` absent (only `docs/beta-subset.md` + `docs/audit/`).
- Raw `bastore` without narrowing (patched class bytes): not re-probed; source-level narrowing MATCHES. Treat as UNVERIFIED.

## Binary hygiene

- Native Hello/ByteStore links only `/usr/lib/libSystem.B.dylib` (no JVM dylib).
- Verdict scope: narrow `--no-default-jdk` path shows no silent mismatches in this probe set; every out-of-subset case above rejects. Full Beta checklist still has FAILs, so overall verdict stays NO-GO.
