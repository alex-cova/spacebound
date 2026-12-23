# 06 — Testing and reliability

Evidence: `evidence/02-tests/`.

## Unit tests

71 `@Test` methods. No codegen IR tests, runtime C tests, or CLI suite.

`swift test` / `scripts/ci.sh` exit 1 on this checkout:

- Default Temurin 25: `ParserTests` (missing `test.jar`) and `InventoryModeTests` (default admit needs jmods; stats file never written).
- JDK 21 with jmods: `ParserTests` only.

Silent skips reported as passed: `ClassIndexTests`, `LibJarPolicyTests.unrootedJar`, jmod hierarchy/format tests when no jmod JDK is found.

## CI

`scripts/ci.sh` builds release, runs `swift test`, prints version. It does not run parity scripts. It is not green.

## Parity scripts

Dev-only, not in CI. Results depend on JDK:

- Default Temurin 25: phase4/7/8/features fail for missing jmods; phase9/inventory exit 2; phase6 exit 2 missing `test.jar`.
- JDK 21: phase4 and phase7 pass; phase5 fails compiling `AccessHook`; phase8 fails stale `OBJECTS=9` (actual cache misses 27) even though cache hits/parity worked; phase9 fails missing `Formatter$FormatSpecifierParser`; features fails compiling admitted `Thread`.
- JDK 27: phase5 passes including Spacebound-only cases.
- JDK 26/27: phase9 get-archive builds, then `GetMain` fails `ArrayList.add` no implementation because `--lib` disables default admit.

`check-phase5.sh` header claims out-of-subset diagnostic checks that the body does not run. Three cases are Spacebound-only.

`check-features.sh` runs only `feature.Main`. Independent `--no-default-jdk` run compiled, but stdout differed on `threadId`. Probe mains: four matched; `LambdaAltProbe` rejected.

`check-phase8.sh` compares stderr on the warm binary; leftover inspection showed warm/par stderr matched on this run.

## Gaps

- Passing fixtures did not catch concat(null), format, err, bastore, sockets, records, float concat crash, synchronized, currentThread.
- No fuzzing of class files. Malformed inputs in this audit were a handful of manual cases; truncated/magic/missing main rejected. Duplicate classes and major version 99 did not fail the build.
- `test.jar` Spring pipeline **UNVERIFIED**.
- Reliability of default-admit builds is JDK-version sensitive.

## Suggested fuzzing (not executed)

Mutate class-file lengths, constant-pool tags, and attribute sizes; require either a diagnostic or JVM-matching run. Do not treat “build succeeded” as success.
