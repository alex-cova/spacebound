# Known gaps

What the listed gaps did when each was probed against JDK 21 on macOS arm64, 2026-12-29, at `origin/main` c728d85, the baseline before phases 1 and 2 below; current `main` includes those fixes.
A probe is one small program compared with the JVM, so "matches" covers only what it called.

## Already matched before this work

`BigInteger` random and prime numbers, `SHA1PRNG`, `AsynchronousFileChannel`, `DatagramChannel` with a `Selector`
(superseded in the historical v12 rows by its post-freeze status note), `Object.clone` of the collections tried, number and date
formatting for `nl`, `ru`, `ar`, `hi`, `tr` and `th`, the speed of repeated `Matcher.find` (200,000 matches in 20 ms),
`loadLibrary` of a missing library, `dumpAllThreads` having frames. `SecureDirectoryStream` is not offered by the JVM on
macOS either.

## Fixed in phase 1

| Gap | Checked by |
|---|---|
| Case rules of `tr`, `az` and `lt` | `CaseMapping` |
| An interrupt did not close a blocked channel or wake a selector | `Interrupts` |
| `Files.probeContentType` aborted | `LibraryGaps` |
| `NumberFormat` and `DecimalFormatSymbols.getAvailableLocales` failed to link | `LibraryGaps` |
| `Package.isSealed` was false for a sealed jar | `Sealing` |
| XML signatures failed to build | `XmlSignatures` |

All are programs of `fixtures/javabase`, run by `scripts/check-javabase.sh`. Linux has not been run.

## Fixed in phase 2

TLS is now the JDK's own `SunJSSE` in place of Secure Transport and OpenSSL: TLS 1.3, servers, client certificates,
`SSLEngine` tasks and the key store properties (`scripts/check-https.sh`, `OwnServer`). AES-CTR/GCM and GHASH run with
processor instructions (`AesModes`). Certificates installed only in the operating system are no longer trusted.

One run of each, a 52 MB download from a local server on an M1 Pro:

| | Handshake | Transfer | Binary |
|---|---|---|---|
| System TLS, `-O2` (before) | 16 ms | 76 ms | 13.7 MB |
| JSSE, `-O2` | 44 ms | 80 ms | 21.9 MB |
| System TLS, `-O0` (before) | 47 ms | 143 ms | 20.6 MB |
| JSSE, `-O0` | 319 ms | 741 ms | 34.3 MB |

ChaCha20-Poly1305 and AES-CBC have no native loop, so they are slow.

The four loops of `BigInteger` that RSA spends its time in run as C (`runtime/crypto/bigint.c`). Ten handshakes with
RSA-2048 in one program on an M1 Pro, before and after: the first fell from 110 to 81 ms at `-O0` and from 16 to 12 ms
at `-O2`, and each later one from 33 to 5 ms and from 4 to 1 ms.

## Fixed in the incremental and runtime pass (2026-12-29)

- Reachability summaries and format-collection caches append body edits to
  small `.delta` sidecars instead of rewriting their 13–44 MiB base files;
  deltas compact back at 1 MiB or 4,096 entries. LangCore's post-edit summary
  save fell from 37 ms to 0.4 ms, with the base `.bin` and `.fmt` hashes
  unchanged.
- `SPACEBOUND_MAX_HEAP` limits the managed heap. A request that cannot fit
  after a full collection raises a catchable `OutOfMemoryError: Java heap
  space` instead of ending the process; `Runtime.maxMemory()` and the heap
  `MemoryUsage` report the limit.
- `java.lang.ref.Cleaner` works on JDK 21 and JDK 27. The runtime reference
  handler no longer links the JDK-21-only `jdk.internal.ref.Cleaner` class,
  which broke modern Cleaner on JDK 27.
- Dependency packs collect non-class resources from their dependency inputs
  and upstream packs into a validated `resources.zip` that consumer builds add
  automatically, so dependency JARs are no longer needed for ordinary
  resources (`.class` resource bytes still require dependency inputs).
- Pack `.sbmeta` and `pack.json` metadata use compact deterministic JSON
  (format 1 unchanged), and `loadLibInfo` reuses decoded metadata/validated
  archives within a process while avoiding synthetic class construction during
  fingerprinting. Wire pack metadata shrank 1,234,466 → 811,209 bytes (−34.3%);
  `scripts/check-packs.sh` and `swift test` pass
  (`docs/development-evidence/pack-metadata/summary.json`).
- `finalize()V` overrides run once for unreachable objects created by `new`:
  the collector resurrects and queues them, and the reference handler thread
  runs the override (exceptions ignored). Verified by
  `fixtures/gc/src/FinalizerTest.java` in normal and GC-stress modes on JDK 21
  and 27.
- Reachability summary replay short-circuits already-applied class, object,
  initialization, enqueue and member-type actions; LangCore replay fell from
  279 ms to 264 ms in the local debug measurement.
- Monotonic reachability session continuation reuses one session across
  `findReachable` passes instead of replaying the closure. Generated call
  classes are now generated consistently across expression and runtime
  reflection passes and may only extend with preserved existing method
  bytecode, so both later Boot passes reuse (`reuses=2, rejects=0`). New
  searched method names and object-capable types are batched until the queue
  drains; `follow` runs once per type per batch with only new names, uses
  per-class method-name buckets, and session `ancestors(of:)` results are
  cached. Cache-key hashing writes hex/decimal framing without per-byte or
  per-part String allocations, the module index hashes sorted
  compiled/required method sets directly, and cached module objects link
  directly from the object cache instead of being hard-linked into the temp
  directory, module-index compiled/required sets use an order-independent
  256-bit digest instead of sorting 88k method refs, and resource images hash
  only edge bytes for dedup with exact equality plus `memcmp` for nested
  archive checks, metadata digests stream one length-prefixed byte array per
  class, and compiled/required method sets use a deterministic 128-bit FNV XOR
  folded into SHA-256. On the Boot body-edit benchmark, total fell 24.45 s →
  **10.74 s**, reachability 13.51 s → **4.88 s**, replay 9.53 s → 2.32 s,
  module generation 2.40 s → 0.38 s, module-index 1.81 s → 0.92 s, resources
  1.00 s → 0.68 s and scan calls 266,693 → 177,993; all 3 passes pass
  `--verify-reachability`, and all 14,554 metadata digests match the previous
  index exactly. Cold Boot fell 73.11 s → 57.55 s; the <1 s edit target remains
  unmet (`docs/development-evidence/module-index-stream/summary.json`,
  `docs/development-evidence/resource-image-fast/summary.json`,
  `docs/development-evidence/module-index-set/summary.json`,
  `docs/development-evidence/object-link-path/summary.json`,
  `docs/development-evidence/module-index-fast/summary.json`,
  `docs/development-evidence/search-batch/summary.json`,
  `docs/development-evidence/layout-cache/summary.json`).
- Structural layout/vtable caching persists `vtableSlots`,
  `sharedVtableNumbers` and enum classes keyed by class/hierarchy/lambda-site
  shape and JDK/library context under `cache/layout/v1/`, with per-class shape
  hashes cached by source digest. Boot edit layout fell 0.75 s → 0.35 s with a
  cache hit; remaining key/lookup cost is ~0.30 s.
- Annotation proxies now carry the dynamic-proxy native-callback header so
  `spacebound_proxy_invoke` cannot mistake an annotation type pointer for a
  native callback; `KEEP_JAR=1 scripts/check-boot.sh --dev` passes JVM parity
  for both profiles (`docs/development-evidence/boot-runtime/`).
- Codegen zeroes reference-capable frame locals/operand slots on entry, clears
  popped reference slots, and clears reference slots on return/unwind.
  `fixtures/gc/src/StackSlots.java` now clears the dead object like the JVM in
  normal and GC-stress modes (`cleared=true live=true`, baseline
  `cleared=false`), with `scripts/check-gc.sh` and 234 `swift test` tests
  passing (`docs/development-evidence/stack-slots/summary.json`). Registers,
  C runtime frames and dead locals within a live frame remain conservatively
  scanned, so the broader gap is only partly mitigated.
- At `-O2` LLVM keeps values in registers, and a dead object stayed in one
  across `System.gc()`. Compiled code now zeroes the registers that calls
  preserve before an explicit collection (arm64 and x86_64). Automatic
  collections, spilled values and C frames are as before.

## Confirmed and open

| Gap | Phase |
|---|---|
| `ExtendedOpenOption.DIRECT` | 3 |
| `ftp` and `mailto` URLs; `isReachable` of a local address is false | 3 |
| `HotSpotDiagnosticMXBean` options, `jar:` resource URLs, `MethodHandle.describeConstable` | 5 |
| Conservative registers/C frames and dead locals in live frames can still retain stale garbage (compiled reference frame slots are now cleared) | GC/runtime (partly mitigated) |
| `toLowerCase()` and `toUpperCase()` ignore a Turkish, Azeri or Lithuanian default locale | not planned yet |
| On Linux arm64, the `AllLanguages` program of `check-spring.sh` prints other output than the JVM; CI does not run this gate on Linux | 5 |
| On Linux, `availableProcessors` counts the processors of the machine, not those that a container limits the program to | 5 |
| `getDeclaredMethods` can give overloaded methods in another order than HotSpot; `fixtures/feed` shows it in the order of the links of `/actuator` | 5 |

## `check-spring.sh` against JDK 21.0.11 (open, 2026-12-31)

Five runs of three programs fail, on `a76d992` with an empty cache as well as on the incremental work that follows
it, so no compilation cache causes them. The gate builds with the JDK of the `java` that it compares with
(Oracle 21.0.11+9).

| Runs | Difference | Cause |
|---|---|---|
| `Processes`, `Processes-gc-stress` | A program that cannot be started: the JVM says `error=2, No such file or directory`, Spacebound `Exec failed, error: 2 (No such file or directory) ` | `runtime/system/exec.c` writes one form of the message for every JDK. The program passes against 25.0.5.1 |
| `ByteViews`, `ByteViews-gc-stress` | `getAndAdd` on a short or double view: `UnsupportedOperationException` without a message on the JVM, `getAndAdd` on Spacebound | Spacebound's own exception, whose message this JDK does not have |
| `AllLanguages-once` | The long generic name of `UTC` in `es-419` and the `es-*`, `pt-*`, `zh-*` and other locales after it | On the JVM it depends on what was asked before: after `es`, `es-419` says `tiempo universal coordinado`, and in a fresh process `hora universal coordinada`. Spacebound's `TimeZoneNameUtility` gives the second one mostly, whatever was asked before |

Reproduce the last one with `AllLanguages es es-419` and compare the `UTC:` lines.

Against JDK 25.0.5.1 the same gate fails in many more programs, `RawMemory` not building among them. That has not
been looked into.

## `check-spring-reflection.sh` crashes in code generation (open, 2027-01-01)

`SpringReflectionTests.buildSpringFixture` ends with "Thread stack size
exceeded" in `MethodEmitter.emitIntrinsic`, while inlining bodies. The test
calls `runBuild` on a thread of Swift Testing, whose stack is small. The same
on `ef00c21`. The gate's first steps pass; its comparison does not run.

## The Boot fixture does not build against JDK 25.0.5.1 (open, 2026-12-31)

`spacebound build --jdk <25.0.5.1> --missing-classes=runtime --reflection=app` of `fixtures/boot/target/beta.jar`
fails in `java/lang/classfile/Annotation.classSymbol()` with `cannot compile call to unloaded class
jdk/internal/classfile/impl/Util`, also with `--no-cache` on `a76d992`. Against JDK 21 it builds.

## Not probed yet

`StackStreamFactory` internals,
`findNative`, the size of `getDisplayName` tables.

## Newer JDKs than 21

Found while adding the runtime image reader, on 2026-12-30. They are the same with either source of the JDK's classes.

- The `requires` graph that `Module.canRead` reads is that of JDK 21's modules.
- The word breaks of `BreakIterator` are JDK 21's. What `Character`, case mapping and the combining classes
  of the case rules answer follows the JDK (`runtime/sb_unicode_newer.h`), as does the table of packages
  (`runtime/sb_packages_newer.h`).
- The runtime has the locale data itself. A `jlink` image without `jdk.localedata` gives a program the data
  that the JVM of that image lacks.
- The table of packages is a full JDK's. With a `jlink` image, `Class.getModule` and `Package` can name a
  module that the image does not have.
