# Post-merge audit and fresh performance baseline (2026-12-27)

Host: macOS 27.3 arm64 (Apple M1 Pro, 10 cores), Swift 6.4.4, Apple Clang
21.0.0, Amazon Corretto 21.0.11 for the default/API/PetClinic builds, Corretto
27.0.1.1 for `check-phase5.sh`. Input: pinned Spring PetClinic Kotlin 4.2.0
Boot jar (`a2a84574`, `/tmp/spring-petclinic-kotlin/build/libs/spring-petclinic-kotlin-4.2.0.jar`).

## 1. Verification of the merged compiler

Release build, unit tests and all 20 `scripts/ci.sh` gates passed:

- `swift build -c release` (clean build 107 s).
- `swift test`: 167 tests in 5 target runs (`34 + 36 + 21 + 8 + 68`),
  all passed before and after the changes in §§2–3, and again after rebasing
  onto the merged `string-literals` PR. Logs: `before/swift-test.log`,
  `unwind-on-2c5d712/swift-test.log`, `after/swift-test.log`.
- `scripts/ci.sh` with `JAVA_HOME=21.0.11-amzn` and
  `SPACEBOUND_JDK27_HOME=27.0.1.1.4-amzn`: all 20 gates passed before the
  changes, after them on `2c5d712`, and again on the final rebased tree
  (`check-jvm`, `check-core`, `check-javabase`, `check-xml`,
  `check-serialization`, `check-phase4` through `check-phase9`,
  `check-reflection`, `check-fwprobe`, `check-v9`, `check-gc`, `check-enums`,
  `check-classes`, `check-streams`, `check-spring`, `check-https`), nothing
  skipped. Logs: `before/ci.log`, `after/ci.log` (final tree); the earlier
  `2c5d712` run is in the first commit of this evidence directory.
- `scripts/check-api.sh` (new API compatibility gate): all 9 groups reported
  `ok` and `0 members differ` (`lang 4980`, `math 755`, `util 1884`,
  `collections 4523`, `text 1604`, `time 4115`, `streams 908`,
  `concurrency 2394`, `io 2255` stable calls) after the runtime fix and on
  the final tree (`after/api.log`).
  The first run exposed a real hang in `StringBuilder.setLength` (see §2).
- While this audit ran, upstream merged PR #50 (`claude/string-literals`,
  `df8e04d`). The commit was rebased onto it and the final tree was fully
  re-verified; final PetClinic numbers below are from that tree.
- PetClinic at `-O0` and `-O2`, fresh caches, full HTTP-surface gate:
  both `spacebound build exit: 0`, 0 diagnostics, `linked=True`, 37,799
  loaded classes, 215,133 reachable methods, and every check through
  `/actuator/health` passed. Logs: `after/o0-gate.log`,
  `after/o2-gate.log`, stats/build logs alongside.
- The merged tree's optimized binary on `2c5d712` was **380.36 MiB** before
  the change in §3 (previous evidence: 374.95 MiB,
  `docs/audit/beta/evidence/28-resource-image-2026-12-27/`). Merged main
  added 1,197 reachable methods (213,936 -> 215,133) and 5.57 MB of optimized
  `__text`, so the 375 MiB mark had regressed by 5.4 MiB. The unwind change
  brought `2c5d712` to **356.38 MiB**; after the separately merged
  `string-literals` PR (`df8e04d`, +4.5 MiB of text/literal state) the final
  tree is **360.88 MiB**, still 14.1 MiB below the old 374.95 MiB figure.

## 2. API gate fix: `StringBuilder.setLength` on array-limit lengths

`check-api.sh lang` hung at `new StringBuilder("\u20ac5").setLength(Integer.MAX_VALUE)`:
the native runtime appended NULs one byte at a time until memory ran out,
while the JVM reaches its `newLength << coder` overflow path and throws
`IllegalArgumentException: fromIndex(4) > toIndex(-2)` (or
`OutOfMemoryError` for the Latin-1 builder).

`runtime/spacebound_runtime.c` (`spacebound_sb_set_length`) now:

- mirrors the JDK capacity overflow for UTF-16 builders near
  `Integer.MAX_VALUE` (`IllegalArgumentException` with the JVM message;
  `OutOfMemoryError` when the shifted growth wraps into the positive
  range), and rejects Latin-1 lengths beyond the JDK array limit with
  `OutOfMemoryError`;
- grows in one `sb_reserve` + `memset` instead of one `sb_put` per NUL.

The whole API gate passed after this fix. This is the only runtime behavior
change needed by the merged verification.

## 3. Binary-size change: omit native unwind tables

Stack traces are maintained by the runtime's explicit frame list; nothing in
Spacebound unwinds native frames (no C++ exceptions, `longjmp`, or
`backtrace`). The generated functions are now marked `nounwind` in
`Sources/Codegen/` and the C runtime/launcher get
`-fno-unwind-tables -fno-asynchronous-unwind-tables`
(`Sources/Driver/OptimizationLevel.swift`). `OptimizationLevelTests` was
updated for the new C flag list.

PetClinic, fresh cache per level. `2c5d712` before/after the unwind change,
then the final rebased tree `df8e04d` (which also contains the merged
`string-literals` PR) after:

| Metric | `-O0` before | `-O0` unwind | `-O0` final | `-O2` before | `-O2` unwind | `-O2` final |
|---|---:|---:|---:|---:|---:|---:|
| File bytes | 701,488,368 | 679,494,384 | 686,247,936 | 398,837,392 | 373,689,616 | 378,414,352 |
| MiB | 668.99 | 648.02 | 654.46 | 380.36 | 356.38 | 360.88 |
| vs before | | -20.97 MiB | -14.53 MiB | | -23.98 MiB | -19.48 MiB |
| `__unwind_info` | 3,961,824 | 0 | 0 | 3,539,712 | 0 | 0 |
| `__eh_frame` | 17,852,452 | 0 | 0 | 21,419,136 | 0 | 0 |
| `__text` | 485,736,312 | 485,736,312 | 492,432,392 | 193,451,728 | 193,450,356 | 198,146,520 |
| Build stats total | 195.45 s | 194.57 s | 195.44 s | 288.08 s | 287.00 s | 289.68 s |
| Gate wall (build+HTTP) | 209.77 s | 208.25 s | 209.52 s | 297.83 s | 296.24 s | 298.79 s |
| Clang phase | 81.45 s | 80.80 s | 81.54 s | 175.18 s | 174.84 s | 177.68 s |
| Startup (first HTTP 200) | 5.185 s | 5.152 s | 5.135 s | 3.063 s | 3.069 s | 3.018 s |
| Peak RSS (`ru_maxrss`) | 511.0 MiB | 511.3 MiB | 514.4 MiB | 373.9 MiB | 374.0 MiB | 376.2 MiB |

The unwind change alone removes 20.97 MiB at `-O0` and 23.98 MiB at `-O2`
(exact removal of `__unwind_info` + `__eh_frame` plus small `__LINKEDIT`
savings). The final tree is 19.48 MiB smaller than `2c5d712` at `-O2` and
14.1 MiB below the previous 374.95 MiB evidence figure; upstream's merged
`string-literals` code adds 4.5 MiB of text and literal state.

Why the binary-size target is still open: the final `-O2` binary is
360.88 MiB, so `<300 MiB` still needs about 61 MiB. The remaining file is
`__text` 198.15 MB, resource image in `__TEXT,__const` 75.47 MB (about
73.3 MB of embedded resources, close to the 67 MiB input jar),
`__cstring` 52.16 MB, `__DATA_CONST,__const` 46.60 MB, `__DATA` 5.04 MB
including 2.34 MB zerofill bss, `__LINKEDIT` 3.74 MB, and zero unwind
sections. A 400-module stratified
sample of a retained pre-merge PetClinic IR tree (34,722 modules) showed `-O1`, `-Os`, and `-Oz` produced
the same total object size as `-O2` (11.38 / 11.38 / 11.35 / 11.35 MiB), so
selective optimization-level changes on the current IR are not a useful
lever. The same sample attributed `__DATA_CONST,__const` roughly to
reflection method/ctor/field/annotation tables (~56%), vtables (~34%), and
interface/GC tables; reflection struct compaction and inherited-vtable
sharing are the next size candidates. `-O0` is 654.46 MiB on the final tree
(648.02 MiB on `2c5d712` with the unwind change), still 20.6 MiB above the
pre-merge 633.87 MiB figure because of the merged main's and
`string-literals`' extra code/state.

## 4. Runtime and startup profiling

- `SPACEBOUND_GC_LOG=1` on the `-O2` PetClinic startup ran 9 full
  collections, 4.9–17.8 ms each (92.5 ms total), live heap 5.2 -> 20.8 MB
  (`before/o2-gc-lines.txt`). GC pause time is not the ~3 s startup
  bottleneck; the 32 MB threshold causes repeated full mark/sweep over a
  small live set. The upstream `claude/moving-survivors` branch (young
  collections + card marking + chunk compaction, ABI 17) targets this and
  was not duplicated.
- `vmmap -summary` after startup reported a 116.8 MB physical footprint
  while `ru_maxrss` reported 373.9 MiB (`before/o2-vmmap.txt`); the
  difference includes clean file-backed executable/framework mappings, and
  fixing the 25.0 MB unwind-section shrink did not change `ru_maxrss`.
  Decompressed resource entries are cached in `expanded[]` for the life of
  the process (`runtime/spacebound_runtime.c` `image_file`), and are a
  candidate for retention profiling/release policy.
- Startup logs show Tomcat started by ~3.0 s; the profile sample was taken
  from a `-x`-stripped binary, so addresses are unnamed
  (`before/o2-sample.txt`). A symbol-enabled profile is needed to split
  class registration, initialization and reflection lookup; the runtime
  currently allocates one `reg_t`, one `reflect_reg_t`, interface/nesting
  side tables, and one instance-size record per class/module at startup.

## 5. Build-time breakdown and next opportunity

Fresh `-O2` clean build stats on the final tree: reachability 62.24 s,
codegen 32.54 s, Clang 177.68 s, link 2.99 s, total 289.68 s; on `2c5d712`
they were reachability 62.40 s, codegen 32.79 s, Clang 175.18 s, total
288.08 s. Clang is about 61% of the build. A local probe showed one Clang driver invocation
for 16 tiny IR files takes 0.166 s (~10 ms/module) versus 100 separate
invocations at 2.225 s (~22 ms/module), so batching already removed much of
the driver cost; the remaining per-module `cc1` startup is still a large
fixed cost across about 35,000 class modules (`clang_invocations` 35,055).
Combining IR modules inside each batch
(while deciding how to keep the per-module object cache) is the main
build-time opportunity, alongside overlapping/pipelining codegen with
Clang and reducing the 62 s single-threaded reachability phase. It is a
larger architectural change and was not attempted here.

## 6. Upstream branch review (fetched `origin/*`, not merged)

| Branch | Commits / ABI | What it changes | Overlap / coordination |
|---|---|---|---|
| `claude/string-literals` | `ea54325`; ABI 16 | **Merged upstream as PR #50 (`df8e04d`) while this audit ran**; caches each literal's `String` in place outside the heap; weak intern table; number formatting without snprintf | `runtime/spacebound_runtime.c`, `runtime/sb_process.h`, `sb_host_locale_adapter.h`, `Codegen.swift`, `Toolchain.swift`; our final tree was rebased onto it and re-verified |
| `claude/young-generation` | `19a947b` + string-literals; ABI 17 | Young collection with card-marking stores, old-generation retention, full GC on 2x old growth or `System.gc()` | `sb_gc.h`, runtime, `Codegen.swift`, `VarHandleHooks.swift`; depends on string-literals |
| `claude/moving-survivors` | `092c923` + young-generation; ABI 17 | Compacts sparse chunks, remaps references, returns free chunks; stress/verify modes | Same GC/codegen/runtime areas; targets RSS and pause behavior |
| `claude/call-trace` | `34f8a43` + moving-survivors; ABI 18 | Keeps call records as method locals linked to caller instead of push/pop runtime calls; direct TLS | `Codegen.swift`, `runtime/spacebound_runtime.c/.h`, `sb_gc.h`; overlaps every generated-function define and runtime frame path |
| `claude/processes-and-streams` | `b4b3e53`, `0458088`, `df50e34`; ABI 15 | ProcessBuilder/Process/ProcessHandle with `sb_exec.h`, working `System.setIn/out/err`, management deadlock inspection, GC-safe wait | `Codegen/PlatformHooks`, `StreamHooks`, `SystemHooks`, runtime Java classes/headers; overlaps `Codegen.swift` and runtime |
| `claude/reflection-parity` | `43a3eff`, `2305388` (on top of processes-and-streams); ABI 15 | Lists/calls reflected members as the JVM does (annotated types, generic signatures, interface fields, annotations from class files, missing-member diagnostics); adds a `reflection` API group | `Analysis/Reachability`, `FormatClosure`, `Codegen`, `Driver/OpenJDK`, `Driver/Expressions`, `ClassFile`, `fixtures/api` |

Our changes touch `Sources/Driver/OptimizationLevel.swift`,
`Sources/Codegen/{Codegen,AddedMethods,MethodHandleCalls,ProxyCalls}.swift`,
`runtime/spacebound_runtime.c` (only `spacebound_sb_set_length`), tests and
docs. Merging any of the branches above will need conflict resolution in
`Codegen.swift`/runtime; their ABI numbers must be merged in dependency
order (string-literals 16 -> young-generation/moving-survivors 17 ->
call-trace 18), and reflection-parity should follow processes-and-streams.
No overlapping compatibility feature was reimplemented here.

## 7. Proposed next targets after this baseline

| Metric | Previous note | Fresh before (`2c5d712`) | Fresh final | Next target |
|---|---:|---:|---:|---:|
| Optimized binary | 375.0 MiB | 380.4 MiB | 360.9 MiB | <300 MiB |
| Clean optimized build | 274.7 s | 288.1 s | 289.7 s | <180 s |
| Startup | 3.80 s | 3.06 s | 3.02 s | <2 s |
| Peak RSS | 368.7 MiB | 373.9 MiB | 376.2 MiB | <250 MiB |

Highest-impact next work by measured size of the gap: (1) reduce
`__DATA_CONST,__const` reflection/vtable tables and `__text` code size
(the two largest controllable regions; metadata compaction also reduces
clean executable pages and RSS); (2) collapse Clang per-module batch
startup and shorten reachability to attack the ~110 s build gap; (3) build
on the merged string-literal work and the reviewed GC/call-trace/reflection
branches for startup/RSS, rather than duplicating them.
