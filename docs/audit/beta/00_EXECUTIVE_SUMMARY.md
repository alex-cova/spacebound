# 00 — Executive summary

> **Superseded by the frozen Beta contract.** The NO-GO verdict below is the pre-expansion audit snapshot (2026-12-22, runtime ABI 2). The current contract is [`docs/beta-subset-v11.md`](../../beta-subset-v11.md) (frozen 2026-12-26, runtime ABI 15, 151 tests), with re-verification through `evidence/17-v11-recheck-2026-12-26/`, follow-up roadmap evidence in `evidence/22-roadmap-followup-2026-12-26/`, and top blocker bucket work in `evidence/23-java-base-blocker-buckets-2026-12-26/`. Read this file as history, not as the ship decision.

Audit date: 2026-12-23. Host: macOS 27.3 arm64, Apple M5 Max. Compiler built from this tree: `spacebound 0.1.0`, runtime ABI 2. Evidence lives in [`evidence/`](evidence/). Production sources were not modified (SHA-256 of `Sources/`, `runtime/`, `Tests/`, `scripts/`, `README.md`, `Package.swift`, `Package.resolved` matched the pre-audit snapshot). `features.jar` was rewritten by `scripts/check-features.sh`.

## Verdict: **NO-GO**

A high score cannot override a release blocker. This audit reproduced silent miscompilation and crashes on ordinary Java programs. Those are release blockers.

Verified blockers (compile + run, JVM differential unless noted):

| ID | Finding | Evidence |
|---|---|---|
| B1 | `bastore` of 256 stores 256; JVM stores 0 | `evidence/04-runtime/bastore-raw.txt` |
| B2 | `"x".concat(null)` returns `"xnull"`; JVM throws NPE | `ConcatNull` |
| B3 | `String.format("%s","x")` prints `%s` | `StringFormat` |
| B4 | `System.err.println` writes stdout | `SystemErrPrintln` |
| B5 | `synchronized` does not exclude; two threads leave `counter=100000` not `200000` | `SyncRace` |
| B6 | Worker `Thread.currentThread() == main` is true | `WorkerSimple` |
| B7 | `ServerSocket(18081).getLocalPort()` returned `60261` | `ServerPortSimple` |
| B8 | User `RuntimeException.getMessage()` returns `null` | `UserMessageCaught` |
| B9 | `"f=" + float/double` SIGSEGV (exit 139) | `ConcatFloat`, `FloatDivPrint` |
| B10 | Uncaught `StackOverflowError` becomes SIGSEGV | `Recursion` |
| B11 | Record `toString` aborts: omitted virtual method | `Modern` |
| B12 | `AtomicInteger` CAS loop loses updates (`109503` vs `200000`); `AtomicLong.getClass()` NPE | `AtomicCas`, `BuiltinHeaders` |
| B13 | Default `spacebound build` fails on Temurin 25 (no jmods); README quick-start fails on this host | `evidence/06-dx/dx-run.txt` |
| B14 | Default JDK slice does not compile `ArrayList`/`HashMap` on JDK 21 | `ArrayListOnly`, `HashMapOnly` |

README claims that did not survive execution: JVM-accurate exception messages, `String.format` subset, fixture-corpus end-to-end including admitted OpenJDK classes, Spring Boot fat-jar pipeline (`test.jar` absent, **UNVERIFIED**).

## What does work (verified subset)

With `--no-default-jdk`, several small programs matched the JVM: Hello World (class files 17/21/25), arrays including AIOOBE/NPE/ArrayStore, switches, OOP/dispatch/defaults/nesting, `<clinit>` order and `ExceptionInInitializerError`/`NoClassDefFoundError`, try/catch/finally, lambdas/`invokedynamic` concat of strings, phase-6 closed-image reflection fixtures including `Class.forName` and `Proxy`, uncaught `RuntimeException` traces, `File.createTempFile`+`delete`. Native Hello links only `libSystem`.

That subset is too small and too leaky for Beta. Silent wrong answers remain inside advertised string/array/I/O behavior.

## Maturity

Pre-beta research compiler. Version `0.1.0` is accurate. Not a Java source compiler. macOS arm64 only in `Package.swift`. No git metadata, LICENSE, CI workflows, or the four README `docs/*.md` files.

## Scorecard (0–5)

| Area | Score | Notes |
|---|---|---|
| Architecture | 3 | Pipeline is real and builds; empty module stubs; default-admit slice incomplete |
| Java compatibility | 1 | Narrow verified subset; many advertised APIs reject or miscompile |
| Compiler correctness | 1 | Multiple silent miscompiles and crashes |
| Runtime and memory | 1 | No GC, broken thread identity, ignored socket ports, header NPEs |
| Performance | 3 | Measured on this host only; native Hello startup ~2 ms vs JVM ~22 ms; no GraalVM |
| Testing and reliability | 1 | `swift test` and `scripts/ci.sh` fail; parity scripts JDK-fragile |
| Developer experience | 1 | README install URL 404; quick-start fails on default JDK; missing docs |
| **Overall** | **1** | **NO-GO** |

## Recommendation

Do not ship a Beta. Fix silent miscompiles and crashes first (B1–B12), then make default admit actually compile the named collections slice, then restore a green `swift test`/`ci.sh` on a documented JDK. A later CONDITIONAL GO would still need a written subset that excludes JMM, GC, sockets-as-Java, and format/reflection unless those are fixed.

See [`08_BETA_SCOPE.md`](08_BETA_SCOPE.md) and [`10_BETA_RELEASE_CHECKLIST.md`](10_BETA_RELEASE_CHECKLIST.md).
