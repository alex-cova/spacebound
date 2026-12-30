# 11 — Security and robustness

Audited commit `06b6e5d8`. Findings are in the [registry](15_FINDINGS.md). Messages and exit statuses are in [12_DIAGNOSTICS_AUDIT.md](12_DIAGNOSTICS_AUDIT.md).

## How this was checked

The scripts are in [evidence/regression-tests/security-checks/](evidence/regression-tests/security-checks/) and their output in `results/`. `run-all.sh` runs them. They used the release compiler of the audited commit and Corretto 21.0.11 on macOS arm64. [SEC-003](15_FINDINGS.md#sec-003) also used Oracle 21.0.11.

Not done on this commit: sanitizer runs, fuzzing, Linux, and a dependency advisory check. [SEC-028](15_FINDINGS.md#sec-028) comes from source reading only. The older [notes](evidence/security-diagnostics/NOTES.md) describe an earlier commit, including TSan and ASan runs of the compiler.

## Summary

Of SEC-001 to SEC-013, eleven are fixed and two are partly fixed ([SEC-004](15_FINDINGS.md#sec-004), [SEC-008](15_FINDINGS.md#sec-008)). SEC-014 to SEC-028 are open. The open items that matter most:

- Bytecode that the JVM rejects compiles to programs that can access memory out of bounds ([SEC-026](15_FINDINGS.md#sec-026), [SEC-008](15_FINDINGS.md#sec-008); the access itself is from source reading).
- A damaged layout or analysis cache gives a wrong program ([SEC-018](15_FINDINGS.md#sec-018)), and every writer of a shared cache is trusted ([SEC-019](15_FINDINGS.md#sec-019)).
- A class cycle hangs the build ([SEC-016](15_FINDINGS.md#sec-016)).
- Deep nesting of Swift and Java calls reads past an array in the runtime ([SEC-028](15_FINDINGS.md#sec-028)).

Two P0 findings of other reports are also integrity problems: stale module records ([CACHE-008](15_FINDINGS.md#cache-008)) and project-probed packs ([CODEGEN-001](15_FINDINGS.md#codegen-001)).

## Trust boundaries

| Boundary | What crosses it | Trust today |
|---|---|---|
| Inputs to compiler | JARs, class folders, class files, nested archives | May be malformed. Their code is trusted to run, because the output runs it. |
| Cache directory to build | Objects, layout, reachability, module records, packs | Every writer is trusted. No owner or permission check. |
| Libraries and packs to link | `.sbmeta` and `.a` files with native code | Trusted. Digests show consistency, not origin. |
| Toolchain to build | JDK jmods, Clang, ld, `ar`, `objcopy`, `java` | Trusted. Found through `--clang`, `--jdk`, `JAVA_HOME` or `PATH`. |
| Build to application code | `--spring-classes` runs input code on the build JVM (`docs/spring.md:64`) | Full rights of the build user. |
| Program environment | `SPACEBOUND_MAX_HEAP`, `SPACEBOUND_GC*`, `SPACEBOUND_COVERAGE` | Whoever sets it controls the heap limit, the collector and, in coverage builds, the output file. |
| Host program to Swift library | Object references, texts, arrays, callbacks | The caller follows the C contract. |

A compiled program has the rights of the user who runs it. Spacebound adds no sandbox. A program that needs isolation must get it from the operating system.

## Areas

### Input validation

Controls:
- An input that is not a `.class` file, folder or JAR is refused with its path.
- Class versions outside 45 to 71 are refused with the offset.
- A class in two inputs is refused and both places are named (`Sources/Driver/Universe.swift:265`).
- Branch targets, handler targets, local indexes, stack depth and constant-pool indexes are checked.

Gaps: class cycles ([SEC-016](15_FINDINGS.md#sec-016)), a receiver with `max_locals` 0 ([SEC-014](15_FINDINGS.md#sec-014)), a truncated `BootstrapMethods` ([DX-008](15_FINDINGS.md#dx-008)), a bad `SPACEBOUND_MAX_HEAP` ([SEC-024](15_FINDINGS.md#sec-024)).

Pattern: validate where data enters the model, as `validateAttribute` does (`Sources/ClassFile/ClassFile.swift:231`). Test: one negative case per rejection rule. `classgen.py` already writes most of them.

### Parser error handling

Controls:
- Every class-file read is bounds-checked and errors carry source and offset (`Sources/ClassFile/ByteReader.swift:46-65`).
- ZIP errors name `jar!entry` ([DX-002](15_FINDINGS.md#dx-002)). An unreadable class in a JAR fails the build ([DX-001](15_FINDINGS.md#dx-001)).
- The hand-written ZIP directory reader guards each field before it reads it (`Sources/Driver/ResourceLocation.swift:54`).

Gaps: errors inside method code report offset 0 ([DX-009](15_FINDINGS.md#dx-009)). A bad annotation is dropped without a message ([DX-013](15_FINDINGS.md#dx-013)).

Pattern: typed errors with input, entry, class and offset. No `try?` on input bytes unless the result is reported. Test: a corpus of truncated and bit-flipped classes and JARs, and a fuzz target for the class reader. There is no fuzzing today.

### Resource limits

Controls:
- Nested archives: 512 MiB per entry, 2 GiB per input, 4,096 archives, depth 8 (`Sources/ClassFile/ArchiveInput.swift:28`; [SEC-011](15_FINDINGS.md#sec-011)).
- `-j` is capped at twice the processor count ([SEC-007](15_FINDINGS.md#sec-007)).
- The dataflow has an iteration bound (`Sources/Analysis/Dataflow.swift:140`). Generic signatures stop at depth 256 (`Sources/Analysis/SignatureTypes.swift:145`).
- Counts in cache files are bounded ([SEC-010](15_FINDINGS.md#sec-010)). JDK discovery times out after 15 s. The object cache is pruned above 5 GB (`README.md:130`).

Gaps:
- Annotation nesting has no limit ([SEC-015](15_FINDINGS.md#sec-015)).
- A class cycle never ends ([SEC-016](15_FINDINGS.md#sec-016)).
- The public manifest read has no budget (`Sources/ClassFile/ClassIndex.swift:128`).
- The Spring JVM has no time limit ([SEC-022](15_FINDINGS.md#sec-022)).
- A generated program has no default heap limit. `new long[Integer.MAX_VALUE]` succeeds where the JVM throws `OutOfMemoryError`.

Pattern: pass a depth or budget into every recursive parser, and make each limit an error that names the input. Test: each limit at the limit and one above it.

### Memory ownership

Controls:
- The compiler relies on ARC. Manual buffers are freed with `defer` (`Sources/Driver/ResourceLocation.swift:31`).
- Programs use a mark-sweep collector with conservative stack scanning. `check-gc.sh` runs it with stress and verification (`scripts/check-gc.sh:60`).
- No heap object leaves a Swift library. Texts and arrays are copied. Other objects become references that the collector treats as roots (`runtime/sb_library.h:10`).

Gaps:
- A C caller must release each reference once (`Sources/SwiftInterop/CBindings.swift:145`). A second release corrupts the list of free records, and nothing detects it (source reading, `runtime/sb_library.h:161`).
- More than 64 nested calls read past the saved frames ([SEC-028](15_FINDINGS.md#sec-028)).

Pattern: mark a released record and abort on a second release. Test: embedding programs with double release, deep nesting and `SPACEBOUND_GC_STRESS`, under AddressSanitizer.

### Swift unsafe API use

A grep for unsafe pointer and buffer constructs finds 102 lines in 20 files. Some of them are text that `SwiftBindings.swift` writes into generated Swift. The hand-written uses are mostly in `Hashing/SHA256.swift`, `Codegen/IRTrim.swift`, `Driver/LineTableFiller.swift` and `Driver/ResourceLocation.swift`. There are also 20 `@unchecked Sendable` declarations and one `nonisolated(unsafe)` (`Sources/Analysis/PatternClosure.swift:102`).

`loadUnaligned` checks bounds only in debug builds. In release builds the explicit guards in `indexArchive` are the only protection (`Sources/Driver/ResourceLocation.swift:54`).

Gaps: no sanitizer run on this commit, and none in CI.

Pattern: keep each unsafe block behind a function whose guards state its bounds. Test: `swift test` with `--sanitize=address` and `--sanitize=thread` in a nightly job.

### FFI contracts with the C runtime

Controls:
- The generated IR declares runtime functions as text. `safety-ffi.sh` compared 741 of them with their C definitions and found no mismatch.
- The generated C header asserts the layout of its error struct (`Sources/SwiftInterop/CBindings.swift:219`).
- A library records target and runtime ABI, and a mismatch is refused (`Sources/Driver/Universe.swift:157`).

Gaps: 21 declarations are built by interpolation and were not compared. CI does not run the comparison, and neither LLVM nor the linker compares signatures. The ABI number is raised by hand ([DX-011](15_FINDINGS.md#dx-011)).

Pattern: generate declarations and definitions from one table. Test: add `safety-ffi.sh` to CI and extend it to the interpolated declarations.

### Temporary files

Controls:
- Work directories have UUID names and are removed on success, failure and signals ([SEC-009](15_FINDINGS.md#sec-009)).
- The link runs in its own directory next to `-o` (`Sources/Driver/Build.swift:2215`).
- Long argument lists go to a response file that is removed after use (`Sources/BuildSupport/ProcessRunners.swift:30`).

Gaps: interrupts can wait seconds ([SEC-022](15_FINDINGS.md#sec-022)). Directories are created with default permissions. On Linux the temporary directory is usually `/tmp`, so other users can read the IR and objects of a build (source reading). The per-user temporary directory of macOS is private.

Pattern: create work directories with mode 0700. Test: check the mode, and signal a build during each stage and look for leftovers.

### Output paths

Controls:
- `build` refuses an `-o` or `--stats-json` that is an input, a hard link of one, or not writable, with exit 2 (`Sources/Driver/Build.swift:502`).
- The executable is published with `rename` (`Sources/Driver/Build.swift:2261`). A failed build keeps the previous one.
- `cache clean` acts only on a marked directory or one that holds cache entries alone ([SEC-002](15_FINDINGS.md#sec-002)).

Gaps: `lib` and `pack create` overwrite inputs ([SEC-004](15_FINDINGS.md#sec-004)). `lib` removes the old archive before it writes the new one ([SEC-017](15_FINDINGS.md#sec-017)). A late stats failure exits 1 after `-o` changed ([DX-003](15_FINDINGS.md#dx-003)).

Pattern: one path validator for all commands, and write-then-rename for `.a`, `.sbmeta` and stats. Test: each command with each output equal to each input, and a failing `ar`.

### Subprocess arguments

Controls:
- Children get an argument array and no shell (`Sources/BuildSupport/ProcessRunners.swift:20`, `Sources/BuildSupport/Clang.swift:180`).
- Response files escape backslashes and quotes (`Sources/BuildSupport/ProcessRunners.swift:14`).
- Output is drained before the wait ([SEC-006](15_FINDINGS.md#sec-006)).

Gaps: `clang`, `ar`, `objcopy` and `java` can come from `PATH`. The Spring class path joins input paths with `:`, so a path that holds a colon would split (source reading, `Sources/SpringSupport/SpringClasses.swift:39`). `--spring-classes` executes input code.

Pattern: keep argument arrays, and show resolved tool paths with `-v`. For untrusted inputs, run the whole build in a sandbox. Test: inputs whose names hold spaces, quotes, colons and newlines.

### Dependency provenance

Controls:
- `Package.resolved` pins swift-argument-parser 1.8.2 and ZIPFoundation 0.9.20 by revision.
- CI pins the Corretto version and checks the vendor (`scripts/check-jdk-pin.sh:23`). The Linux job checks the JDK archive's SHA-256 (`.github/workflows/linux.yml:42`).
- The checked-in `runtime/classes` are rebuilt and compared in CI (`scripts/check-https.sh:20`).
- `.sbmeta` records the JDK release and class digests. A program reports its build JDK in `java.runtime.version` (`runtime/spacebound_runtime.c:5257`).

Gaps: GitHub actions are pinned by tag and the Linux image by tag. `fetch-spring-jars.sh` takes a SHA-1 from the same server and skips the check if that download fails (`scripts/fetch-spring-jars.sh:33`). No SBOM. No advisory check was run.

Pattern: pin actions and images by digest, keep jar SHA-256 values in the repository, and publish an SBOM. Compiled programs embed JDK classes, so a JDK security update reaches them only after a rebuild.

### Cache integrity and isolation

Controls:
- Objects are stored with a SHA-256 and mode 0444, and each read checks it (`Sources/Cache/ObjectCache.swift:65`, `Sources/Cache/ObjectCache.swift:111`; [SEC-001](15_FINDINGS.md#sec-001)).
- A library archive must match the digest in its metadata (`Sources/Driver/Universe.swift:180`).
- A directory with foreign files is used but never pruned, and `cache clean` needs `--force` for it.
- `--verify-reachability` compares cached analysis with a fresh one.

Gaps:

| Gap | Finding |
|---|---|
| Layout and reachability files are not checked | [SEC-018](15_FINDINGS.md#sec-018) |
| Writers are trusted, and a world-writable cache gives no warning | [SEC-019](15_FINDINGS.md#sec-019) |
| Module records are reused without their dependency digests | [CACHE-008](15_FINDINGS.md#cache-008) |
| An environment variable changes code and is in no key | [CACHE-009](15_FINDINGS.md#cache-009) |
| The object check is silent and untested | [SEC-021](15_FINDINGS.md#sec-021) |
| Digest records can leave a cache unmarked | [SEC-020](15_FINDINGS.md#sec-020) |
| `lib` output depends on the cache state | [SEC-023](15_FINDINGS.md#sec-023) |

Pattern: every cache file carries a digest, and every input of the generator is in the key. Warn on a cache that others can write, and state the trust model. Test: change one byte in each layer and expect a miss.

### Diagnostic privacy

Controls: programs report `java.home` as `/spacebound-jdk` (`runtime/spacebound_runtime.c:5265`). A grep of `Sources/` finds no `URLSession` or socket use by the compiler.

Gaps: `.sbmeta` and `pack.json` record local paths ([SEC-025](15_FINDINGS.md#sec-025)). Errors print absolute paths and Clang command lines. Stats JSON lists application class and method names.

Pattern: store base names in files that are shared, and treat stats and logs as derived from the source. Test: assert that no shareable artifact holds the home directory.

### Generated-program memory safety

Controls:
- Runtime checks match the JVM (see below).
- Receivers are type-checked ([SEC-008](15_FINDINGS.md#sec-008)).
- Heap exhaustion raises a catchable error ([GC-005](15_FINDINGS.md#gc-005)).

Gaps:
- Out-of-bounds element access through mixed array kinds ([SEC-026](15_FINDINGS.md#sec-026)) and wrong object layout through `Object` ([SEC-008](15_FINDINGS.md#sec-008)).
- `Arrays.deepEquals` and its relatives crash on cyclic arrays ([JAVA-012](15_FINDINGS.md#java-012)).
- Clones are published without a store barrier ([RT-006](15_FINDINGS.md#rt-006)).
- The embedding frame array ([SEC-028](15_FINDINGS.md#sec-028)).
- `runtime/spacebound_runtime.c` has 32,169 lines. The only recorded sanitizer run is AddressSanitizer on `check-core` during the string-storage work on commit `a16a22c` ([runtime notes](evidence/runtime-gc/NOTES.md)). None ran on the audited commit, none runs in CI, and no fuzzer ran.

Pattern: guard every recursive walk in C, and give each new native hook a JVM comparison of its error paths. Test: a runtime build with AddressSanitizer and UndefinedBehaviorSanitizer that runs the fixtures nightly.

### Bytecode verification requirements

The verifier infers types. It does not read `StackMapTable` (`Sources/Analysis/Hierarchy.swift:359`).

| JVM requirement | State |
|---|---|
| Constant-pool indexes and attribute lengths | Checked. `BootstrapMethods` is not ([DX-008](15_FINDINGS.md#dx-008)), and a bad annotation is dropped ([DX-013](15_FINDINGS.md#dx-013)) |
| Branch and handler targets, local indexes, stack depth, end of code | Checked |
| `max_locals` holds the receiver | Missing ([SEC-014](15_FINDINGS.md#sec-014)) |
| Types of receivers, fields, arguments and returns | Partial ([SEC-008](15_FINDINGS.md#sec-008)) |
| Array element kinds | Int-like kinds are merged ([SEC-026](15_FINDINGS.md#sec-026)) |
| Initialization before use | Missing ([SEC-027](15_FINDINGS.md#sec-027)) |
| Class circularity | Missing ([SEC-016](15_FINDINGS.md#sec-016)) |
| Access control | No `IllegalAccessError` is raised or diagnosed anywhere in `Sources/` (source reading, not run) |
| `jsr` and `ret` | Rejected, as documented |

Pattern: a negative suite with one class per rule that compares the compiler's verdict with the JVM's. `docs/java-base-roadmap.md:206` describes a set of 27 such classes.

### Runtime bounds and type checks

At `-O0` and `-O2` a test program matched the JVM for: array indexes, null arrays, casts, array stores, negative sizes, division by zero, string and builder indexes, `arraycopy`, heap and direct buffers, array `VarHandle`, `notify` without the monitor, and deep recursion (`safety-runtime-checks`). The one difference is the heap limit above. `OutOfMemoryError` for a huge array appears only with a valid `SPACEBOUND_MAX_HEAP` ([SEC-024](15_FINDINGS.md#sec-024)).

Test: keep this program as a gate.

### Build reproducibility

Controls: two `--no-cache` builds with one output name are identical at `-O0` and `-O2`, and cached builds match them ([SEC-013](15_FINDINGS.md#sec-013)). `ar` runs with `ZERO_AR_DATE` (`Sources/BuildSupport/ProcessRunners.swift:118`).

Gaps: another output name changes `LC_UUID` and the signature. A warm cache changes `lib` output ([SEC-023](15_FINDINGS.md#sec-023)). No gate compares bytes, and `scripts/check-phase8.sh:9` still says two links always differ.

Test: compare bytes in `check-phase8.sh`, for `build` and for `lib` with a cold and a warm cache.

### Dependencies that need review

| Dependency | Use | Why review it |
|---|---|---|
| ZIPFoundation 0.9.20 | Parses every input JAR | Third-party parser of input bytes. Advisories not checked. |
| swift-argument-parser 1.8.2 | Command line | Low risk. Advisories not checked. |
| Host Clang, ld, `ar`, `objcopy` | Compile and link | Versions follow the host. Only Clang is tracked in cache keys. |
| OpenJDK jmods | Classes compiled into programs, TLS included | Needs rebuilds for security updates. Hooks depend on private fields ([SEC-003](15_FINDINGS.md#sec-003)). |
| Own SHA-256 (`Sources/Hashing/SHA256.swift`) | Cache and library integrity | Has NIST vector tests (`Tests/CacheTests/CacheTests.swift:15`). |
| Own AES and GHASH (`runtime/sb_aes.h`) | TLS of programs | The portable path uses a table lookup (`runtime/sb_aes.h:56`), so it is not constant-time. Processors with AES instructions use those. |
| Own inflate (`runtime/sb_inflate.h`) | Resources of the image | Input is written by the build. |
| System zlib through `dlopen` (`runtime/sb_zip.h:88`) | `java.util.zip` in programs | Version of the target machine. |

## Findings

| ID | Priority | Status | Finding |
|---|---|---|---|
| [SEC-001](15_FINDINGS.md#sec-001) | P1 | fixed | Cached objects linked without an integrity check |
| [SEC-002](15_FINDINGS.md#sec-002) | P1 | fixed | `cache clean` deletes files in any directory |
| [SEC-003](15_FINDINGS.md#sec-003) | P1 | fixed | Hard-coded private JDK field layout |
| [SEC-004](15_FINDINGS.md#sec-004) | P2 | partly fixed | Output paths may overwrite an input |
| [SEC-005](15_FINDINGS.md#sec-005) | P2 | fixed | Stale toolchain probe |
| [SEC-006](15_FINDINGS.md#sec-006) | P2 | fixed | Pipe-buffer deadlock on child output |
| [SEC-007](15_FINDINGS.md#sec-007) | P2 | fixed | Unbounded `-j` |
| [SEC-008](15_FINDINGS.md#sec-008) | P2 | partly fixed | Verifier accepts type-confused references |
| [SEC-009](15_FINDINGS.md#sec-009) | P3 | fixed | Temporary files left behind |
| [SEC-010](15_FINDINGS.md#sec-010) | P3 | fixed | Unbounded reservation from cache counts |
| [SEC-011](15_FINDINGS.md#sec-011) | P3 | fixed | No limits on nested archives |
| [SEC-012](15_FINDINGS.md#sec-012) | P3 | fixed | Unchecked `EnclosingMethod` read |
| [SEC-013](15_FINDINGS.md#sec-013) | P3 | fixed | Executables not bit-reproducible |
| [SEC-014](15_FINDINGS.md#sec-014) | P3 | open | `max_locals` 0 crashes the verifier |
| [SEC-015](15_FINDINGS.md#sec-015) | P3 | open | Deep annotations crash the compiler |
| [SEC-016](15_FINDINGS.md#sec-016) | P2 | open | No class circularity check |
| [SEC-017](15_FINDINGS.md#sec-017) | P3 | open | `lib` deletes the old archive first |
| [SEC-018](15_FINDINGS.md#sec-018) | P2 | open | Layout and analysis caches have no content check |
| [SEC-019](15_FINDINGS.md#sec-019) | P2 | open | Cache writers are trusted without a check |
| [SEC-020](15_FINDINGS.md#sec-020) | P3 | open | Digest records make a cache look foreign |
| [SEC-021](15_FINDINGS.md#sec-021) | P3 | open | The object check is untested and silent |
| [SEC-022](15_FINDINGS.md#sec-022) | P3 | open | Interrupts wait for a checkpoint |
| [SEC-023](15_FINDINGS.md#sec-023) | P3 | open | `lib` output differs between cold and warm cache |
| [SEC-024](15_FINDINGS.md#sec-024) | P3 | open | A bad heap limit is ignored silently |
| [SEC-025](15_FINDINGS.md#sec-025) | P3 | open | Metadata records local paths |
| [SEC-026](15_FINDINGS.md#sec-026) | P2 | open | Int-like array kinds are one type to the verifier |
| [SEC-027](15_FINDINGS.md#sec-027) | P3 | open | Objects can be used before their constructor |
| [SEC-028](15_FINDINGS.md#sec-028) | P2 | open | Nested embedding calls read past an array (source only) |
