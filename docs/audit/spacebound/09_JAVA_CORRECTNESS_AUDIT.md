# 09 — Java correctness audit

Audited commit `06b6e5d8`, JDK 21 (Corretto), macOS arm64. Details of each finding are in [15_FINDINGS.md](15_FINDINGS.md).

52 of 73 differential programs match the JVM in every mode. The other 21 differ in every mode they ran in, so none of the bugs they found depends on the optimization level or on GC stress. The worst results are silent: wrong `Math.pow` values and three cache or pack miscompilations.

## Method

- **Oracle.** The JVM. Each program is compiled with `javac --release 21` and run twice on the JVM to check that it is deterministic. The native program must give the same stdout, stderr and exit status, byte for byte. Nothing is normalized.
- **Modes.** `default` (no flag: `-O0` with stack allocation), `dev` (`--dev`), `release` (`--release`, which is `-O2`) and `javair-release` (`--java-ir --release`). Builds use `--no-cache`. Seven programs add `--reflection=full` and one adds `--reflection=app`.
- **GC stress.** The `default` binary runs again with `SPACEBOUND_GC_STRESS=200`. It collects every 200 allocations, moves objects and overwrites freed memory (`docs/garbage-collection.md:38`).
- **Warm cache.** [warm_cache.py](evidence/regression-tests/java-semantics/warm_cache.py) builds 16 passing programs twice with one cache per mode. It also builds a program, edits it and reverts it into the same output. All 140 runs matched.
- **Separate harnesses.** 600-character names, cached and pack builds across edits, and the PetClinic HTTP gate.

## Results

Each cell counts the programs that match the JVM out of the programs run. The warm-cache column covers all four modes. [CHECKLIST.md](evidence/regression-tests/java-semantics/CHECKLIST.md) maps single checklist items to programs.

| Checklist area | default | dev | release | javair-release | GC stress | warm cache | Findings |
|---|---|---|---|---|---|---|---|
| Arithmetic, floating point, conversions, char, boxing | 5/8 | 5/8 | 5/8 | 5/8 | 5/8 | 2/2 | [JAVA-002](15_FINDINGS.md#java-002) |
| Objects, dispatch, identity, casts, generics, records, enums | 7/7 | 7/7 | 7/7 | 7/7 | 7/7 | 1/1 | |
| Class initialization, also concurrent and failed | 4/4 | 4/4 | 4/4 | 4/4 | 4/4 | 1/1 | |
| Arrays, arraycopy | 2/3 | 2/3 | 2/3 | 2/3 | 2/3 | 1/1 | [JAVA-004](15_FINDINGS.md#java-004), [JAVA-005](15_FINDINGS.md#java-005) |
| Exceptions, stack traces, uncaught, deep recursion | 8/13 | 8/13 | 8/13 | 8/13 | 8/13 | 2/2 | [JAVA-005](15_FINDINGS.md#java-005), [JAVA-012](15_FINDINGS.md#java-012) |
| Strings, charsets, locale, collections, library loops | 5/7 | 5/7 | 5/7 | 5/7 | 5/7 | 3/3 | [JAVA-004](15_FINDINGS.md#java-004) |
| Lambdas, string concat, switches, method handles, VarHandle | 4/5 | 4/5 | 4/5 | 4/5 | 4/4 | 1/1 | [JAVA-008](15_FINDINGS.md#java-008) |
| Reflection, `Class.forName` | 4/7 | 4/7 | 4/7 | 4/7 | 4/7 | not run | [JAVA-003](15_FINDINGS.md#java-003), [JAVA-009](15_FINDINGS.md#java-009) |
| Dynamic proxies, annotations | 0/4 | 0/4 | 0/4 | 0/4 | 0/4 | not run | [JAVA-006](15_FINDINGS.md#java-006), [JAVA-007](15_FINDINGS.md#java-007) |
| Threads, monitors, memory model, interruption | 3/3 | 3/3 | 3/3 | 3/3 | 3/3 | 2/2 | |
| Optimizer: order, side effects, null checks, floats, identity | 10/10 | 10/10 | 10/10 | 10/10 | 10/10 | 3/3 | |
| `finalize()` and reference objects | 0/2 | 0/2 | 0/2 | 0/2 | 0/2 | not run | [JAVA-010](15_FINDINGS.md#java-010) |
| **Total** | **52/73** | **52/73** | **52/73** | **52/73** | **52/72** | **16/16** | |

| Separate harness | Builds | Result | Findings |
|---|---|---|---|
| 600-character names | default, release, java-ir release, full, app, dev with full | All six differ | [JAVA-011](15_FINDINGS.md#java-011) |
| Cached and pack builds | default | Three of three output cases are wrong | [CACHE-008](15_FINDINGS.md#cache-008), [ARCH-005](15_FINDINGS.md#arch-005), [CODEGEN-001](15_FINDINGS.md#codegen-001) |
| PetClinic gate | default with `--reflection=app` | The root page differs; other checks pass | [JAVA-013](15_FINDINGS.md#java-013) |

The cache harness has a fourth failing case, `strip-length-env`. It reuses a stale object but does not check output ([CACHE-009](15_FINDINGS.md#cache-009)).

## Silent wrong results

The program runs on with another answer and reports nothing.

| Finding | Priority | What goes wrong | Source |
|---|---|---|---|
| [JAVA-002](15_FINDINGS.md#java-002) | P0 | `Math.pow(1, NaN)` and `pow(±1, ±∞)` return 1.0 instead of NaN. | `Sources/Codegen/Codegen.swift:7177`, `runtime/spacebound_runtime.c:23061` |
| [CACHE-008](15_FINDINGS.md#cache-008) | P0 | After a series of edits that ends in an undo, a cached build prints 0 where the JVM prints 2. | `Sources/Driver/ModuleObjectIndex.swift:303` |
| [ARCH-005](15_FINDINGS.md#arch-005) | P0, partly fixed | An interface gains a superinterface, and a lambda in a cached build is still not an `instanceof` it. | `Sources/Driver/ModuleObjectIndex.swift:58` |
| [CODEGEN-001](15_FINDINGS.md#codegen-001) | P0 | With a pack made from the project, a library method runs although the application overrides it. | `Sources/Codegen/Codegen.swift:385` |
| [JAVA-010](15_FINDINGS.md#java-010) | P2 | A weak reference to an object with `finalize()` stays set and can return a finalized object. | `runtime/spacebound_runtime.c:31129` |
| [JAVA-007](15_FINDINGS.md#java-007) | P2 | A proxy passes an undeclared checked exception through without wrapping it. | `runtime/spacebound_runtime.c:18532` |
| [JAVA-009](15_FINDINGS.md#java-009) | P3 | `Class.forName` accepts `java/lang/String`, and accepts `int` once a primitive class was used. | `runtime/spacebound_runtime.c:6557` |
| [JAVA-005](15_FINDINGS.md#java-005) | P3 | Some exception messages differ and stack traces lack JDK frames, against `README.md:24`. | `runtime/spacebound_runtime.c:5735` |

### Unresolved: PetClinic root page

[JAVA-013](15_FINDINGS.md#java-013) (P2): the native page links versioned webjar URLs and the JVM page links versionless ones. It is not yet shown to be a compiler bug. A saved run on this machine shows the JVM alone rendering both forms, depending on whether the request arrives during startup. Fetch both pages after startup before tracing resource lookup (`runtime/spacebound_runtime.c:7886`).

## Loud failures

| Finding | Priority | What fails | Source |
|---|---|---|---|
| [JAVA-012](15_FINDINGS.md#java-012) | P1 | `Arrays.deepEquals`, `deepHashCode` and `deepToString` segfault where the JVM throws `StackOverflowError`. | `runtime/spacebound_runtime.c:28247` |
| [JAVA-006](15_FINDINGS.md#java-006) | P1 | `getAnnotationsByType` on a repeated annotation throws `AnnotationFormatError`. | `runtime/spacebound_runtime.c:32063` |
| [JAVA-003](15_FINDINGS.md#java-003) | P2 | `Class.forName` of a constant name can throw `ClassNotFoundException`. Code that catches it takes the "absent" branch silently. | `Sources/Analysis/Reachability.swift:2753` |
| [JAVA-004](15_FINDINGS.md#java-004) | P2 | `String.getChars` throws `IndexOutOfBoundsException`, so a `catch` of `StringIndexOutOfBoundsException` misses it. | `runtime/spacebound_runtime.c:28413` |
| [JAVA-008](15_FINDINGS.md#java-008) | P2 | The build fails on a `VarHandle` get whose result is unused. | `Sources/Codegen/VarHandleHooks.swift:254` |
| [JAVA-011](15_FINDINGS.md#java-011) | P3 | Reflection and annotation reads fail for names longer than about 510 characters. | `runtime/spacebound_runtime.c:17961` |

## Permitted or documented differences

These are not findings.

- `Math.tan`, `Math.exp` and `Math.pow` differ by 1 ulp in PrimMath, which the `Math` javadoc permits. The `pow` cases in JAVA-002 are not permitted.
- `finalize()` does not run for objects made by `clone()` or reflection (`docs/garbage-collection.md:27`).
- `native.encoding`, `stdout.encoding` and `stderr.encoding` are always UTF-8 (`docs/portability.md:60`).
- There is no heap limit by default, so a huge allocation succeeds where the JVM throws `OutOfMemoryError` (`docs/garbage-collection.md:23`).
- `hashCode` of an annotation with class or enum members differs, because identity hash codes are unspecified.
- Empty array members of an annotation are cloned, where the JDK shares them.
- `getDeclaredMethods` can list overloads in another order (`docs/known-gaps.md:143`).
- Known gaps lists these as open, and they were not checked here: `toLowerCase()` and `toUpperCase()` ignore a Turkish, Azeri or Lithuanian default locale (`docs/known-gaps.md:140`), and `jar:` resource URLs are missing (`docs/known-gaps.md:138`).

Seen once: in one of 91 GC-stress runs of FinalizeWeak, on a loaded machine, a phantom reference was not enqueued within 3 s. It did not recur.

## Not tested

- Linux, on x86_64 or arm64.
- x86_64 on macOS (the Rosetta cross-build).
- JDK 22 to 27, which the compiler also accepts (`README.md:36`). [JAVA-001](15_FINDINGS.md#java-001), a difference between JDK builds, was not checked by these programs.
- Class files from compilers other than `javac --release 21`. PetClinic, written in Kotlin, is the exception.
- `--dev -O2`, `--release -O0`, and `--java-ir` without `--release`.
- GC stress outside the `default` build, other stress intervals, `SPACEBOUND_GC_VERIFY` and `SPACEBOUND_MAX_HEAP`.
- `spacebound lib`, `swift` and `watch`, and `pack` beyond the override case.
- Sockets, file I/O, processes, XML, serialization streams, `Unsafe` and `getResource`. No differential program calls them. The repository's gates cover some and are not part of this matrix.
- Features that the README lists as out of scope, such as runtime class definition (`README.md:269`).
- Rare races. Each concurrency program ran once per mode.
- Cache soundness in general. The warm-cache check passed while CACHE-008 and ARCH-005 were present, because its one edit sequence does not reach them.

## Regression programs

Paths are under [evidence/regression-tests/](evidence/regression-tests/). Single names are files in `java-semantics/src/`.

| Finding | Program that fails | Also shows it |
|---|---|---|
| JAVA-002 | `MathPowSpecials.java` | MathSpecials, PrimMath |
| JAVA-003 | `ForNameInit.java` | |
| JAVA-004 | `StringGetCharsException.java` | Strings1, JdkExceptions |
| JAVA-005 | `IntrinsicNpeAndFrames.java` | NpeMessages, NpeMessagesG, ThrowableCorners, JdkExceptions |
| JAVA-006 | `RepeatableAnnotations.java` | Annotations2 |
| JAVA-007 | `ProxyUndeclaredThrowable.java` | Proxies |
| JAVA-008 | `VarHandleDiscardedResult.java` | |
| JAVA-009 | `ForNamePrimitiveName.java` | ReflectMeta |
| JAVA-010 | `WeakRefToFinalizable.java` | FinalizeWeak |
| JAVA-011 | `java-semantics/long-names/run.py` | |
| JAVA-012 | `ArraysDeepEqualsCycle.java` | |
| JAVA-013 | `scripts/check-petclinic-kotlin.sh`; no small program yet | |
| CACHE-008 | `cache-staleness/run.py`, case `field-layout-undo` | |
| ARCH-005 | `cache-staleness/run.py`, case `lambda-interface` | |
| CODEGEN-001 | `cache-staleness/run.py`, case `pack-override` | |

The docstring of `cache-staleness/run.py` still calls the first and third cases ARCH-009 and ARCH-010. The IDs in this table are current.

```sh
cd docs/audit/spacebound/evidence/regression-tests
python3 java-semantics/run.py --sb <spacebound> --java-home <jdk21> --work <dir> --programs MathPowSpecials
python3 java-semantics/long-names/run.py --sb <spacebound> --java-home <jdk21> --work <dir>
python3 cache-staleness/run.py --sb <spacebound> --jdk <jdk21> --work <dir> lambda-interface
```
