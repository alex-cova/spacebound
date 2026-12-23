# Spacebound Beta subset

**Status:** FROZEN 2026-12-22.  
**Compiler state:** not compliant. Audit verdict remains **NO-GO**.  
**Authority:** this file is the Beta contract. README, comments, and fixture names do not expand it.  
**Evidence:** [`docs/audit/beta/02_JAVA_COMPATIBILITY_MATRIX.md`](audit/beta/02_JAVA_COMPATIBILITY_MATRIX.md) and [`docs/audit/beta/evidence/`](audit/beta/evidence/).

A later change to this contract needs a new freeze. Expanding the subset requires compile+run evidence against the JVM, or an explicit reject diagnostic.

## Rules

1. **In subset:** the native program must match the JVM on stdout, stderr, and exit status, except documented nondeterminism (none is granted for identity-hash values unless a probe records it).
2. **Out of subset:** `spacebound build` must fail with a diagnostic that names the class, method, and bytecode offset when those exist. A successful build that then runs with the wrong answer, the wrong stream, or a crash is a release blocker.
3. **Silent stubs are out of contract.** No-op locks, ignored ports, discarded exception messages, and `System.err` written to stdout cannot be described as supported.
4. **Unverified is out.** A feature stays out until a probe matches the JVM.
5. Passing a fixture is not enough if an independent probe of the same feature mismatches.

## Platform and toolchain

| Item | Frozen Beta value |
|---|---|
| Host / target | macOS arm64, package platform macOS 14+ |
| Compiler | Spacebound 0.1.x, Clang required to compile |
| Runtime | Native executable, no JVM at run time |
| Inputs | JAR, class directory, or `.class` |
| Class-file versions | `--release 17` and `--release 21` only |
| Beta compile path | `spacebound build --no-default-jdk` |
| JVM for parity | JDK 21 |
| Memory | No GC. Allocation never frees. Documented limit, not a Java heap |
| Threads | Single-threaded Beta. See out-of-subset |

Linux, other CPUs, Maven/Gradle plugins, and multi-OS distribution are out.

`--jdk` / default admit / `--admit` are not part of the Beta compile path until `ArrayListOnly` and `HashMapOnly` match the JVM on the pinned JDK. Until then, default admit is a getting-started defect, not a Beta feature.

## In subset

These are the Beta claims. Items marked **ready** matched the JVM in the 2026-12-22 audit. Items marked **must fix** are in the contract because they are ordinary uses of an in-subset feature; they currently mismatch, crash, or reject.

### Language and bytecode

| Feature | Gate |
|---|---|
| Hello World, `main` args | ready |
| `int` / `long` arithmetic, wrapping overflow | ready |
| `int` `/` and `%` by zero → `ArithmeticException` | ready |
| `float` / `double` arithmetic, NaN, Inf via `println` | ready |
| Locals, branches, loops | ready |
| `tableswitch` / `lookupswitch` / string switch | ready |
| `long` switches | ready |
| `wide` locals | ready |
| Arrays: bounds, null, `ArrayStoreException` | ready |
| `bastore` / `castore` / `sastore` narrowing | **must fix** |
| `multianewarray` | ready |
| Recursion that returns normally | ready |
| Stack overflow → catchable `StackOverflowError` | **must fix** |
| `float` / `double` decimal text | **must fix** |
| `"..." + float/double` concatenation | **must fix** |

### Objects

| Feature | Gate |
|---|---|
| Allocation, fields, constructors | ready |
| Inheritance, overriding, overloading | ready |
| Interfaces and default methods | ready |
| Nested, local, and anonymous classes | ready |
| Application `<clinit>` order | ready |
| Failed application `<clinit>` → `ExceptionInInitializerError` then `NoClassDefFoundError` | ready |
| `instanceof` / `checkcast`, including `instanceof Class` on a normal object | ready |
| Enums: constants, ordinal, identity, `valueOf` | ready |
| Lambdas via `LambdaMetafactory.metafactory` | ready |
| `invokedynamic` string concatenation of non-null operands | ready |

### Exceptions

| Feature | Gate |
|---|---|
| `try` / `catch` / `finally` | ready |
| Implicit NPE and AIOOBE; AIOOBE and `/ by zero` messages | ready |
| NPE `getMessage()` text | **must fix** |
| try-with-resources calling a user `close()` | ready |
| Uncaught `RuntimeException` trace and exit 1 | ready |
| User subclass `getMessage()` | **must fix** |

### Stdlib hooks on the `--no-default-jdk` path

| Feature | Gate |
|---|---|
| `System.out.println` family used by the probes | ready |
| `System.err.println` writes stderr | **must fix** |
| `String` length/charAt/equals/hashCode/concat of non-null/substring and related matched hooks | ready |
| `String.concat(null)` throws NPE | **must fix** |
| `StringBuilder` append/toString as used by concat and fixtures | ready |
| `Objects.equals` | ready |
| `System.identityHashCode`, `arraycopy`, `nanoTime`, `lineSeparator` | ready where fixtures matched |
| `System.getProperty` / `setProperty` | ready (`SystemPropertyHooks`) |
| `Math` hooks exercised by `MathHooks` | ready |
| `Integer` / boxed `valueOf` used by ordinary Java | **must fix** (`Integer.valueOf` currently rejects) |
| `File.createTempFile` + `File.delete` | ready |
| Main-thread `Thread.currentThread()`, `getId()`, `getContextClassLoader()` | ready (`ThreadHooks`) |
| Closed-image reflection exercised by the phase-6 fixtures: `Class.forName`, class literals, `Class[]`, declared members, limited invoke, `Proxy.newProxyInstance` | ready for those fixtures only |

Closed-image reflection is in subset only for that fixture surface. It is not general reflection, and it is not runtime class loading.

## Out of subset

Each row must reject at build time. Running with a wrong answer is a blocker.

| Feature | Why it is out | Current audit result |
|---|---|---|
| `synchronized` / `monitorenter` | Silent no-op; lost updates | mismatch |
| `Thread.start` / `join` / worker `currentThread()` | Worker identity is wrong; worker throw becomes main failure | mismatch |
| `wait` / `notify` | Already rejected | reject |
| `Thread.interrupt` | Probe rejected | reject |
| `volatile` publication / JMM | Not proven | unverified |
| `AtomicInteger` / `AtomicLong` / `AtomicReference` | Lost CAS updates; `AtomicLong.getClass()` NPE | mismatch / crash |
| `String.format` | Returns the format string | mismatch |
| `java -ea` assertions | `-ea` ignored; `assert false` passes | mismatch |
| Records | `toString` abort | crash |
| Sealed classes, pattern `switch`, `typeSwitch` | Not independently verified | unverified |
| Method references | Not independently verified | unverified |
| `new String(...)` | Already rejected | reject |
| `new Integer(...)` | Rejected | reject |
| `ArrayList` / `HashMap` / default JDK slice | Does not compile on JDK 21 | reject |
| `WeakReference` / GC | No GC; construction rejects or admit fails | reject |
| `File.exists` / `deleteOnExit` | Rejected | reject |
| `BufferedReader` / general `java.io` readers | Probe rejected on `File` | reject / unverified |
| `ServerSocket` / `Socket` | Requested port ignored | mismatch |
| `addSuppressed` / `getSuppressed` | Not executed | unverified |
| Method handles, `ldc` of `MethodHandle`, `invoke`/`invokeExact` | Rejected | reject |
| `LambdaMetafactory.altMetafactory` | Rejected | reject |
| `Object.clone` | README says reject; not re-probed here | treat as out |
| Runtime class loading | Out | out |
| `--admit` of non-`java.base` classes | Rejected | reject |
| `--lib` as a way to get collections | `--lib` disables default admit; collections still fail | reject |
| Spring Boot / `test.jar` / PetClinic | Unverified | unverified |
| Jackson, Gson, Guava, Picocli | Jars not present | unverified |
| Class-file major other than 61 and 65 | Major 99 currently accepted | must reject |
| Duplicate class names | Currently keeps the first | must reject |
| Malformed class files / truncated jars | Already rejected | reject |

## Documented runtime limits inside the subset

These are allowed only because they are written here:

- No garbage collector. Unreachable objects stay allocated.
- No finalizers.
- Identity hash is pointer bits, not a JVM hash.
- Native binaries are macOS arm64 Mach-O files linked against `libSystem`.

## Acceptance probes

Beta subset compliance is the conjunction of these checks on the release binary, JDK 21, `--no-default-jdk`:

**Must match JVM**

- `Hello`, `Hello.args`, class files 17 and 21
- `ArithNoDouble` arithmetic lines, `PrintDouble`, `Arrays`, `Switches`, `Oop`, `Clinit`
- `TryCatchFinally`, `CloseSide`, `Uncaught`, `NpeMessage` including NPE text
- `ConcatNull` (`concat(null)` throws; `"x"+null` is `"xnull"`)
- `SystemErrPrintln`
- `PrintThird`, `PrintThirdD`, `ConcatFloat`
- `Recursion` including caught `StackOverflowError`
- `UserMessageCaught`
- `IntValueOf`
- `FileCreate`
- phase-5 `--no-default-jdk` cases, `EnumProbe`, phase-6 small fixtures
- patched bastore-256 class prints `0`

**Must reject**

- `SyncRace` or any `monitorenter`
- `WorkerSimple` / `Thread.start`
- `StringFormat`
- `Assertions` with `-ea`
- `Modern` records until records are moved in by a later freeze
- `ServerPortSimple`
- `ArrayListOnly`, `HashMapOnly`
- `AltMeta`, `MethodHandleLdc`, `MhInvoke`
- class-file major 99
- duplicate class names from two inputs

Sources for the differential probes live under `docs/audit/beta/evidence/03-differential/src/` and `docs/audit/beta/evidence/04-runtime/`.

## What this freeze does not do

- It does not make the current compiler Beta-ready.
- It does not change compiler behavior.
- It does not authorize Spring, collections, threads, or sockets.
- CONDITIONAL GO still requires the **must fix** rows to match and the **must reject** rows to diagnose, then a re-audit.
