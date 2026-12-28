# Goals work — 2026-12-27

Host: macOS 27.3 arm64, Apple M1 Pro (10 cores), Swift 6.4.4, Apple Clang
21.0.0, Corretto/Amazon OpenJDK 21.0.11. Linux verification used the Apple
container runtime with Ubuntu 24.04, Swift 6.0.3, Clang 17 and OpenJDK
21.0.13; the x86_64 check cross-built the Swift compiler for
`x86_64-apple-macosx14.0` and ran the generated executable under Rosetta 2.

## 1. Compiler performance

Benchmarked the reachability/codegen/Clang-batching change (`9eacec4`)
against its parent `aa2c52c` using release compilers built from clean
worktrees, the `fixtures/core` `LangCore` classes (freshly compiled with
`--release 21`) and an edited copy with one changed method body. Five fresh
runs per case, `-O0`, pinned JDK 21.0.11.

Key medians (full table in [`docs/compiler-performance.md`](../../../../compiler-performance.md)):

| Case / phase | Before | After | Change |
|---|---:|---:|---:|
| Cold reachability | 4.094 s | 2.050 s | -50% |
| Cold codegen | 1.252 s | 1.560 s | +25% |
| Cold Clang objects | 8.772 s | 4.481 s | -49% |
| Cold total (stats) | 15.207 s | 9.182 s | -40% |
| Cold external wall | 15.281 s | 9.229 s | -40% |
| Edited-input wall | 6.605 s | 3.786 s | -43% |
| `--no-cache` wall | 14.673 s | 8.722 s | -41% |
| Peak RSS | 503 MB | 501 MB | ~0% |

Raw per-case results and provenance are under `benchmark/`.

## 2. Binary size

Investigated the pinned PetClinic executable: 1,004,911,344 bytes
(958.4 MiB; the v12 note rounds this to 962 MiB). `size -m`, `otool -l` and
`nm` showed 44% in `__text` at `-O0`, 21% in `__TEXT,__const`, 6.6% in
strings, and 20% (193.5 MiB) in `__LINKEDIT` with 927,012 symbols, a 101 MB
symbol-string table, a 48 MB export trie and 29 MB of chained fixups.

Added `-Wl,-no_exported_symbols -Wl,-x` to the existing Apple
`-Wl,-dead_strip` (and `-Wl,--gc-sections -Wl,-s -lm` on Linux) and included
the flags in the link stamp. Rebuilding the same PetClinic jar with the new
compiler produced 813,317,040 bytes (775.6 MiB), saving 191,594,304 bytes
(19.1%); `__LINKEDIT` fell from 202.9 MB to 7.2 MB, symbols from 927,012 to
222, and exports/fixups disappeared. The full PetClinic gate still passed.
Details are in [`docs/binary-size.md`](../../../../binary-size.md); before/
after size and otool outputs and stats are in this directory.

## 3. Continuous integration (PetClinic)

- `.github/workflows/petclinic.yml`: added nightly `schedule` (`0 6 * * *`),
  release compiler build, Gradle cache, `SPACEBOUND_BUILD=0` with the release
  binary, and always-uploaded evidence artifacts (stats/build/server logs).
- `scripts/check-petclinic-kotlin.sh`: honors `SPACEBOUND_BUILD=0` and
  `PETCLINIC_JAR` (for reusing a pinned built jar), traps server cleanup on
  failure, and keeps the full HTTP-surface regression checks.
- Local run of the updated gate with the pinned jar:
  `spacebound build exit 0`, `classes_loaded=37799`,
  `methods_reachable=213936`, `diagnostics=0`, `linked=True`, all HTTP
  checks passed, binary 813,317,040 bytes (`petclinic-gate-after.log`).
- Fixed current-tree build blockers that the clean gate exposed:
  `MethodHandleStatics.UNSAFE` for `MethodType$OffsetHolder`, admitting the
  nested `SerializedLambda$1`, and treating `sun/swing/` as an optional
  platform package for AWT serialization hooks.

## 4. Compatibility

- **Dynamic reflection:** implemented `Proxy.getProxyClass(ClassLoader,
  Class...)` with JVM-style validation (non-interface and repeated-interface
  `IllegalArgumentException`) and shared proxy class. Updated
  `fixtures/fwprobe/src/FwProxyClass.java` to compare against the JVM;
  `scripts/check-fwprobe.sh` now diffs it. `ok proxyclass` in host and Linux
  runs.
- **Networking:** a program-provided `java.net.spi.InetAddressResolverProvider`
  is now honored through `META-INF/services`; programs without one keep the
  built-in resolver hook (no `ServiceLoader` bloat). Added
  `fixtures/spring/resolver-src/Resolvers.java` and
  `fixtures/spring/src/Networks.java` (DatagramSocket, DatagramChannel,
  NetworkInterface enumeration/lookup/address binding). Both pass the JVM
  comparison in `scripts/check-spring.sh`.
- **Serialization interoperability:** `TreeSet`/`TreeMap` with a serializable
  comparator now write and restore the comparator and ordering
  (`SerializationHooks` compares with the JVM); a non-serializable comparator
  throws `NotSerializableException` naming its class as on the JVM
  (`SerializationLimits`). Updated `runtime/java/java/io/Object*Stream.java`
  and recompiled `runtime/classes`.
- Related reflection/runtime fixes: `MethodHandleStatics.UNSAFE`,
  `SerializedLambda$1` admission (with its reflection lookup body not
  widening the reachability graph), and Linux-safe runtime headers/stack
  helpers.

## 5. Portability

- Linux arm64: compiler builds and runs; runtime C fixes for `_GNU_SOURCE`,
  `xlocale.h`, glibc xattr signatures, pthread stack bounds, macro name
  collisions (`unix`/`linux`), and `long long` prototypes; linker `-lm` for
  math symbols. Swift 6.0 compatibility fix in `FrameworkRules.swift` and a
  POSIX `write(2)` stderr helper in `Sources/Driver/StandardError.swift`.
- Verified on Linux arm64 (`linux/checks.log`, `linux/swift-test.log`,
  `linux/compat.log`): version, Hello World, phase-4 (7/7), phase-8 (all
  cache/parity checks), serialization (all three), framework probe (14/14
  including proxyclass), resolver/network fixtures matching the JVM, and the
  full unit suite (`swift test`: 162 tests, status 0).
- Host release gates after the changes: `host-spring-final.log` (`SPRING
  PASSED`, 245 ok lines including Resolvers/Networks and the size check after
  symbol stripping), `host-fwprobe.log` (`FWPROBE PASSED`), and
  `host-serialization.log` (`SERIALIZATION PASSED`).
- macOS x86_64: `swift build --triple x86_64-apple-macosx14.0 -c release`
  produced a working x86_64 compiler (runs under Rosetta) and, with an
  x86_64-targeting Clang wrapper, a Mach-O x86_64 Hello executable that runs
  and prints `hi` (`portability-x86.txt`).
- Added `.github/workflows/linux.yml` for Ubuntu 24.04 + Swift 6.0 noble +
  OpenJDK 21, running release build, unit tests and the portable gates.
  Details in [`docs/portability.md`](../../../../portability.md).
