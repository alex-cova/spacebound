# 02 — Java compatibility matrix

Statuses: **VERIFIED_MATCH**, **VERIFIED_MISMATCH**, **VERIFIED_REJECT**, **VERIFIED_CRASH**, **UNVERIFIED**.  
A row is VERIFIED only after compile+run or an explicit reject diagnostic.  
Default compile flags unless noted: release compiler, `--no-default-jdk`, `--release 17` class files, JDK 21 to run JVM.

## Language and bytecode

| Feature | Status | Evidence | Limitations |
|---|---|---|---|
| Hello World, args | VERIFIED_MATCH | `Hello`, `Hello.args` | |
| Class files 17 / 21 / 25 | VERIFIED_MATCH | `Hello.release21`, `Hello.release25` | Hello only |
| Integer overflow wrap | VERIFIED_MATCH | `ArithNoDouble` printed overflow before later crash | |
| Int `/` `%` by zero | VERIFIED_MATCH | `ArithNoDouble`, `NpeMessage` | |
| NaN / Inf println | VERIFIED_MATCH | `PrintDouble` | Concat of NaN crashed in `ConcatFloat` |
| Float/double decimal print | VERIFIED_MISMATCH | `PrintThird` `0.33333334` vs `0.333333343`; `PrintThirdD` extra digit | |
| Arrays, AIOOBE, NPE, ArrayStore | VERIFIED_MATCH | `Arrays` | Messages for AIOOBE matched |
| `tableswitch`/`lookupswitch`/string switch | VERIFIED_MATCH | `Switches` | |
| Recursion fib | VERIFIED_MATCH | `Recursion` printed `fib=55` | |
| Stack overflow | VERIFIED_CRASH | JVM `StackOverflowError`; native exit -11 | |
| `bastore` without `i2b` of 256 | VERIFIED_MISMATCH | patched class: JVM 0, native 256 | javac normally inserts `i2b` |
| `multianewarray` | VERIFIED_MATCH | phase5 `multi2d`, `feature.probe.MultiDimProbe` | |
| `wide` locals | VERIFIED_MATCH | `WideLocalsProbe` | |
| long switches | VERIFIED_MATCH | `LongSwitchProbe` | |
| `ldc` MethodHandle / MH invoke | VERIFIED_REJECT | unloaded `java/lang/invoke/MethodHandles` | |
| `altMetafactory` | VERIFIED_REJECT | `unsupported invokedynamic bootstrap` | |
| Malformed magic / truncated class / truncated jar | VERIFIED_REJECT | follow-up malformed logs | |
| Class major 99 | VERIFIED_MATCH | accepted and printed `hello` | No version gate |

## OOP

| Feature | Status | Evidence |
|---|---|---|
| Constructors, inheritance, override, overload | VERIFIED_MATCH | `Oop` |
| Interfaces, default methods | VERIFIED_MATCH | `Oop` |
| Nested / local / anonymous | VERIFIED_MATCH | `Oop` |
| `<clinit>` order | VERIFIED_MATCH | `Clinit` |
| Failed `<clinit>` then `NoClassDefFoundError` | VERIFIED_MATCH | `Clinit` |
| Static call skipping JDK `<clinit>` | UNVERIFIED | Source `staticCallInitializes`; no isolated JDK clinit probe succeeded |

## Exceptions

| Feature | Status | Evidence |
|---|---|---|
| try/catch/finally | VERIFIED_MATCH | `TryCatchFinally` native stdout matched JVM |
| Implicit NPE/AIOOBE | VERIFIED_MATCH | `NpeMessage` exit 0; AIOOBE/div messages match; **NPE message native `null`** |
| try-with-resources user `close()` | VERIFIED_MATCH | `CloseSide` |
| Uncaught `RuntimeException` trace/exit | VERIFIED_MATCH | `Uncaught` |
| User `getMessage` | VERIFIED_MISMATCH | `UserMessageCaught` native `null` |
| `addSuppressed` / `getSuppressed` | UNVERIFIED | `SuppressedCaught` rejected (`unloaded RuntimeException`); source discards suppressed |
| Worker throw vs `join` | VERIFIED_MISMATCH | JVM continues after join; native exits 1 as main |

Note: `ExceptionsCaught` native reject is itself a compatibility gap for constructing `RuntimeException` in that program; `Uncaught` shows `throw new RuntimeException("…")` can compile. Treat TWR+`new RuntimeException` as **VERIFIED_REJECT** for that source shape.

## Modern Java

| Feature | Status | Evidence |
|---|---|---|
| Records (`toString`/`equals`/accessors) | VERIFIED_CRASH | `Modern` abort before stdout |
| Enums | VERIFIED_MATCH | phase6 `EnumProbe` |
| Sealed / pattern / `typeSwitch` | UNVERIFIED | `Modern` crashed on record print before switch lines |
| Lambdas | VERIFIED_MATCH | phase5 `lambdahooks`, `Oop`/`WorkerSimple` lambdas |
| Method refs | UNVERIFIED | `Modern` crashed earlier |
| `invokedynamic` string concat | VERIFIED_MATCH | `Modern` did not reach concat; `ConcatNull` ` "x"+null ` printed `xnull` matching JVM |
| Closed-image reflection / `Class.forName` / `Proxy` | VERIFIED_MATCH | all 16 phase6 small fixtures |

## Concurrency

| Feature | Status | Evidence |
|---|---|---|
| `synchronized` mutual exclusion | VERIFIED_MISMATCH | `SyncRace` |
| `volatile` publication | UNVERIFIED | `VolatilePub` rejected (`Thread.onSpinWait`); `VolatileSimple` matched after `join` only |
| `Thread.currentThread` on worker | VERIFIED_MISMATCH | `WorkerSimple` |
| `threadId`/`getId` | VERIFIED_MISMATCH | features `thr:tid 1` vs `3`; `getId` probes rejected |
| `wait`/`notify` | VERIFIED_REJECT | `Object.notify` no implementation; default admit then fails compiling `Thread` |
| `Thread.interrupt` | VERIFIED_REJECT | `isInterrupted` unloaded `Thread` |
| `AtomicInteger` CAS under two threads | VERIFIED_MISMATCH | lost updates |

## Stdlib / driver

| Feature | Status | Evidence |
|---|---|---|
| `System.out.println` | VERIFIED_MATCH | many probes |
| `System.err.println` | VERIFIED_MISMATCH | writes stdout |
| `java -ea` assertions | VERIFIED_MISMATCH | native `desired=false`, assert passed |
| `String.concat(null)` | VERIFIED_MISMATCH | |
| `String.format` | VERIFIED_MISMATCH | returns format string |
| `Integer.valueOf` | VERIFIED_REJECT | unloaded `Integer` (`isStatic: false` app-build check) |
| `new Integer` | VERIFIED_REJECT | unloaded `Integer` |
| `new String(...)` | VERIFIED_REJECT | diagnostic to use literals/concat |
| `ArrayList`/`HashMap` default admit JDK 21 | VERIFIED_REJECT | missing inner classes |
| File `createTempFile`+`delete` | VERIFIED_MATCH | `FileCreate` |
| File `exists`/`deleteOnExit` | VERIFIED_REJECT | unloaded/unimplemented `File` methods |
| `BufferedReader` >1024 line | UNVERIFIED | `BufSimple` rejected on `File` |
| `WeakReference` | VERIFIED_REJECT | `new WeakReference` no implementation; default admit fails `Reference` clinit |
| `instanceof Class` on `Object` | VERIFIED_MATCH | `InstanceofClass` |
| `getClass` on `AtomicLong`/`FileReader`/`BufferedReader` | VERIFIED_CRASH/NPE | native NPE; JVM returns names |
| `--admit` non-`java.base` | VERIFIED_REJECT | logging Logger |
| `--lib` disables default slice | VERIFIED_REJECT | `CollectionsApp --lib tiny` |
| Spring Boot `test.jar` | UNVERIFIED | jar absent, GitHub 404 |
| Jackson/Gson/Guava/Picocli | UNVERIFIED | jars not on this machine |
| PetClinic | UNVERIFIED | optional script not run |
