# Spacebound Beta subset v2

**Status:** FROZEN 2026-12-23.
**Compiler state:** compliant on the evidence below. Audit verdict: **GO** for the scope this file defines.
**Authority:** this file is the Beta contract from this freeze forward. [`docs/beta-subset.md`](beta-subset.md) (v1, frozen 2026-12-22) is kept unmodified as history; where the two disagree, this file wins.
**Evidence:** [`docs/audit/beta/evidence/03-differential/`](audit/beta/evidence/03-differential/) (harness re-run 2026-12-23: 23 MATCH, 17 precise REJECTED, 1 tids-only STDOUT_DIFF; v1 evidence backed up at `03-differential-v1-2026-12-22/`), expansion evidence `08-expansion` through `12-sockets`, limitation evidence `13-limitations` and `14-interruption`, and the `swift test` / `ci.sh` / `check-phase4/5/7/8/9` gates, all green on 2026-12-23.

A later change to this contract needs a new freeze. Expanding the subset requires compile+run evidence against the JVM, or an explicit reject diagnostic.

## Rules

Unchanged from v1:

1. **In subset:** the native program must match the JVM on stdout, stderr, and exit status, except documented nondeterminism (thread ids and OS-assigned ports, see divergences).
2. **Out of subset:** `spacebound build` must fail with a diagnostic that names the class, method, and bytecode offset when those exist. A successful build that then runs with the wrong answer, the wrong stream, or a crash is a release blocker.
3. **Silent stubs are out of contract.** No-op locks, ignored ports, discarded exception messages, and `System.err` written to stdout cannot be described as supported.
4. **Unverified is out.** A feature stays out until a probe matches the JVM.
5. Passing a fixture is not enough if an independent probe of the same feature mismatches.

## Platform and toolchain

| Item | v2 value (changes from v1) |
|---|---|
| Host / target | macOS arm64, package platform macOS 14+ |
| Compiler | Spacebound 0.1.x, Clang required to compile |
| Runtime | Native executable, no JVM at run time |
| Inputs | JAR, class directory, or `.class` |
| Class-file versions | `--release 17` and `--release 21` only (25 rejects precisely) |
| Beta compile paths | `spacebound build --no-default-jdk`, and default builds on a pinned JDK with jmods (JDK 21 verified) |
| JVM for parity | JDK 21 |
| Memory | No GC. Allocation never frees. Documented limit, not a Java heap |
| Threads | Real threads: `start`/`join`, TLS identity, worker-throw containment |

Linux, other CPUs, Maven/Gradle plugins, and multi-OS distribution are out.

## In subset

### New in v2 (all matched the JVM on 2026-12-23)

| Feature | Evidence |
|---|---|
| `ArrayList` / `HashMap` use incl. iterators (default-JDK path) | `ArrayListOnly`, `HashMapOnly` MATCH; phase-9 parity |
| `Thread.start` / `join`, worker-vs-main identity, named threads | `WorkerSimple` MATCH; `WorkerThread` exact except tids |
| Uncaught worker exception contained; `join` returns; exit 0 | `WorkerThrow` MATCH modulo the JVM-internal `Thread.run` frame |
| `synchronized` blocks over reentrant runtime monitors | `SyncRace` MATCH on both paths, repeat runs |
| `AtomicInteger` / `AtomicLong` / `AtomicReference` CAS | `AtomicCas` MATCH on both paths, repeat runs |
| Loopback TCP: requested ports, ephemeral ports, connect, `isConnected`, `getPort`, try-with-resources | `ServerPort` MATCH; `ServerPortSimple` exact except ephemeral number |
| Loud socket failures: `BindException`, `ConnectException` | `SockNeg` MATCH |
| Static method references via `LambdaMetafactory.metafactory` | `SyncRace` uses `SyncRace::inc` |
| `bastore` / `castore` / `sastore` narrowing | `ByteStore` MATCH (v1 must-fix, resolved) |
| Caught `StackOverflowError` | `Recursion` MATCH (v1 must-fix, resolved) |
| `concat(null)` throws; `"x"+null` is `"xnull"` | `ConcatNull` MATCH (v1 must-fix, resolved) |
| User exception `getMessage()` | `UserMessage` MATCH (v1 must-fix, resolved) |
| `System.err` separation | `SystemErr` MATCH (v1 must-fix, resolved) |
| `addSuppressed` / `getSuppressed` (count, message, null→NPE, self→IAE) | `Suppressed` MATCH (v1 unverified, resolved) |
| `float` / `double` decimal text and `"..."+float/double` concatenation | `PrintThird`, `PrintThirdD`, `ConcatFloat`, `FloatEdge` (incl. 0.1, 1e21, extrema, -0.0) MATCH on both paths (v1 must-fix, resolved; evidence `13-limitations`) |
| `Integer.valueOf`, boxing, cache identity | `IntValueOf` MATCH (v1 must-fix, resolved; evidence `13-limitations`) |
| NPE / AIOOBE / `/ by zero` message text | `NpeMessage` MATCH (v1 must-fix, resolved; evidence `13-limitations`) |
| Duplicate class names reject precisely | `Dup` build fails naming the class and file (v1 must-fix, resolved; evidence `13-limitations`) |
| `typeSwitch` lowering (plain type tests, `null`, default, guards, dominance) | `TypeSw`, `TypeSw2` MATCH modulo one JDK-internal `requireNonNull` frame on unmatched null (evidence `13-limitations`) |
| Synchronized methods (instance, static, reentrant, throw-through, `synchronized (Foo.class)` interop) | `SyncMethods`, `SyncInterop` MATCH under contention, stable across runs (evidence `13-limitations`) |
| Thread interruption: sticky flag, interruptible `sleep`, interruptible `join`, `isInterrupted` / `interrupted` | `Interrupt`, `InterruptNoSleepName`, `SleepFull` MATCH on both paths (evidence `14-interruption`) |
| `wait` / `notify` / `notifyAll` on runtime monitors (reentrant, owner-checked, interruptible wait) | `WaitNotify` MATCH on both paths (harness `03-differential`) |
| Records: `toString` / `equals` / `hashCode` / accessors, compact ctors, nesting, `$`-names | `RecSealed`, `RecEdge`, `SealEx`, `Modern` MATCH (evidence `15-records-sealed-intern`) |
| Sealed classes/interfaces, exhaustive pattern `switch` without `default` | `RecSealed`, `SealEx`, `Modern` MATCH (evidence `15-records-sealed-intern`) |
| Concurrent `String.intern` (mutex-guarded table, canonical identity across threads) | `InternRace` MATCH x5 runs (evidence `15-records-sealed-intern`) |

### Carried from v1 (ready rows, not re-probed in this freeze)

Language and bytecode: Hello/`main` args, int/long arithmetic and wrapping, `/ by zero`, float/double incl. NaN/Inf text, locals/branches/loops, switches, `long` switches, `wide` locals, array bounds/null/`ArrayStoreException`, `multianewarray`, normal recursion. Objects: allocation/fields/ctors, inheritance/overriding/overloading, interfaces and defaults, nested/local/anonymous classes, application `<clinit>` order and `ExceptionInInitializerError` chaining, `instanceof`/`checkcast`, enums, lambdas, non-null string concatenation. Exceptions: try/catch/finally, implicit NPE/AIOOBE, user-`close()` try-with-resources, uncaught-trace exit 1. Stdlib hooks: println family, `String` hooks, `StringBuilder`, `Objects.equals`, `System.identityHashCode`/`arraycopy`/`nanoTime`/`lineSeparator`, `System.get/setProperty`, exercised `Math` hooks, `File.createTempFile`+`delete`, main-thread `Thread.currentThread`/`getId`/`getContextClassLoader`, and the phase-6 closed-image reflection fixture surface only.

Still must-fix (carried, not re-probed): none from v1 remain; `FileCreate`, `EnumProbe`, and the patched bastore-256 case all verified in the limitations pass (evidence `13-limitations`).

## Out of subset

Each row must reject at build time. All REJECTED rows below were observed precisely (class, method, offset) in the 2026-12-23 harness run unless marked carried.

| Feature | Result |
|---|---|
| `volatile` fields | reject (observed) |
| `String.format` | reject (observed; v1 mismatch now diagnoses) |
| `assert` with `-ea` | reject (observed) |
| Record patterns in `switch` (nested, guarded, `null`, `default`) | `RecPat`, `RecPat2` MATCH (evidence `15-records-sealed-intern`) |
| `new String(...)` / `new Integer(...)` | reject (observed) |
| `WeakReference` / `SoftReference`, GC | reject (observed) |
| `BufferedReader` / general `java.io` readers | reject (carried) |
| `File.exists` / `deleteOnExit` | reject (carried) |
| Method handles, `ldc` of `MethodHandle`, `invoke`/`invokeExact` | reject (observed) |
| `LambdaMetafactory.altMetafactory` | reject (observed) |
| Streams (`StreamWalk`) | reject (observed) |
| `Object.clone` | reject (carried) |
| Runtime class loading, `--admit` of non-`java.base` | reject (carried) |
| Class-file major other than 61 and 65 | reject (observed) |
| Spring Boot / `test.jar` / PetClinic, Jackson, Gson, Guava, Picocli | unverified (carried) |

## Documented divergences inside the subset

Allowed only because they are written here (in addition to the v1 runtime limits: no GC, no finalizers, pointer-bits identity hash, macOS arm64 Mach-O linked against `libSystem`):

- Thread ids differ from the JVM (`mainTid=1` vs `3`; workers numbered from different bases). Identity and names match; magnitudes do not.
- `new ServerSocket(0)` reports an OS-assigned ephemeral port that differs run to run. Requested ports match exactly.
- Worker stack traces omit the JVM's internal `java.lang.Thread.run` frame: the image dispatches the target directly, so no such frame executes. Synthesizing one would hardcode a JDK-version-specific line number.
- Unmatched-null pattern switches omit the JVM's internal `Objects.requireNonNull` frame for the same reason.
- Beta binds loopback only; wildcard binds are future work. Connect timeouts are not honored (0 waits, as on the JVM). Accepted sockets do not report the peer port yet.
- Bound (non-static) and instance method references are unverified; only static references are proven.

## Acceptance probes

Compliance is the conjunction of these on the release binary, JDK 21:

**Must match JVM** — every harness MATCH row (`Hello` incl. release-21 and default-admit on JDK 21, `Arith`, `Arrays`, `Switches`, `Recursion`, `Oop`, `Clinit`, `Exceptions`, `SyncRace`, `SystemErr`, `CloseSide`, `ConcatNull`, `UserMessage`, `Suppressed`, `ByteStore`, `InstanceofClass`, `AtomicCas`, `ServerPort`, `StringValueOf`, `StaticClinit`, `Interrupt`) **plus** `WorkerThread` modulo tids, the expansion probes (`ArrayListOnly`, `HashMapOnly`, `WorkerSimple`, `WorkerThrow`, `SockNeg`, `ServerPortSimple` modulo the ephemeral number, `InterruptNoSleepName`, `SleepFull`, `SyncMethods`, `SyncInterop`, `TypeSw`), and the `swift test` / `ci.sh` / `check-phase4/5/7/8/9` gates.

**Must reject** — every harness REJECTED row (`Hello.release25`, `VolatilePub`, `Assertions`, `StreamWalk`, `StringFormat`, `NewInteger`, `VirtualBuiltin`, `WeakRef`, `BufLong`, `ObjectsEq`, `CollectionsApp`, `MethodHandleLdc`, `AltMeta`, `MhInvoke`, `Hello.defaultAdmit.temurin25` (environmental: Temurin ships no jmods)) **plus** class-file major 99. Duplicate class names now reject precisely (`Dup`). `Modern` and `WaitNotify` left this list in the records/sealed pass (both MATCH now).

## What this freeze does not do

- It does not change compiler behavior.
- It does not authorize Spring, reflection, class loading, GC, or the carried unverified rows.
- It does not modify v1: `docs/beta-subset.md` stays byte-identical; v1 evidence is preserved under `03-differential-v1-2026-12-22/`.
