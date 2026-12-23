# Spacebound Beta subset v5

**Status:** FROZEN 2026-12-23.
**Compiler state:** compliant on the evidence below. Audit verdict: **GO** for the scope this file defines.
**Authority:** this file is the Beta contract from this freeze forward. [`docs/beta-subset-v4.md`](beta-subset-v4.md) (v4, frozen 2026-12-23), [`docs/beta-subset-v3.md`](beta-subset-v3.md) (v3), [`docs/beta-subset-v2.md`](beta-subset-v2.md) (v2), and [`docs/beta-subset.md`](beta-subset.md) (v1) are kept unmodified as history; where the five disagree, this file wins.
**Evidence:** `check-fwprobe.sh` (`FwAnno`, `FwAnnoClass`, `FwAnnoMissing` MATCH; `FwAnnoEnum`, `FwAnnoMissingMember` loud runtime throws), `check-reflection.sh`, and the `swift test` / `ci.sh` / `check-phase4/5/7/8/9` gates, all green on 2026-12-23 (JDK 21; phase5 under JDK 27 as before).

A later change to this contract needs a new freeze. Expanding the subset requires compile+run evidence against the JVM, or an explicit reject diagnostic.

## Rules

Unchanged from v4:

1. **In subset:** the native program must match the JVM on stdout, stderr, and exit status, except documented nondeterminism (thread ids and OS-assigned ports, see divergences).
2. **Out of subset:** `spacebound build` must fail with a diagnostic that names the class, method, and bytecode offset when those exist. A successful build that then runs with the wrong answer, the wrong stream, or a crash is a release blocker.
3. **Silent stubs are out of contract.** No-op locks, ignored ports, discarded exception messages, and `System.err` written to stdout cannot be described as supported.
4. **Unverified is out.** A feature stays out until a probe matches the JVM.
5. Passing a fixture is not enough if an independent probe of the same feature mismatches.

## Platform and toolchain

| Item | v5 value (changes from v4) |
|---|---|
| Host / target | macOS arm64, package platform macOS 14+ |
| Compiler | Spacebound 0.1.x, Clang required to compile |
| Runtime | Native executable, no JVM at run time; runtime ABI 5 (bundles carry annotation rows; older archives rejected loudly) |
| Inputs | JAR, class directory, or `.class` |
| Class-file versions | `--release 17` and `--release 21` only (25 rejects precisely) |
| Beta compile paths | `spacebound build --no-default-jdk`, and default builds on a pinned JDK with jmods (JDK 21 verified) |
| Reflection mode | `--reflection=full` (default minimal keeps the sig-limited C fallback for linked members only) |
| JVM for parity | JDK 21 |
| Memory | No GC. Allocation never frees. Documented limit, not a Java heap |
| Threads | Real threads: `start`/`join`, TLS identity, worker-throw containment |

Linux, other CPUs, Maven/Gradle plugins, and multi-OS distribution are out.

## In subset

### New in v5 (all matched the JVM on 2026-12-23, full mode)

| Feature | Evidence |
|---|---|
| Annotation queries `getAnnotation` / `isAnnotationPresent` / `getAnnotations` / `getDeclaredAnnotations` on Class, Method, Constructor, and Field receivers, RUNTIME retention only | `FwAnno` MATCH (annotation-driven dispatch) |
| Non-runtime annotations (explicit `CLASS`, defaulted) stay invisible: queries return null/false/empty | `FwAnnoClass` MATCH |
| Annotation usages whose type is not in the image are skipped by enumeration, like the JVM | `FwAnnoMissing` MATCH (`count=0` both) |
| Missing `Class` member types throw `TypeNotPresentException` at query time; enum/nested/array members throw `IllegalStateException` loudly instead of miscompiling | `FwAnnoMissingMember` (`TNP:lib.Missing`), `FwAnnoEnum` (loud throw), native-only by design |
| Join prefers the loaded side when exactly one side of a merge is unknown (order-independent; both-unknown still `Object`) | `HierarchyTests.joinPrefersLoadedSide`; Spring `MethodParameter` analysis diagnostic gone |
| Lazy jar ingest expands JDK hierarchy shells after reachability and re-runs to fixpoint, so jar builds see the same supers as dirs | `LazyHierarchyShellTests` (2 tests); shell sources outside `java.base` are skipped, not fatal |

### Carried from v4 (ready rows, not re-probed in this freeze)

The v4 "New in v4" rows (`Constructor.getName`, protected narrowing, hierarchy shells for eager paths) and all earlier carried rows. The fwprobe `FwInject` / `FwProxy` MATCH rows re-observed on the v5 binary; the phase gates re-ran green after the v5 code changes.

Still must-fix (carried, not re-probed): none.

## Out of subset

Each row must reject at build time. All REJECTED rows below were observed precisely (class, method, offset) in the 2026-12-23 harness run unless marked carried.

| Feature | Result |
|---|---|
| `volatile` fields | reject (carried) |
| `String.format` | reject (carried) |
| `assert` with `-ea` | reject (carried) |
| Record patterns in `switch` (nested, guarded, `null`, `default`) | MATCH (carried) |
| `new String(...)` / `new Integer(...)` | reject (carried) |
| `WeakReference` / `SoftReference`, GC | reject (carried) |
| `BufferedReader` / general `java.io` readers | reject (carried) |
| `File.exists` / `deleteOnExit` | reject (carried) |
| Method handles, `ldc` of `MethodHandle`, `invoke`/`invokeExact` | reject (carried) |
| `LambdaMetafactory.altMetafactory` | reject (carried) |
| Streams (`StreamWalk`) | reject (carried) |
| `Object.clone` | reject (carried) |
| Runtime class loading, `--admit` of non-`java.base` | reject (carried) |
| Class-file major other than 61 and 65 | reject (carried) |
| Parameter annotations (`getParameterAnnotations` and friends) | reject (observed 2026-12-23: `cannot compile call to unloaded class java/lang/reflect/Method`) |
| Spring Boot / PetClinic, Jackson, Gson, Guava, Picocli | unverified (carried) |

## Documented divergences inside the subset

Allowed only because they are written here (in addition to the v1 runtime limits: no GC, no finalizers, pointer-bits identity hash, macOS arm64 Mach-O linked against `libSystem`, and the v4 list: tids, ephemeral ports, omitted internal frames, loopback-only binds, static-only method references, message-less argument-conversion errors, unenforced modules):

- `@Inherited` is not walked: `getAnnotations` behaves exactly like `getDeclaredAnnotations` (superclass annotations are not inherited).
- A `Class` member naming a type outside the image throws `TypeNotPresentException` at query time; the JVM instead returns a degraded proxy and fails later. Enum, nested-annotation, and array members throw `IllegalStateException` at query time; the JVM returns values.
- Annotation equality is by value only between same-image instances of the same type; anything else is identity-only.
- `Class`-valued members hash by token identity (pointer bits, consistent with the identity-hash rule), not by name.

## Acceptance probes

Compliance is the conjunction of these on the release binary, JDK 21:

**Must match JVM** — every v4 harness MATCH row **plus** `check-fwprobe.sh`: `FwInject`, `FwProxy`, `FwAnno`, `FwAnnoClass`, `FwAnnoMissing`, and the `swift test` / `ci.sh` / `check-phase4/5/7/8/9` gates.

**Must reject** — every v4 harness REJECTED row **except** annotation-driven dispatch (`FwAnno`, which matches now) **plus** parameter-annotation queries (precise `getParameterAnnotations` diagnostic). Duplicate class names reject precisely (`Dup`).

**Must throw loudly at run time** — `FwAnnoEnum` (`IllegalStateException`, unsupported member kind), `FwAnnoMissingMember` (`TypeNotPresentException`, missing member type).

## What this freeze does not do

- It does not authorize Spring, class loading, GC, volatile, method handles, streams, or the carried unverified rows. A full Spring Boot closure still reports ~2k codegen-layer blockers (ranked backlog: unloaded optional-dependency calls, `volatile`, unadmitted JDK classes, `ClassLoader` natives, `String.format`); the DI-only probe stands at ~1.8k behind the same wall.
- It does not modify v1–v4: `docs/beta-subset.md`, `docs/beta-subset-v2.md`, `docs/beta-subset-v3.md`, and `docs/beta-subset-v4.md` stay byte-identical.
