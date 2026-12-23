# Spacebound Beta Readiness Audit

## Constraints

- Do **not** modify compiler, runtime, tests, scripts, or README. Write only under [`docs/audit/beta/`](docs/audit/beta/) and [`docs/audit/beta/evidence/`](docs/audit/beta/evidence/).
- Do **not** commit.
- Do **not** trust README, comments, fixture READMEs, or test counts. Every compatibility status must be VERIFIED only after a reproducible compile+run (or an explicit reject diagnostic).
- Distinguish **verified findings**, **hypotheses**, and **unverified capabilities**.
- Final verdict must be GO / CONDITIONAL GO / NO-GO based on evidence. A high score cannot override a release blocker.

## Preliminary source-level picture (not yet execution-verified)

Spacebound is a **whole-program AOT bytecode compiler**, not a Java-source compiler and not a transpiler:

```mermaid
flowchart LR
  inputs["JAR / class dir / .class"] --> classFile[ClassFile parser]
  classFile --> analysis[Reachability plus dataflow]
  analysis --> codegen[LLVM IR per class]
  codegen --> clang["Clang -O0 compile"]
  runtimeC[runtime C] --> clang
  clang --> link[Link native executable]
  jdk["Pinned OpenJDK jmods"] --> classFile
```

- Entry: [`Sources/spacebound/Spacebound.swift`](Sources/spacebound/Spacebound.swift) (`build`, `lib`, `jdk-inventory`, `clean`, `dump`, `version`).
- Pipeline: [`Sources/Driver/Build.swift`](Sources/Driver/Build.swift) → [`Sources/Analysis`](Sources/Analysis) → [`Sources/Codegen/Codegen.swift`](Sources/Codegen/Codegen.swift) (textual LLVM IR) → Clang `-O0` → link with [`runtime/spacebound_runtime.c`](runtime/spacebound_runtime.c).
- No Java lexer/parser/typechecker. Frontend is class-file parsing + bytecode dataflow. `StackMapTable` is not parsed.
- IR is textual LLVM, one module per class: JVM locals and the operand stack live in `i64` slots, not JVM SSA/`phi`. No Spacebound optimization passes. Clang is invoked at `-O0`.
- Analysis and IR emission are sequential; only Clang object compiles use `-j`. JAR `build` indexes lazily; `dump` extracts eagerly.
- Version printed as `0.1.0` ([`Sources/Driver/Toolchain.swift`](Sources/Driver/Toolchain.swift)). Package platforms: macOS 14+ only ([`Package.swift`](Package.swift)).
- This workspace is **not a git repo**, has **no LICENSE**, **no `.github`**, **no `docs/`** (README links four missing docs), and **no `test.jar`** (required by [`Tests/ClassFileTests/ParserTests.swift`](Tests/ClassFileTests/ParserTests.swift) and [`scripts/check-phase6.sh`](scripts/check-phase6.sh)).
- Host observed: macOS 27.3 arm64, Swift 6.4.4, Apple Clang 21. PATH `java` is Temurin **25.0.5.1** and **has no `jmods/java.base.jmod`**. `JAVA_HOME` currently points at that same JDK. JDKs with jmods exist under sdkman (`21.0.11-oracle`, `26.0.1-oracle`, Amazon 27). Fixtures compile with `--release 17` or `--release 21`.
- Only `.build/debug/spacebound` is present; no release binary yet.
- README GitHub URL `https://github.com/alex-cova/spacebound-compiler.git` was reported HTTP 404 during read-only discovery; re-check during the DX pass.
- Swift tests: about 71 `@Test` methods. No codegen IR emission tests, no runtime C tests, no CLI suite. `ParserTests` hard-require missing `test.jar` and do not skip.

### Hypotheses that execution must confirm or refute

These are source-backed risks, not yet proven by running programs:

- README says locks are no-ops / single-threaded; codegen treats `monitorenter`/`monitorexit` as pops ([`Sources/Codegen/Codegen.swift`](Sources/Codegen/Codegen.swift) ~2108). Runtime also has `pthread_create`/`join` and `features.jar` runs concurrent `AtomicInteger` workers. `spacebound_pending` is a process-global `int`. `spacebound_current_thread()` always returns the main thread object.
- Allocation is `calloc` and never frees; OOM prints and `exit(1)` instead of `OutOfMemoryError`.
- `volatile` is not handled in codegen. `ACC_SYNCHRONIZED` is dumped, not enforced.
- Class-file `majorVersion` is stored and never rejected.
- README claims reflection is out of scope; [`Sources/Codegen/Layout.swift`](Sources/Codegen/Layout.swift) and phase-6 fixtures include closed-image reflection, `Class.forName`, and `Proxy.newProxyInstance`.
- Default `spacebound build` admits a JDK slice unless `--no-default-jdk`, so compilation of even simple apps may require a JDK with `jmods`.
- [`Sources/Library/Library.swift`](Sources/Library/Library.swift), [`Sources/Cache/Cache.swift`](Sources/Cache/Cache.swift), and [`Sources/Analysis/Analysis.swift`](Sources/Analysis/Analysis.swift) are empty enums; real implementations live in sibling files. `Library` is never imported.
- CI script [`scripts/ci.sh`](scripts/ci.sh) builds, tests, and prints version only. Parity scripts are marked dev-only.
- Identity hash is pointer bits; `HashMap` correctness depends on `equals`/`hashCode` overrides being compiled correctly.
- `System.out` / `err` / `in` all push `0`; `PrintStream.println` always writes stdout, so `System.err` programs can silently match the wrong stream ([`Sources/Codegen/Codegen.swift`](Sources/Codegen/Codegen.swift) ~2704).
- `Thread.interrupt` is a no-op; `desiredAssertionStatus` always returns 0; several `close()`, Stream, and `StackWalker.walk` paths are stubs rather than diagnostics.
- `runBuild` calls `isIntrinsic(..., isStatic: false)` ([`Sources/Driver/Build.swift`](Sources/Driver/Build.swift) ~198), so static hooks such as `Objects.equals` / `String.valueOf` may be treated as ordinary methods on app builds.
- Passing `--lib` disables the default JDK slice ([`Build.swift`](Sources/Driver/Build.swift) ~146). Static calls into `java/`, `jdk/`, `sun/` skip owner `<clinit>` ([`Sources/Analysis/Reachability.swift`](Sources/Analysis/Reachability.swift) ~418).
- The verifier is not JVMS: no `StackMapTable`, lenient local joins, no uninitialized-object tracking. Malformed `BootstrapMethods` / `LineNumberTable` truncate instead of failing ([`Sources/ClassFile/ClassFile.swift`](Sources/ClassFile/ClassFile.swift) ~257). Duplicate class names keep the first definition, often silently.
- `--admit` can load only `java.base.jmod`. JDK admit is larger than the README summary (`HashMap`, `Thread`, `WeakReference`, …).
- Runtime header still says single-threaded phase 5; pthreads, atomics, files, sockets, and closed-image reflection are in [`runtime/spacebound_runtime.c`](runtime/spacebound_runtime.c).
- `String.concat(null)` is implemented as concatenating `"null"`; Java throws NPE ([`spacebound_runtime.c`](runtime/spacebound_runtime.c) ~1289, [`Codegen.swift`](Sources/Codegen/Codegen.swift) ~4906).
- `Throwable.getMessage` on non-builtin exceptions returns the last recorded pending message, not an instance field ([`spacebound_runtime.c`](runtime/spacebound_runtime.c) ~580). `addSuppressed` checks arguments and discards the throwable ([`Codegen.swift`](Sources/Codegen/Codegen.swift) ~5936).
- `String.format` runtime hook returns the format string and ignores args ([`spacebound_runtime.c`](runtime/spacebound_runtime.c) ~2105). Fixtures do not appear to call `String.format`; this must be probed directly. Format-closure may rewrite some constant formats before that hook.
- `bastore` stores a full `i32` with no 8-bit narrowing ([`Codegen.swift`](Sources/Codegen/Codegen.swift) ~4411). `byte[]` store of 256 may not become 0.
- `new Integer` emits `spacebound_integer_new`, which is not defined in the C runtime. Boxing usually uses `Integer.valueOf`; `new Integer(...)` may fail at link.
- `AtomicInteger.compareAndSet` is load/compare/store, not `atomic_compare_exchange`. `AtomicReference` get/CAS are plain pointer operations. `AtomicLong` / `FileReader` / `BufferedReader` `new` do not set a class pointer.
- Generic `invokevirtual` loads a vtable with no null check; several builtin classes have `vtable = NULL`.
- `is_class_token` reinterprets an arbitrary pointer as `spacebound_class_t *`; `instanceof Class` on a normal object may crash.
- I/O `close` is a no-op; sockets bind/connect to loopback and ignore requested ports/timeouts; `BufferedReader` splits lines at 1024 bytes.
- Default-admitted `WeakReference` cannot clear referents because there is no GC.

## Audit execution method

Work in this order. Capture every command, toolchain version, stdout/stderr, and exit code under `docs/audit/beta/evidence/`.

### 0. Environment snapshot

Record `uname`, `swift --version`, `clang --version`, `java -version`, `JAVA_HOME`, presence/absence of `jmods` for **both** PATH/`JAVA_HOME` and any sdkman JDKs that have jmods, GraalVM/`native-image`, Maven, Gradle. Note missing `test.jar`, `docs/`, git, LICENSE.

Default-admit builds must be attempted twice: once with the host default JDK (likely no jmods) and once with an explicit `--jdk` pointing at a jmod-capable JDK. Do not silently switch JDKs and then claim the README quick-start works.

### 1. Build the compiler

```sh
swift build
swift build -c release
.build/release/spacebound version
.build/release/spacebound --help
```

Record cold/warm times and whether the debug binary already in `.build` matches a clean rebuild.

### 2. Run existing tests without trusting them

- `swift test` — expect `ParserTests` to fail if `test.jar` is absent (`ClassIndexTests` skips; `ParserTests` does not). Record exact failures. Analysis tests that need jmods will skip on the default Temurin 25 JDK.
- `scripts/ci.sh` — this is the only CI entry; it does not run parity scripts.
- Parity scripts if prerequisites exist: `check-phase4.sh` through `check-phase9.sh`, `check-features.sh`, `check-jdk-inventory.sh`.
- `check-phase4.sh`, `check-features.sh`, and several later scripts do **not** pass `--no-default-jdk`. On this host they may fail before compilation unless `--jdk` / `JAVA_HOME` is a jmod JDK. Record that as a getting-started defect if it happens; then re-run with an explicit jmod JDK to measure actual compiler capability.
- `check-phase5.sh` uses `--no-default-jdk` for most cases. Its header still claims out-of-subset diagnostic checks; the body instead has three **Spacebound-only** runs (`latin1wide`, `accesshook`, `callerhook`) that are not JVM diffs. Treat those as documented divergences, not parity.
- `check-phase8.sh` compares stderr on the warm binary but not on every later run; do not treat a green script as full stderr parity.
- `check-features.sh` runs only `feature.Main`. Also compile/run `feature.probe.*` mains separately.
- `check-phase6.sh` and `inventory-blockers.sh --run` only if `test.jar` can be obtained without modifying the compiler. GitHub clone is unlikely if the README URL 404s. If `test.jar` cannot be obtained, mark Spring Boot fat-jar claims **UNVERIFIED**.
- `check-phase9.sh` and `check-jdk-inventory.sh` require `jmods`; they will exit 2 on the default Temurin 25 JDK. Re-run with a jmod JDK.
- `check-petclinic-kotlin.sh` is optional and network-heavy; run only if time allows, and treat expected rejection as evidence of current Spring/Kotlin limits, not as Beta success.

Do not treat a passing fixture as proof of a whole language feature. Fixtures can be single-threaded, assertion-light, Spacebound-only, or compiled with `--no-default-jdk`.

### 3. Differential harness (JVM vs native)

For each program:

1. `javac` with a declared `--release` (17 and 21 at minimum; also try 25 class files from the host JDK).
2. Run on the JVM; capture stdout, stderr, exit code.
3. Compile with Spacebound (`--no-default-jdk` when the program does not need admitted JDK classes; default admit when it does).
4. Run the native binary on this machine.
5. Diff observable behavior. Normalize only documented nondeterminism (identity hash values, temp paths, timestamps).

Required categories:

- Hello World, arithmetic, overflow, division by zero, NaN/Inf, arrays, switches, recursion.
- OOP: constructors, inheritance, interfaces, default methods, overloading/overriding, nested/anonymous, `<clinit>` order and failure.
- Exceptions: try/catch/finally, implicit NPE/AIOOBE, try-with-resources, suppressed exceptions, uncaught traces vs JVM (normalize frames if needed, but record divergence).
- Modern: records, enums, sealed/pattern/`typeSwitch`, lambdas, method refs, `invokedynamic` concat.
- Concurrency probes that fixtures may hide: two threads incrementing a shared `int` under `synchronized`; `volatile` publication; `Thread.currentThread()` on a worker; `wait`/`notify` (expect reject or document).
- Silent-stub probes: `System.err.println` vs stdout; `java -ea` assertions; `Thread.interrupt`; try-with-resources `close()` side effects; `Stream`/`StackWalker` if they compile.
- Runtime semantic probes: `String.concat(null)`; user-defined exception `getMessage`; `addSuppressed` then `getSuppressed`; `String.format("%s", "x")`; `byte[]` store of 256 then load; `new Integer(1)` vs `Integer.valueOf`; `instanceof Class`; virtual call on a `Thread`/`File` builtin; `AtomicInteger.compareAndSet` under two threads; `WeakReference.get` after the referent is unreachable; `ServerSocket` requested port vs `getLocalPort`; `BufferedReader.readLine` on a line longer than 1024.
- Driver/JDK probes: hello-world with and without `--no-default-jdk`; `--lib` with collections; static call that should trigger `<clinit>`; `Objects.equals` / `String.valueOf` on a default-admit build; `--admit` of a non-`java.base` class.
- Invalid programs and unsupported features: confirm **explicit diagnostics**, not successful miscompile. Include `ldc` of MethodHandle, `altMetafactory`, and method-handle invoke.
- Malformed class files / truncated jars / missing deps / missing main / duplicate class names / truncated `BootstrapMethods`.
- At least one small real CLI app using admitted collections (`ArrayList`/`HashMap`) and file I/O.
- Jackson/Gson/Guava/Picocli only as **compatibility probes**; they are not assumed Beta targets.

Silent miscompilation of supported behavior is a **release blocker**.

### 4. Runtime and memory experiments

- Cyclic graphs and allocation growth (RSS vs object count) to confirm leak-by-design.
- Null, identity `==`, `equals`/`hashCode` for String and boxed values. Check whether non-literal strings intern (`==` succeeding where Java would not).
- Exception pending-flag across calls; uncaught exception exit code vs JVM; worker-thread throw vs `join`.
- Thread + shared mutable state; `currentThread` on a worker; race sanitizer if available (`-fsanitize=thread` rebuild of a generated binary is an experiment, not a product change).
- Alignment/stride of `byte[]` (runtime comments say stride 4); `bastore` narrowing.
- Builtin object headers: `getClass` / `instanceof` on `AtomicLong`, `FileReader`, `BufferedReader`.
- Clean-machine execution: `otool -L` / `nm` on a generated binary; confirm no JVM dylibs; `nm` for unresolved `spacebound_integer_new` if `new Integer` links.

### 5. Performance baseline (measure, do not invent targets)

On this host only, with documented flags:

- Compiler: cold/warm `spacebound build` of phase-4, features.jar, and a larger admitted-JDK program; `--stats-json` phase timings; peak RSS (`/usr/bin/time -l`); `-j1` vs default jobs.
- Runtime: startup and wall time of native vs `java` for the same programs; binary size; peak RSS.
- GraalVM Native Image comparison only if `native-image` is installed; otherwise mark UNKNOWN.
- OpenJDK comparison for the same workloads.

No claim of superiority without these numbers.

### 6. Developer experience dry run

Follow README install/quick-start on this tree: `swift build -c release`, compile a fresh Hello World jar, run it. Do this with the default `JAVA_HOME` first, then with `--no-default-jdk` and with `--jdk` pointing at a jmod JDK. Record missing docs, broken GitHub URL if still 404, help text, diagnostics for unsupported bytecode, exit codes 0/1/2, and whether a JDK is required at compile time and at runtime.

### 7. Write the required documents

Create all files listed below. Every matrix row needs status, source refs, tests, reproduction, and limitations. Scores 0–5 or UNKNOWN.

## Deliverables

All under [`docs/audit/beta/`](docs/audit/beta/):

- `00_EXECUTIVE_SUMMARY.md` — maturity, risks, Beta recommendation, scorecard, GO/CONDITIONAL GO/NO-GO
- `01_ARCHITECTURE_AUDIT.md` — actual pipeline, modules, technical debt, architecture diagram from implementation
- `02_JAVA_COMPATIBILITY_MATRIX.md` — language, bytecode, stdlib; statuses from the request
- `03_COMPILER_CORRECTNESS_AUDIT.md` — differential results and miscompilations
- `04_RUNTIME_AND_MEMORY_AUDIT.md` — allocation, exceptions, threads, Java vs C semantics
- `05_PERFORMANCE_BASELINE.md` — measured numbers and methodology
- `06_TESTING_AND_RELIABILITY.md` — coverage gaps, fuzzing strategy, robustness
- `07_DEVELOPER_EXPERIENCE_AUDIT.md` — CLI, diagnostics, install, build integration
- `08_BETA_SCOPE.md` — realistic limited Beta; P0–P3 classification
- `09_IMPLEMENTATION_ROADMAP.md` — dependency-aware tasks with IDs, evidence, files, tests, DoD
- `10_BETA_RELEASE_CHECKLIST.md` — measurable gates with verification procedures
- `11_RISK_REGISTER.md` — severity, probability, impact, mitigation
- `12_AGENT_EXECUTION_PLAN.md` — self-contained work packages for later coding agents
- `evidence/` — commands, logs, diffs, benchmark raw output

## Preliminary Beta-scope hypothesis (to be revised after execution)

A trustworthy first Beta, if earned, is more likely to be:

- Input: JAR / class directory / `.class` of a **documented bytecode subset**
- Platform: **macOS arm64** first (only declared package platform)
- Runtime: no JVM at run time; Clang required to compile; JDK with jmods likely required to compile when default admits are on
- Apps: small CLI programs using the verified language subset and a **named** stdlib slice
- Explicitly out of Beta unless proven otherwise: full JMM, GC/weak refs, general reflection, method handles, invokedynamic beyond the implemented bootstraps, Spring Boot, Maven/Gradle plugins, multi-OS distribution

Do not expand Beta scope to Spring/Petclinic unless those apps actually link and run.

## Success criteria for the audit itself

- Every claimed feature is either executed or marked unverified.
- Compatibility statuses are evidence-backed.
- Known silent miscompilations, if any, are reproduced with commands.
- Roadmap tasks are specific enough to implement without re-auditing the repo.
- Verdict is conservative: correctness over breadth.

