# Existing tests and parity scripts

Do not treat a green fixture as whole-feature proof. Status below is from execution on 2026-12-23.

## `swift test`

| Environment | Exit | Failures |
|---|---|---|
| Default Temurin 25.0.5.1 (`JAVA_HOME=.../current`, no jmods) | 1 | `ParserTests` ×2 (`test.jar` missing); `InventoryModeTests.failFastCodegen` (default admit needs jmods; `--stats-json` never written) |
| JDK 21.0.11-oracle (has jmods) | 1 | `ParserTests` ×2 only. `InventoryModeTests` passed. Jmod analysis tests actually loaded classes (~0.04 s vs silent skip) |

Silent skips (test returns without `#expect`, reported as passed):

- `ClassIndexTests.testJarIndexCount` when `test.jar` is absent
- `LibJarPolicyTests.unrootedJar` when `test.jar` is absent
- `HierarchyTests.jdkListSubtyping` and `FormatClosureTests.preconditionsJmod` when no jmod JDK is found

71 `@Test` methods in `Tests/`. No codegen IR tests, runtime C tests, or CLI suite.

Logs: `swift-test-default-jdk.txt`, `swift-test-jdk21-jmods.txt`.

## `scripts/ci.sh`

- Default Temurin 25: exit 1 (`InventoryModeTests` + `ParserTests`). Log: `ci-sh-default-temurin25.txt`
- Accidental JDK 21 run (shell `JAVA_HOME` persisted): exit 1 (`ParserTests` only). Log: `ci-sh-jdk21-because-shell-JAVA_HOME-persisted.txt`
- CI does not run parity scripts.

## Parity scripts on default Temurin 25 (no jmods)

| Script | Exit | Result |
|---|---|---|
| `check-phase4.sh` | 1 | default admit requires jmods; `nomain` still rejected |
| `check-phase5.sh` | 1 | `--no-default-jdk` cases passed; `latin1` needs default admit/jmods; then `AccessHook.java` failed to compile on JDK 25 |
| `check-phase6.sh` | 2 | `need test.jar at repo root` |
| `check-phase7.sh` | 1 | chained libs + `main7` parity passed; `nolib` diagnostic replaced by jmods error because default admit ran |
| `check-phase8.sh` | 1 | default admit requires jmods |
| `check-phase9.sh` | 2 | JDK has no jmods |
| `check-features.sh` | 1 | default admit requires jmods |
| `check-jdk-inventory.sh` | 2 | JDK has no jmods |
| `inventory-blockers.sh --run` | 2 | `need test.jar` |

Getting-started defect: README quick-start and several scripts assume default `spacebound build` works with the host JDK. Temurin 25 jlink images have no `jmods/java.base.jmod`.

## Parity scripts with jmod JDKs

| Script | JDK | Exit | Result |
|---|---|---|---|
| phase4 | 21 | 0 | ops/divzero/divzeronest parity; missing main rejected |
| phase5 | 21 | 1 | parity cases through `sbwide` passed; `AccessHook` APIs absent on JDK 21 |
| phase5 | 27.0.1 | 0 | all cases including spacebound-only latin1wide/accesshook/callerhook |
| phase7 | 21 | 0 | chained libs + nolib diagnostic |
| phase8 | 21 | 1 | cache worked (27 misses / 27 hits / identical objects / warm+par+plain stdout match) but script hardcodes `OBJECTS=9`; default admit produced 27 objects |
| phase9 | 21 | 1 | ArrayList add/size/toArray lib passed; get-root failed: JDK 21 has no `java/util/Formatter$FormatSpecifierParser` |
| phase9 | 26 and 27 | 1 | get archive built; `GetMain`/`GetParity` failed: `ArrayList.add` no implementation when linking `--lib arraylist-get` (`--lib` disables default admit) |
| features | 21/26/27 | 1 | default admit compiles real `Thread`/`Object.wait` bytecode and fails (`Blocker` on 21, `wait0` on 26/27) |
| jdk-inventory | 21 | 0 | classify + probe `jdk.xml.dom` |

## features.jar capability probe (`--no-default-jdk`, JDK 21, release compiler)

- JVM `feature.Main` exit 0, 205 stdout lines
- Native build succeeded, exit 0, stderr empty
- stdout differed: `thr:tid 1` (JVM) vs `thr:tid 3` (native) from `Thread.currentThread().threadId()`
- Probes: `JdkIoProbe`, `MultiDimProbe`, `WideLocalsProbe`, `LongSwitchProbe` matched JVM
- `LambdaAltProbe` rejected: `unsupported invokedynamic bootstrap`

`check-features.sh` rebuilt `features.jar` (script side effect). SHA-256 after rebuild: `93c2b97409cf55dbc80c5d4d584318a40504da98df6afd13d54bcc511548d1f6`.

## Unverified

- Spring Boot / `test.jar` fat-jar claims: `test.jar` not in the checkout; GitHub clone URL 404; no Spring `test.jar` under `/Users/alex/Developer`. Status: **UNVERIFIED**
- `check-petclinic-kotlin.sh`: not run (optional, network-heavy)

## check-phase5 caveats (source)

- Header still claims out-of-subset diagnostic checks; body does not contain those negative builds
- `latin1wide`, `accesshook`, `callerhook` are Spacebound-only, not JVM diffs
