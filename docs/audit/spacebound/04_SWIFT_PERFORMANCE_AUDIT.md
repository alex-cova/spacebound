# 04 — Swift performance audit

How the compiler's own Swift code spends CPU and memory. External tools (Clang, ld) are covered in [03](03_COMPILATION_SPEED_AUDIT.md).

## Method

- Release build of `c728d850` (`swift build -c release`, Swift 6.4.4, whole-module optimization per target as SwiftPM does in release).
- Workload: synthetic `classes` with 10,000 application classes (10,103 class files, 101,587 reachable methods, 10,286 modules, 530 MB of IR), `--no-cache`, `-j 18`, Apple M5 Max, quiet host.
- CPU: macOS `sample` at 1 ms for the whole build (`evidence/profiling/c10k-nocache.sample.txt.gz`), aggregated with `benchmarks/scripts/sample_tree.py` and `sample_children.py`. Sampling slowed the build from 17.6 s to 23.8 s; proportions are reliable, absolute sample counts are not CPU seconds. `sample` attached about 0.5 s after launch, so the load phase is under-represented.
- Allocations: a `DYLD_INSERT_LIBRARIES` counter (`benchmarks/scripts/malloccount.c`) interposing `malloc`, `calloc`, `realloc`, `malloc_zone_malloc`, `posix_memalign` and the `malloc_type_*` entry points.
- Memory over time: `benchmarks/scripts/rss_timeline.py` (RSS of the compiler process and of its descendants every 100 ms, aligned with `--stats-json` phases).
- Source references are to `c728d850`.

## Where the compiler's own CPU goes

On the 10,000-class build the compiler process used about 46 s of CPU (descendants, mostly Clang, used about 122 s; see [03](03_COMPILATION_SPEED_AUDIT.md)). Module generation is about 86% of the compiler's non-idle samples.

### Module generation (closure #51 in `buildExecutable`, `Build.swift:1569–1628`), 57,439 samples

| Child | Samples | Share | What it is |
|---|---:|---:|---|
| `generateModuleLenient` | 40,935 | 71.3% | IR emission (below) |
| `reflectionMetadataBytesEstimate` | 11,354 | **19.8%** | statistics only: re-splits each module's text into `Substring` lines and searches them with `contains` (`Build.swift:2399`) |
| `String.write(to:atomically:encoding:)` | 3,676 | 6.4% | writing `.ll`; Foundation also calls `fsync` and sets the `com.apple.TextEncoding` xattr on every file (confirmed: `xattr -l` on a captured `.ll`) |
| `URL.appendingPathComponent` | 749 | 1.3% | temp paths |
| `cacheKey(parts:)` | 386 | 0.7% | SHA-256 of the module text |

### Inside `ModuleGen.runLenient()` (40,685 samples)

| Child | Samples | Share |
|---|---:|---:|
| `MethodEmitter.emitBody()` | 27,606 | 67.9% |
| `trimUnusedIRDeclarations` | 5,878 | **14.4%** |
| `emitPrologue`, `emitMetaGlobals`, `prepareReflectionRegistry`, … | ≈ 5,000 | ≈ 12% |

### Inside `MethodEmitter.emit(_:)` (18,745 samples, called for every emitted line)

| Child | Samples | Share | Source |
|---|---:|---:|---|
| `SlotValues.follow(_:)` | 9,462 | 50.5% | re-parses the line just emitted to track which slots hold non-null values (`SlotValues.swift:57`); 70% of that is Foundation `range(of:)` and 13% `split` |
| `StringProtocol.contains` | 8,682 | **46.3%** | `s.contains(" = alloca ")` on every line once the prologue is written (`Codegen.swift:2952`) |

### Hot leaf functions (non-idle self samples, 66,685 total)

`trimUnusedIRDeclarations` 6.9%, `Substring.subscript.getter` 4.7%, `String._uncheckedFromUTF8` 4.7%, `__open` 3.0%, `_allASCII` 2.9%, `String._uncheckedIndex(after:)` 2.8%, `_stringCompareWithSmolCheck` 2.8%, `memmove` 2.7%, `swift_release` 2.6%, `_opaqueCharacterStride` 2.4%, `swift_bridgeObjectRelease` 2.3%, `BidirectionalCollection._range(of:)` (Foundation) 1.6%, `hasBreakWhenPaired` (grapheme breaking) 1.3%, `fsync` 1.1%, `fsetxattr` 0.7%. Full list: `evidence/profiling/c10k-nocache.sample-tree.txt`.

Most of the leaf time is Swift `String` machinery doing Unicode-correct work (grapheme boundaries, index validation, UTF-8 validation) on text that is pure ASCII LLVM IR.

### Other stages (inclusive samples)

| Function | Samples | Note |
|---|---:|---|
| `objectUses` (stack-allocation analysis) | 3,228 | 3.3× the verifier; skipped by `--dev` |
| `nullBecause`/`invokeNullMessage` (helpful NPE text) | 2,676 | computed for every possible null receiver at codegen |
| `emitPendingCheck` | 1,759 | after every call |
| `computeProgramReachability` | 1,546 | serial (1.7 s wall) |
| `isIntrinsic` + `runtimeFunction` + `isPlatformHook` | 1,156 / 725 / 675 | string-keyed hook tables consulted per call site |
| `analyzeMethod` (verifier) | 968 | parallel |
| `CodegenContext.vtableEntries` | 938 | |
| `instanceLayout(of:)` | 823 | recomputed per field access; not memoized (`Layout.swift:1796`) |
| `LineTableFiller.fill` | 805 | finalize threads |
| `parseMethodDescriptor` | 614 | descriptors re-parsed at every call site |
| `totalInputBytes` | 424 | a second walk of the input tree with `FileManager` just for the `input_bytes` statistic, counted inside the `analyze` timer (`Build.swift:1139`) |

## Allocation volume

| Workload | Reachable methods | IR generated | `malloc`-family calls | Bytes requested |
|---|---:|---:|---:|---:|
| Hello World (default JDK) | 3 app (+JDK) | 0.3 MB | 1.06 M | 466 MB |
| 100 classes | 1,696 | 13.1 MB | 5.48 M | 1.59 GB |
| 1,000 classes | 10,777 | 60.0 MB | 22.7 M | 5.62 GB |
| 10,000 classes | 101,587 | 530 MB | 196.7 M | 46.3 GB |

(`evidence/profiling/malloc-counts.txt`.) The compiler requests about 87 bytes of heap for every byte of IR it produces and makes about 1,900 allocations per reachable method. The volume follows from the text pipeline: each line is an interpolated `String`, lines go into `[String]`, are joined, copied to `[UInt8]` for trimming, copied back, split into `Substring`s for statistics, and copied again for the file write.

## Memory over the build (10,000 classes, `--no-cache`)

| Phase (from `--stats-json`) | Compiler RSS at end | Increment |
|---|---:|---:|
| load (0.13–0.53 s) | 292 MB | 292 MB for 10,103 parsed classes (19.3 MB of class files) |
| reachability (–2.05 s) | 635 MB | +343 MB |
| verification (–2.65 s) | 885 MB | +250 MB: one `Frame` per instruction for every method, retained until codegen ends (`Build.swift:1656`) |
| module generation (–7.2 s) | 996 MB | +110 MB, plus up to 36 Clang processes using 564 MB |
| backend tail and link | 1,015 MB | Clang peaks at 720 MB |

(`evidence/profiling/c10k-nocache-rss.json`.) Peak tree RSS was 1.72 GB. The parsed form of a class costs about 15× its file size: `ByteReader` copies the whole class into an array (`ByteReader.swift:33`), every attribute is copied again into `Data`, every method's bytecode is kept both as `[UInt8]` and as `[Instruction]` (`ClassFile.swift:35–37`), and every constant-pool Utf8 becomes a `String`.

## Findings

Each item is in the [findings registry](15_FINDINGS.md) with full fields.

| ID | Item | Evidence | Expected effect |
|---|---|---|---|
| PERF-003 | Statistics-only `reflectionMetadataBytesEstimate` scans every module with `Substring` splitting and Foundation `contains` | profile: 19.8% of module generation | remove from the default path or compute from emitter counters; saves ~20% of module-generation CPU |
| PERF-004 | `emit` does `s.contains(" = alloca ")` on every line | profile: 46% of `emit`, ≈ 13% of module generation | dedicated `emitAlloca` or a byte check; ~13% |
| PERF-004 | `SlotValues.follow` re-parses emitted text with `range(of:)`/`split` | profile: 50% of `emit` | track slot state where the load/store is emitted; ~14% |
| PERF-005 | 761 runtime `declare` lines emitted unconditionally per module (`Codegen.swift:968–1759`), then removed by a full-text scan | profile: 14% of `runLenient` | declare on first use; also shrinks text Clang parses before trimming is no longer needed |
| PERF-012 | `.ll` written with `String.write` (fsync + xattr per file) | profile 6.4%; `xattr -l` | write bytes with `FileHandle`/`write(2)`, no fsync |
| MEM-001 | Verifier frames for every method kept until codegen ends; classes parsed 15× file size | RSS timeline | per-module release; lazy instruction decoding; saves several hundred MB at 10k classes |
| MEM-002 | 196.7 M allocations / 46 GB requested for 10k classes | interposer counts | a byte-buffer IR writer (`[UInt8]` with `reserveCapacity`) |
| PERF-013 | `instanceLayout`, `parseMethodDescriptor`, hook-table lookups recomputed per call site | profile | memoize per class / per descriptor in `CodegenContext` |

## Evaluation of Swift techniques

| Technique | Applicable? | Assessment |
|---|---|---|
| Byte-oriented IR writer (`[UInt8]`/`ContiguousArray<UInt8>` with `reserveCapacity`, ASCII-only appends) | **yes** | The single largest Swift-side win. LLVM IR is ASCII except quoted strings that are already escaped by `llvmEscape`. Removes grapheme-aware work, most allocations and the join/trim/split copies. Medium effort because `emit(String)` is called from about 2,000 sites; a wrapper that accepts `String` and appends its UTF-8 keeps call sites unchanged as a first step. |
| Interned strings / integer IDs (`ClassID`, `MethodID`) | yes, later | `MethodRef` hashes three `String`s (cached hash, `Hierarchy.swift:6`) and equality compares strings. Reachability and codegen use `[String: …]` dictionaries everywhere. Interning class names at parse time would cut hashing and ARC, but it touches every module; do it after the text work, measured on reachability. |
| `ContiguousArray`, preallocation | yes | `lines.reserveCapacity` per method; `Frame` arrays. Small, local wins. |
| `UnsafeBufferPointer` | only in leaf scanners | `trimUnusedIRDeclarations`, `ClassSymbolIndex.scan` and `LineTableFiller` already use raw buffers correctly. No new unsafe code is needed for the wins above. |
| Arena allocation | no | The emitter's garbage is short-lived strings; removing the strings is simpler than an arena. |
| Struct-of-arrays for instructions | maybe | `Instruction` holds an enum with array payloads for switches; decoding lazily per method (only reachable ones) is the bigger win than layout changes. |
| async/await, actors | no | The compiler uses threads and locks; the parallel stages are embarrassingly parallel and do not need actors. Adding Swift concurrency would add task overhead and no throughput. |
| Generic specialization, existentials | not a hotspot | No existential or protocol-witness frames appear in the top 60. |
| Copy-on-write amplification | minor | `outlined init with copy of CodegenContext` (70 samples) and `MethodEmitter` copies (≈ 700) are visible but small. `ClassHierarchy` is copied into sessions and rebuilt with `ClassHierarchy(classes:)` after every admission/sync, which is O(classes) each time. |
| Autorelease pools | handled | `parallelMap` drains a pool per item (`Parallel.swift:57`). |

## What not to do

- Do not convert the emitter to `UnsafeMutablePointer` buffers by hand. A `[UInt8]` with `append(contentsOf: string.utf8)` already avoids the grapheme machinery and keeps memory safety.
- Do not cache verifier frames on disk: the project measured 27 s to read them back for 15,681 methods (`docs/compiler-performance.md`, "Tried and left out"). Skipping verification for modules whose object is reused is the cheaper route (CACHE-007).
- Do not move hot loops to Swift concurrency; it does not address any measured cost.
