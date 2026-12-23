# Spacebound Beta subset v3

**Status:** FROZEN 2026-12-23.
**Compiler state:** compliant on the evidence below. Audit verdict: **GO** for the scope this file defines.
**Authority:** this file is the Beta contract from this freeze forward. [`docs/beta-subset-v2.md`](beta-subset-v2.md) (v2, frozen 2026-12-23) and [`docs/beta-subset.md`](beta-subset.md) (v1, frozen 2026-12-22) are kept unmodified as history; where the three disagree, this file wins.
**Evidence:** [`docs/audit/beta/evidence/03-differential/`](audit/beta/evidence/03-differential/) (counts carried from the v2 re-run: 23 MATCH, 17 precise REJECTED, 1 tids-only STDOUT_DIFF; phase gates re-ran green after the v3 code changes, see below), `08-expansion` through `16-reflection`, limitation evidence `13-limitations` and `14-interruption`, and the `swift test` / `ci.sh` / `check-phase4/5/7/8/9` / `check-reflection` / `check-fwprobe` gates, all green on 2026-12-23.

A later change to this contract needs a new freeze. Expanding the subset requires compile+run evidence against the JVM, or an explicit reject diagnostic.

## Rules

Unchanged from v2:

1. **In subset:** the native program must match the JVM on stdout, stderr, and exit status, except documented nondeterminism (thread ids and OS-assigned ports, see divergences).
2. **Out of subset:** `spacebound build` must fail with a diagnostic that names the class, method, and bytecode offset when those exist. A successful build that then runs with the wrong answer, the wrong stream, or a crash is a release blocker.
3. **Silent stubs are out of contract.** No-op locks, ignored ports, discarded exception messages, and `System.err` written to stdout cannot be described as supported.
4. **Unverified is out.** A feature stays out until a probe matches the JVM.
5. Passing a fixture is not enough if an independent probe of the same feature mismatches.

## Platform and toolchain

| Item | v3 value (changes from v2) |
|---|---|
| Host / target | macOS arm64, package platform macOS 14+ |
| Compiler | Spacebound 0.1.x, Clang required to compile |
| Runtime | Native executable, no JVM at run time |
| Inputs | JAR, class directory, or `.class` |
| Class-file versions | `--release 17` and `--release 21` only (25 rejects precisely) |
| Beta compile paths | `spacebound build --no-default-jdk`, and default builds on a pinned JDK with jmods (JDK 21 verified) |
| Reflection mode | `--reflection=full` (default minimal keeps the sig-limited C fallback for linked members only) |
| JVM for parity | JDK 21 |
| Memory | No GC. Allocation never frees. Documented limit, not a Java heap |
| Threads | Real threads: `start`/`join`, TLS identity, worker-throw containment |

Linux, other CPUs, Maven/Gradle plugins, and multi-OS distribution are out.

## In subset

### New in v3 (all matched the JVM on 2026-12-23, full mode)

| Feature | Evidence |
|---|---|
| `Method.invoke` all compilable signatures: overloads, statics, varargs (strict arity, array pass-through), boxed widening, ITE + cause chains | `ReflInvoke` MATCH (evidence `16-reflection`) |
| `Constructor.newInstance` incl. overloads, private + `setAccessible`, abstract (`InstantiationException`) and enum (`IllegalArgumentException`) ordering | `ReflInvoke` MATCH |
| `Field` get/set all primitive variants, widening sets, static fields, lookup, accessibility, metadata | `ReflFields` MATCH |
| Access control: nestmate-private, same-package, subclass-protected, `setAccessible` / `canAccess` | `ReflInvoke`, `ReflFields` MATCH |
| Member metadata: return/parameter/exception types, parameter counts, modifiers, declaring classes, bridge/synthetic/varargs flags | `ReflInvoke` MATCH |
| DI-by-reflection (construct, private-field inject, init call) | `FwInject` MATCH |
| Dynamic proxies, direct and through `Method.invoke` | `FwProxy` MATCH |

### Carried from v2 (ready rows, not re-probed in this freeze)

The v2 "New in v2" rows (collections, threads, monitors, atomics, sockets, lambdas, narrowing stores, overflow, concat-null, messages, suppression, float text, valueOf, NPE text, duplicate-class rejection, typeSwitch, synchronized methods, interruption, wait/notify, records, sealed classes, intern race) and the v1 carried rows (language/bytecode, objects, exceptions, stdlib hooks, phase-6 fixtures). The 03-differential counts are carried; the phase gates re-ran green after the v3 code changes (`check-phase4/5/7/8/9`, `swift test` 35/35).

Still must-fix (carried, not re-probed): none; v2 resolved its list.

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
| Annotations (`getAnnotation` and friends) | reject (observed; evidence `16-reflection`, `FwAnno.reject.log`) |
| Spring Boot / `test.jar` / PetClinic, Jackson, Gson, Guava, Picocli | unverified (carried) |

## Documented divergences inside the subset

Allowed only because they are written here (in addition to the v1 runtime limits: no GC, no finalizers, pointer-bits identity hash, macOS arm64 Mach-O linked against `libSystem`):

- Thread ids differ from the JVM (`mainTid=1` vs `3`; workers numbered from different bases). Identity and names match; magnitudes do not.
- `new ServerSocket(0)` reports an OS-assigned ephemeral port that differs run to run. Requested ports match exactly.
- Worker stack traces omit the JVM's internal `java.lang.Thread.run` frame: the image dispatches the target directly, so no such frame executes. Synthesizing one would hardcode a JDK-version-specific line number.
- Unmatched-null pattern switches omit the JVM's internal `Objects.requireNonNull` frame for the same reason.
- Beta binds loopback only; wildcard binds are future work. Connect timeouts are not honored (0 waits, as on the JVM). Accepted sockets do not report the peer port yet.
- Bound (non-static) and instance method references are unverified; only static references are proven.
- `IllegalArgumentException` from reflective argument conversion carries no message (the JDK says "argument type mismatch"); arity and receiver errors carry the static JDK prefixes. Exception classes always match.
- Protected reflective access enforces the caller-side rules only; the receiver narrowing of JLS 6.6.2.1 is a known gap.

## Acceptance probes

Compliance is the conjunction of these on the release binary, JDK 21:

**Must match JVM** — every harness MATCH row (`Hello` incl. release-21 and default-admit on JDK 21, `Arith`, `Arrays`, `Switches`, `Recursion`, `Oop`, `Clinit`, `Exceptions`, `SyncRace`, `SystemErr`, `CloseSide`, `ConcatNull`, `UserMessage`, `Suppressed`, `ByteStore`, `InstanceofClass`, `AtomicCas`, `ServerPort`, `StringValueOf`, `StaticClinit`, `Interrupt`) **plus** `WorkerThread` modulo tids, the expansion probes (`ArrayListOnly`, `HashMapOnly`, `WorkerSimple`, `WorkerThrow`, `SockNeg`, `ServerPortSimple` modulo the ephemeral number, `InterruptNoSleepName`, `SleepFull`, `SyncMethods`, `SyncInterop`, `TypeSw`), the reflection gates (`check-reflection.sh`: `ReflFields`, `ReflInvoke`; `check-fwprobe.sh`: `FwInject`, `FwProxy`), and the `swift test` / `ci.sh` / `check-phase4/5/7/8/9` gates.

**Must reject** — every harness REJECTED row (`Hello.release25`, `VolatilePub`, `Assertions`, `StreamWalk`, `StringFormat`, `NewInteger`, `VirtualBuiltin`, `WeakRef`, `BufLong`, `ObjectsEq`, `CollectionsApp`, `MethodHandleLdc`, `AltMeta`, `MhInvoke`, `Hello.defaultAdmit.temurin25` (environmental: Temurin ships no jmods)) **plus** class-file major 99 **plus** annotation-driven dispatch (`FwAnno`, precise `getAnnotation` diagnostic). Duplicate class names reject precisely (`Dup`). `Modern` and `WaitNotify` left this list in the records/sealed pass (both MATCH now).

## What this freeze does not do

- It does not change compiler behavior.
- It does not authorize Spring, class loading, GC, annotations, or the carried unverified rows.
- It does not modify v1 or v2: `docs/beta-subset.md` and `docs/beta-subset-v2.md` stay byte-identical; v1 evidence is preserved under `03-differential-v1-2026-12-22/`.
