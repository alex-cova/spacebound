# 09 — Implementation roadmap

Dependency-aware. Do not start P1 marketing work before P0 correctness.

## P0 correctness

### T1 — `bastore`/`castore`/`sastore` narrowing
- **Evidence:** B1, `Codegen.swift` ~4411
- **Files:** `Sources/Codegen/Codegen.swift`
- **Tests:** patched class storing 256/65536; JVM 0
- **DoD:** native matches JVM for un-narrowed stores

### T2 — `String.concat(null)` throws NPE
- **Evidence:** B2, `spacebound_runtime.c` ~1289, concat codegen
- **Files:** runtime + `Codegen.swift`
- **Tests:** `ConcatNull`
- **DoD:** native throws NPE, does not print `xnull`

### T3 — `String.format` implements arguments or rejects
- **Evidence:** B3
- **Files:** `spacebound_string_format0`, format-closure
- **Tests:** `StringFormat`
- **DoD:** `%s`/`%d` match JVM or build fails with a diagnostic

### T4 — `System.err` writes stderr
- **Evidence:** B4, `Codegen.swift` ~2704
- **Files:** codegen + runtime PrintStream
- **Tests:** `SystemErrPrintln`
- **DoD:** stdout/stderr split matches JVM

### T5 — float/double concat must not crash; formatting
- **Evidence:** B9, `PrintThird`
- **Files:** string concat / `valueOf` for F/D
- **Tests:** `ConcatFloat`, `PrintThird`
- **DoD:** no SIGSEGV; decimal text matches JVM or documented

### T6 — stack overflow becomes `StackOverflowError`
- **Evidence:** B10
- **Files:** runtime / codegen stack checks
- **Tests:** `Recursion`
- **DoD:** catchable error, not SIGSEGV

### T7 — record `toString` / omitted vtable slots
- **Evidence:** B11
- **Files:** codegen layout, `ObjectMethods` bootstrap
- **Tests:** `Modern`
- **DoD:** `Modern` stdout matches JVM

### T8 — atomic CAS and object headers
- **Evidence:** B12
- **Files:** `spacebound_runtime.c` atomic and reader allocators
- **Tests:** `AtomicCas`, `BuiltinHeaders`
- **DoD:** CAS loop reaches 200000; `getClass` works

### T9 — thread identity
- **Evidence:** B6, features `thr:tid`
- **Files:** `spacebound_current_thread`, thread id
- **Tests:** `WorkerSimple`
- **DoD:** worker currentThread is not main

### T10 — `ServerSocket` honors port
- **Evidence:** B7
- **Files:** `spacebound_server_socket_init`
- **Tests:** `ServerPortSimple`
- **DoD:** `getLocalPort()==18081`

### T11 — exception messages
- **Evidence:** B8, NPE `getMessage` null
- **Files:** `spacebound_exception_get_message`
- **Tests:** `UserMessageCaught`, `NpeMessage`
- **DoD:** messages match JVM for user exceptions and NPE

## P0 product gates

### T12 — default admit collections closure
- **Evidence:** B14
- **Files:** `OpenJDK.swift`, hierarchy shells
- **Tests:** `ArrayListOnly`, `HashMapOnly` on JDK 21 and 27
- **DoD:** both programs match JVM with default admit

### T13 — `runBuild` passes real `isStatic` into `isIntrinsic`
- **Evidence:** `IntValueOf` reject; `Build.swift` 198/226/318
- **Files:** `Sources/Driver/Build.swift`
- **Tests:** `IntValueOf --no-default-jdk`
- **DoD:** `Integer.valueOf` works without admitting Integer bytecode

### T14 — host JDK without jmods
- **Evidence:** B13
- **Files:** README, driver error text
- **DoD:** quick-start either works or README states jmod JDK + `--jdk`/`--no-default-jdk`

### T15 — `swift test` / `ci.sh` green
- **Evidence:** missing `test.jar`, InventoryModeTests
- **Files:** tests, CI, fixture acquisition
- **DoD:** documented command exits 0

## P1

- T16 monitors: implement or reject `synchronized` with a diagnostic (today silent no-op)
- T17 `WeakReference` honest reject or GC
- T18 class-file version gate
- T19 duplicate class hard error
- T20 restore or unlink README docs; fix GitHub URL; add LICENSE
- T21 phase8 object count; phase5 JDK matrix; phase9 JDK pin

## P2/P3

See `08_BETA_SCOPE.md`. GC, JMM, method handles, Spring.
