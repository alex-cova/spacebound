# Java semantics checklist

Commit 06b6e5d8, JDK 21 (Corretto), macOS arm64. The JVM is the oracle.
"Match" means every listed program printed the same bytes and exit status in the
`default`, `dev`, `release`, `javair-release` and GC-stress runs. Findings are in
`../../findings/java.toml`. Programs in **bold** were added for this checklist.

## Coverage

| Item | Programs | Result |
|---|---|---|
| Overflow, shifts, narrowing, division, remainder | PrimInt, OptFold, OptMisc, **OptLoops**, **MathSpecials** | Match, except JAVA-002 in MathSpecials |
| Floating point, NaN, -0.0, infinity | PrimFloat, PrimMath, OptMisc, **MathSpecials**, **MathPowSpecials**, **OptLoops**, **StringArraysFuzz** | **JAVA-002** (`Math.pow`). `Math.tan/exp/pow` differ by 1 ulp, which the spec permits |
| Conversions | PrimInt, PrimFloat, **NumberText**, **OptLoops** | Match |
| boolean, char | PrimInt, **CharProps**, **CharsetRoundtrip** | Match |
| Allocation, constructors, overriding | ObjModel, EscapeProbe, **ObjectBridges** | Match |
| Virtual and interface dispatch, default methods | ObjModel, Dispatch2, **ObjectBridges** | Match |
| Field hiding, statics | ObjModel, Dispatch2 | Match |
| Identity, equals/hashCode | ObjModel, ObjClass, EnumsRecords, OptMisc, **ObjectBridges** | Match |
| instanceof, checkcast | ObjModel, Generics | Match |
| getClass, clone | ObjClass, **ReflectMeta** | Match (ReflectMeta: JAVA-009 only) |
| Initialization order, static initializers, exactly once | InitOrder, InitOrder2 | Match |
| Recursive and failed initialization | InitOrder, InitFail, OptGuards, **InitConcurrent** | Match |
| Concurrent initialization, reflective triggers | **InitConcurrent**, **MethodHandles1** | Match |
| Array bounds, null, covariance, ArrayStoreException | Arrays1, OptEval, **OptLoops**, **JdkExceptions** | Match (JdkExceptions: JAVA-004, JAVA-005) |
| Multidimensional and primitive arrays, arraycopy | Arrays1, InitOrder2, **JdkExceptions**, **StringArraysFuzz** | Match (JdkExceptions differs on other lines) |
| Propagation, catch order, finally, nested, rethrow | Exceptions1, ControlFlow, **OptTryState**, **Callbacks** | Match |
| try-with-resources, suppressed | Exceptions1, **Callbacks**, **ThrowableCorners** | Match (one ThrowableCorners line is in JAVA-005) |
| Stack traces, uncaught exceptions | StackTraces, UncaughtMain, UncaughtThread, ExitHook, **ThrowableCorners**, **IntrinsicNpeAndFrames** | **JAVA-005** (messages, JDK frames of C replacements) |
| Deep recursion, StackOverflowError | Exceptions1, **DeepRecursion**, **ArraysDeepEqualsCycle** | **JAVA-012** (segfault in `Arrays.deep*`) |
| JDK exception classes and messages | Strings1, Builders, **JdkExceptions**, **StringGetCharsException** | **JAVA-004** (`getChars`), JAVA-005 |
| invokedynamic, StringConcatFactory | Concat, Lambdas, Switches, EnumsRecords | Match |
| LambdaMetafactory | Lambdas | Match |
| Method handles, VarHandle | **MethodHandles1**, **VarHandleDiscardedResult** | **JAVA-008** (ignored `get` result fails the build) |
| Bridge and synthetic methods, generic erasure | Generics, **ReflectMeta**, **ObjectBridges** | Match |
| Switches | Switches | Match |
| Boxing | Boxing | Match |
| Reflection | Reflect1, ForName*, **ReflectMeta**, **ForNamePrimitiveName** | **JAVA-003** (constant `forName`), JAVA-009 |
| Dynamic proxies | **Proxies**, **ProxyUndeclaredThrowable** | **JAVA-007** |
| Annotations | Reflect1, **Annotations2**, **RepeatableAnnotations** | **JAVA-006** (repeated annotations) |
| volatile, monitors, synchronized | Concurrency1, ControlFlow, **MemoryModel**, **OptSync** | Match |
| Atomics, ThreadLocal | Concurrency1, **MethodHandles1**, **VirtualThreads** | Match |
| Memory model, safe publication | **MemoryModel** (Dekker, message passing, final fields, double-checked locking) | Match |
| Interruption | Concurrency1, **MemoryModel**, **VirtualThreads** | Match |
| Optimizer: evaluation and exception order | OptEval, StackOps, **OptTryState** | Match |
| Optimizer: side effects, null checks | OptMisc, OptFold, OptGuards, **OptTryState** | Match |
| Optimizer: class initialization | OptGuards, OptInline, **InitConcurrent** | Match |
| Optimizer: float semantics | OptMisc, **OptLoops** | Match |
| Optimizer: identity, synchronization | EscapeProbe, OptMisc, **OptSync** | Match |
| finalize() and WeakReference with System.gc() | **FinalizeWeak**, **WeakRefToFinalizable** | **JAVA-010** |
| 600-character names: getMethod parameter, annotation enum value, implemented interface | **long-names/** (`long-names/run.py`) | **JAVA-011** |
| Locale.getDefault() and default charset | **LocaleCharset**, **CharsetRoundtrip** | Match under `en_US.UTF-8`; see below for other locales |
| BigInteger, checksums, digests, AES (C or CPU-instruction loops) | **NativeLoops** | Match |
| Warm cache, edit and rebuild | **warm_cache.py** (`warm-cache-results.txt`) | Match |

## Verdicts on the first run's mismatches

| Program | Verdict |
|---|---|
| ForNameInit | Bug, JAVA-003 |
| NpeMessages, NpeMessagesG | Bug, JAVA-005 |
| PrimMath | Bug on the `pow(1, NaN)` line, JAVA-002. The other lines are 1 ulp in `Math`, permitted |
| Strings1 | Bug, JAVA-004 |

## Differences that are not findings

- `finalize()` does not run for objects made by `clone()` or reflection
  (`docs/garbage-collection.md:27`, last-but-one lines of FinalizeWeak).
- `native.encoding`, `stdout.encoding` and `stderr.encoding` are always UTF-8. With
  `LC_ALL=C` or an ISO-8859-1 locale the JVM prints `?` for other characters and the
  native program prints UTF-8 (`docs/portability.md:60`; LocaleCharset run by hand).
  The default locale matched under `fr_FR`, `tr_TR`, `ja_JP` and an empty `LANG`.
- No heap limit by default: `new long[Integer.MAX_VALUE]` succeeds natively, where the
  JVM throws `OutOfMemoryError` (`docs/garbage-collection.md:23`).
- `hashCode` of an annotation with class or enum members differs, because identity
  hash codes are not specified. Equal annotations have equal hashes.
- Empty array members of an annotation are cloned natively and shared by the JDK.
- `getDeclaredMethods` order (`docs/known-gaps.md`).
- Once in 91 GC-stress runs of FinalizeWeak, on a loaded machine, the phantom
  reference was not enqueued within 3 s. 90 reruns did not reproduce it.

## Running

    run.py --sb <spacebound> --java-home <jdk21> --work <dir>
    long-names/run.py --sb <spacebound> --java-home <jdk21> --work <dir>
    warm_cache.py --sb <spacebound> --java-home <jdk21> --work <dir> --programs A,B

`results-extra.tsv` holds the run of the added programs: 16 pass in every mode and 16
differ, each on a finding above or a difference in the previous section.
