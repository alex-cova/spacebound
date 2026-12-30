# 01 — Current architecture

Reconstructed from source at commit `06b6e5d8`. Line numbers refer to that commit. Nothing was built or run for this revision, so every statement comes from reading the code. Measured costs are in [02_PERFORMANCE_BASELINE.md](02_PERFORMANCE_BASELINE.md) and [03_COMPILATION_SPEED_AUDIT.md](03_COMPILATION_SPEED_AUDIT.md). Finding IDs refer to [15_FINDINGS.md](15_FINDINGS.md).

## 1. What Spacebound is

Spacebound is a whole-program AOT compiler from JVM class files to a native executable or a Swift package. It is written in Swift (60,770 lines in `Sources/`). It writes one textual LLVM IR module per class and uses the system Clang as compiler backend and linker driver. Every program links a C runtime (`runtime/spacebound_runtime.c`, 32,169 lines; 50,741 lines with its 25 headers), which the build compiles and caches. JDK classes come from the `jmods` of a JDK 21 to 27 and go through the same pipeline when reachable. Java sources under `runtime/` (118 files, 10,853 lines, precompiled to `runtime/classes/`) replace or extend JDK classes.

| Target (`Package.swift`) | Lines | Files | Role |
|---|---:|---:|---|
| `Hashing` | 193 | 1 | SHA-256 |
| `Library` | 253 | 2 | `.sbmeta` model (`LibMeta.swift`) |
| `ClassFile` | 4,399 | 22 | class parser, constant pool, bytecode decoder, `invokedynamic` and method-reference lowering, JAR and JMOD readers |
| `Cache` | 397 | 3 | content-addressed object store |
| `Analysis` | 12,385 | 28 | reachability, reflection and framework rules, format and pattern proofs, verifier, hierarchy |
| `Optimizer` | 1,342 | 7 | SSA "Java IR" and its passes |
| `Codegen` | 24,293 | 46 | LLVM IR text emission, layout, vtables, stack allocation, JDK hooks |
| `BuildSupport` | 498 | 4 | `BuildError`, Clang and other process runners |
| `SpringSupport` | 1,439 | 3 | Spring class generation on the JVM, Spring reflection and resource rules |
| `SwiftInterop` | 3,450 | 5 | Swift package and binding generation |
| `Driver` | 10,995 | 30 | build, library, pack and watch orchestration, caches, JDK admission |
| `spacebound` | 1,126 | 3 | swift-argument-parser commands |

External packages are swift-argument-parser and ZIPFoundation. Tools used at run time are Clang and the platform linker, `java` (to find the JDK home and to run Spring), `ar`, `llvm-objcopy` or `objcopy` (Linux Swift libraries), and `xcrun` and `lipo` (Apple Swift targets). Supported hosts are macOS on arm64 and Linux on x86_64 and arm64 (`README.md:34`). The commands are listed in `Sources/spacebound/Spacebound.swift:14-23`.

## 2. Pipeline

`spacebound build`:

```mermaid
flowchart TD
  CLI["CLI: BuildOptions to BuildRequest"] --> RB["runBuild: packs, toolchain probe, output checks"]
  RB --> FP["fingerprint of options, tools and inputs"]
  FP -->|"same as the last build"| UP["up to date: stop"]
  FP --> UNI["prepareUniverse: library metadata, jar index, class directories parsed"]
  UNI --> JDK["JDK admission and hierarchy shells"]
  JDK --> RCH["reachability: one or more passes, parses jar and JDK classes on demand"]
  RCH --> VER["verification, parallel per method"]
  VER --> LAY["vtable slots and numbering (LayoutCache)"]
  LAY --> STK["stack-allocation analysis, not with --dev"]
  STK --> INL["cross-class inline bodies, -O2 only"]
  INL --> IDX["module index: which objects to reuse"]
  IDX --> GEN["module generation, parallel per class"]
  GEN -->|".ll files"| CC["clang -c, batched, persistent workers"]
  GEN --> SUP["launcher C, resource image, runtime C"]
  SUP --> CC
  CC --> LNK["link with clang and ld, unless the link stamp matches"]
  LNK --> REC["fingerprint again, write build record"]
```

`runBuild` is `Sources/Driver/Build.swift:331-451` and `buildExecutable` is `Sources/Driver/Build.swift:690-2293`. Other commands enter as follows. `lib` calls `runLib` (`Sources/Driver/Lib.swift:94-905`). `pack create` calls `runPackCreate` (`Sources/Driver/Pack.swift:461-831`), which probes with `runBuild` (`Sources/Driver/Pack.swift:655`) and then calls `runLib` (`Sources/Driver/Pack.swift:734`). `watch` calls `runBuild` for each change (`Sources/Driver/Watch.swift:305`). `swift` calls `runBuild` once per target slice (`Sources/Driver/Build.swift:337-346`).

Reachability is not one pass. `buildExecutable` repeats it (`Sources/Driver/Build.swift:923-1140`):

```mermaid
flowchart TD
  P0["computeProgramReachability: format and pattern suppression, up to 8 rounds"] --> SH{"did shell expansion add JDK classes?"}
  SH -->|"yes, up to 10 rounds"| P0
  SH -->|no| INF["--reflection=inferred: fallback pass if sites are unresolved"]
  INF --> EXP["Spring expressions present: one more pass"]
  EXP --> CALL["call classes for named members: one more pass"]
  CALL --> REFL["call classes for reflected JDK methods: one more pass"]
  REFL --> FULL["--reflection=full: a fresh search with every method"]
```

Module generation and the backend, per class:

```mermaid
flowchart LR
  A["MethodAnalysis: blocks, entry frames"] --> E["MethodEmitter, recomputes frames"]
  A -->|"-O2"| J["Java IR: build, optimize"]
  J --> E
  E -->|"each line"| S["SlotValues"]
  E --> F["forwardingSlots rewrites the body"]
  F --> M["module bytes"]
  M --> T["trim unused declarations"]
  T --> D["SHA-256"]
  D --> Y["dependency scan"]
  Y --> H{"object cached?"}
  H -->|no| W[".ll file"]
  W --> C["clang"]
  C --> L["LineTableFiller"]
  L --> O["object cache"]
```

### 2.1 Stages

Symbols used below: C loaded classes, M reachable methods, I bytecode instructions in those methods, N modules, T bytes of IR text. "Serial" means the calling thread only. Bottlenecks that were not measured on this commit say "to be measured".

#### CLI

- **Files and entry:** `Main` (`Sources/spacebound/Spacebound.swift:840-882`), `BuildOptions` (`Sources/spacebound/Spacebound.swift:91-236`).
- **In and out:** argv to `BuildRequest` (`Sources/Driver/Build.swift:18-120`). Exit status is 0, 1, 2 or 128 plus the signal.
- **Data and lifetime:** value types. `runBuild` changes its own copy of the request.
- **Depends on:** swift-argument-parser, `Driver`.
- **Concurrency and cost:** serial, O(arguments). No caches or artifacts.
- **Bottleneck:** none.

#### Configuration

- **Files and entry:** `runBuild` (`Sources/Driver/Build.swift:331-451`), toolchain probe (`Sources/Driver/Toolchain.swift:107-146`), job count (`Sources/Driver/Parallel.swift:9-29`), profiles and Clang flags (`Sources/Driver/OptimizationLevel.swift:13-83`), output checks (`Sources/Driver/Build.swift:502-624`).
- **In and out:** request and environment to toolchain report, job count, JDK home and pack libraries.
- **Data and lifetime:** `ToolchainReport` and the request, for one build. The request also carries internal state: a digest cache, a probe path and a generated input.
- **Depends on:** Clang. It runs `java` only when neither `--jdk` nor `JAVA_HOME` is set (`Sources/BuildSupport/ProcessRunners.swift:145-177`).
- **Concurrency and cost:** serial. `clang --version` runs on every build; `-dumpmachine` is cached. When the output already exists, the overwrite check stats every file in the input directories (`Sources/Driver/Build.swift:606-613`).
- **Caches and artifacts:** `builds/toolchain-<key>.json`.
- **Bottleneck:** process starts, to be measured.

#### JAR loading and ZIP

- **Files and entry:** `ClassSource.buildIndex` (`Sources/ClassFile/ClassIndex.swift:48-68`), `JarReader` (`Sources/ClassFile/ClassIndex.swift:207-277`), limits (`Sources/ClassFile/ArchiveInput.swift:20-37`), jmods (`Sources/ClassFile/Jmod.swift:73-272`).
- **In and out:** jar files to a `ClassIndex` (binary name to `ClassLocation`), then class bytes on demand.
- **Data and lifetime:** ZIPFoundation `Archive` values and an entry dictionary per archive, kept as long as the catalog. Nested jars that were read stay inflated in memory.
- **Depends on:** ZIPFoundation.
- **Concurrency:** serial. Reads go through one lock in `LazyClassCatalog` (`Sources/Driver/LazyClassCatalog.swift:82-115`).
- **Cost:** O(entries + inflated bytes). A nested jar is inflated once to index it and again on first read. Limits are 512 MiB per entry, 2 GiB in total, 4,096 nested archives and depth 8.
- **Caches:** jmod payloads and extracted classes, per process. Each `loadJavaBase` call still builds a new `Archive` from a copy of the payload and walks its directory (`Sources/ClassFile/Jmod.swift:91-108`, `Sources/ClassFile/Jmod.swift:204-212`); see PERF-007.
- **Bottleneck:** nested jars in fat jars, to be measured.

#### Classpath

- **Files and entry:** `prepareUniverse` (`Sources/Driver/Universe.swift:207-384`), library metadata (`Sources/Driver/Universe.swift:125-190`).
- **In and out:** inputs, `--lib` metadata and packs to a `Universe`: application classes, library stubs, hierarchy, vtable slot tables and the lazy catalog.
- **Data and lifetime:** several class dictionaries, rebuilt as reachability finds classes (`Sources/Driver/Universe.swift:418-440`). They live until `buildExecutable` returns.
- **Depends on:** `ClassFile`, `Library`, `Analysis`.
- **Concurrency:** serial.
- **Cost:** class directories are parsed at once, jar classes when needed. Each `--lib` archive is read and hashed against its metadata (`Sources/Driver/Universe.swift:172-185`).
- **Caches:** decoded `.sbmeta` files and archive checks, per process.
- **Bottleneck:** large library archives, to be measured.

#### Class parsing

- **Files and entry:** `ClassFile.parse` (`Sources/ClassFile/ClassFile.swift:122-165`). The parser also lowers code: custom `invokedynamic` bootstraps (`Sources/ClassFile/DynamicSites.swift:50`), method references (`Sources/ClassFile/MethodReferences.swift:20`) and pre-Java-5 class literals (`Sources/ClassFile/ClassLiterals.swift:6`).
- **In and out:** bytes to `ClassFile`, with synthetic methods and fields and a SHA-256 of the input bytes.
- **Data and lifetime:** value types with arrays and `Data` copies, kept for the whole build.
- **Depends on:** `Hashing`, `Library`.
- **Concurrency:** serial for directories and JDK admission. Jar classes are parsed during reachability; the on-demand JDK catalog parses while holding its lock (`Sources/Driver/OpenJDK.swift:378-405`).
- **Cost:** O(class bytes). Every method of a parsed class is decoded, reachable or not.
- **Caches:** none across builds.
- **Bottleneck:** memory held for unreached methods, to be measured.

#### Constant pool

- **Files and entry:** `ConstantPool` (`Sources/ClassFile/ConstantPool.swift:26`).
- **In and out:** class bytes to `[ConstantPoolEntry?]`. Every Utf8 entry is decoded to a `String`; text with surrogates also keeps its bytes.
- **Data and lifetime:** owned by the `ClassFile`.
- **Depends on:** `ByteReader`.
- **Concurrency:** immutable after parsing.
- **Cost:** O(entries) to parse, O(1) per lookup. Names and descriptors are resolved again at each use.
- **Caches:** method descriptors are cached for the process (`Sources/Analysis/JvmType.swift:45-62`).
- **Bottleneck:** to be measured.

#### Bytecode decoding

- **Files and entry:** `disassemble` (`Sources/ClassFile/Disassembler.swift:86`).
- **In and out:** `code: [UInt8]` to `[Instruction]`. Both are kept.
- **Data and lifetime:** part of each `CodeAttribute`. Rewrites (class literals, dynamic sites, dead branches) decode again.
- **Concurrency:** inside parsing.
- **Cost:** O(code bytes) time and O(instructions) memory.
- **Caches and artifacts:** none.
- **Bottleneck:** to be measured.

#### Verification

- **Files and entry:** `analyzeMethod` (`Sources/Analysis/Dataflow.swift:80-204`), basic blocks (`Sources/Analysis/BasicBlocks.swift:27`).
- **In and out:** method and hierarchy to `MethodAnalysis`: blocks and one entry frame per block. Frames per instruction are computed only on `expanded` (`Sources/Analysis/Dataflow.swift:32-52`).
- **Data and lifetime:** `[MethodRef: MethodAnalysis]`, released after module generation (`Sources/Driver/Build.swift:1997`).
- **Depends on:** `ClassHierarchy` for joins. It does not read `StackMapTable`.
- **Concurrency:** parallel per method (`Sources/Driver/Build.swift:1292-1315`). `lib` verifies serially (`Sources/Driver/Lib.swift:379`).
- **Cost:** a block worklist that runs until frames stop changing, with a bound on visits. Memory is O(blocks × frame width) per method.
- **Caches:** none. Reused modules are verified again (CACHE-007).
- **Bottleneck:** to be measured.

#### Hierarchy

- **Files and entry:** `ClassHierarchy` (`Sources/Analysis/Hierarchy.swift:200-543`) and a built-in table of JDK classes that the runtime provides (`Sources/Analysis/Hierarchy.swift:71`).
- **In and out:** `[String: ClassFile]` to supertype queries, member resolution and type joins.
- **Data and lifetime:** a struct over the dictionary, so making a new one is cheap.
- **Depends on:** `ClassFile`.
- **Concurrency:** immutable value, shared by codegen workers.
- **Cost:** ancestor walks are O(depth + interfaces). Member lookup scans `methods` linearly at each level (`Sources/Analysis/Hierarchy.swift:472-481`).
- **Caches:** none here.
- **Bottleneck:** to be measured.

#### Type resolution

- **Files and entry:** `ClassHierarchy.method` and `field` (`Sources/Analysis/Hierarchy.swift:407-470`), used by reachability, the verifier and codegen.
- **In and out:** symbolic reference to defining class and member, or "external".
- **Data and lifetime:** `ResolvedMethod` and `ResolvedField` values.
- **Caches:** reachability memoizes resolutions and superclass chains and clears them on every class load (`Sources/Analysis/Reachability.swift:706-777`). Codegen resolves again.
- **Concurrency:** read-only.
- **Cost:** as for the hierarchy. **Bottleneck:** to be measured.

#### Dependency analysis

- **Files and entry:** `ModuleObjectIndex` (`Sources/Driver/ModuleObjectIndex.swift:111-540`) for modules; reachability summaries for methods (section 5).
- **In and out:** hierarchy, codegen context and IR text to reusable object digests and, for regenerated modules, a dependency list. The list is the classes whose mangled names appear in the IR (`Sources/Driver/ModuleObjectIndex.swift:58-92`) plus recorded inline bodies and layouts (`Sources/Driver/Build.swift:1942-1944`).
- **Data and lifetime:** a byte trie over class names and up to 16 records per module.
- **Depends on:** symbol mangling in `Codegen`.
- **Concurrency:** built serially; scans run inside module workers.
- **Cost:** a metadata digest of every loaded class on each build, plus O(T) scanning.
- **Caches:** `module-index/v2/<global key>.txt`.
- **Bottleneck:** to be measured. Two gaps let a stale object be reused (ARCH-005, CACHE-008).

#### Reachability

- **Files and entry:** `computeProgramReachability` (`Sources/Driver/OpenJDK.swift:949-1229`), `ReachabilitySession` (`Sources/Analysis/Reachability.swift:146-2799`), persistent summaries (`Sources/Analysis/ReachabilitySummary.swift:584`, `Sources/Driver/ReachabilityCache.swift:75`).
- **In and out:** entry methods, hints and requirements to `ReachabilityResult`: methods, classes, dead invokes, reflection and feature facts.
- **Data and lifetime:** `Set<MethodRef>` (three strings and a cached hash), virtual call sites and instantiated classes grouped by receiver root, resolution caches. A session can live across passes.
- **Depends on:** class loading hooks and predicates that `Codegen` supplies for runtime-provided bodies.
- **Concurrency:** serial. It loads and parses classes as it goes.
- **Cost:** a worklist over methods and matches between call sites and receiver classes. Each method body is scanned, or replayed from its summary.
- **Caches:** per-method action summaries on disk. Passes that only add roots continue the session (`Sources/Analysis/Reachability.swift:363-453`).
- **Bottleneck:** framework applications, to be measured on this commit (ARCH-006).

#### IRs, CFG and SSA

- **Representations:** bytecode after parser lowering, verifier blocks (`Sources/Analysis/BasicBlocks.swift:4`), the Java IR (`Sources/Optimizer/IR.swift:6`) and LLVM text in an `IRBuffer` (`Sources/Codegen/IRBuffer.swift:2`).
- **CFG:** a `BasicBlock` list per method. The Java IR has its own blocks with exception edges, dominators (`Sources/Optimizer/Graph.swift:13`) and loops (`Sources/Optimizer/Loops.swift:21`).
- **SSA:** only the Java IR (`Sources/Optimizer/Builder.swift:10`). In `build` it is on by default at `-O2` and off at `-O0` (`Sources/Driver/Build.swift:90`); `lib` does not use it.
- **Lifetime:** per method and transient, except the verifier blocks.
- **Concurrency:** inside module workers.
- **Cost:** O(I) for blocks. Dominator sets take O(blocks²) memory in the worst case.
- **Caches and artifacts:** only the `.ll` text reaches the disk.
- **Bottleneck:** very large methods, to be measured.

#### Optimization passes

| Pass | Where | When | Parallel |
|---|---|---|---|
| dead-branch folding at load | `Sources/Analysis/DeadBranches.swift:51-58` | every parse path | no |
| direct calls when no subclass overrides | `Sources/Codegen/Dispatch.swift:8-56` | `build` without `--lib`, and project-probed packs (CODEGEN-001) | inside emission |
| stack allocation | `Sources/Driver/Build.swift:1759-1772` | `build` without `--dev`, `--lib` or `--coverage` | per class, then a serial whole-program solve |
| cross-class inlining | `Sources/Codegen/Inlining.swift:23-44` | `build` with Java IR, not `-O0`, without `--lib` | no |
| Java IR folding, unreachable blocks, phis, unused values | `Sources/Optimizer/Cleanup.swift:5-13` | Java IR on | per module |
| loop poll strip-mining | `Sources/Codegen/JavaIRLowering.swift:394-420` | Java IR on | per module |
| null and slot knowledge | `Sources/Codegen/SlotValues.swift:57` | always | per module |
| slot load and store forwarding on text | `Sources/Codegen/IRForwarding.swift:14-24` | always | per module |
| unused declaration trim | `Sources/Codegen/IRTrim.swift:165` | always | per module |

Clang then runs at `-O0` (default) or `-O2`.

- **Cost:** the Java IR passes repeat until nothing changes. The text passes are O(T).
- **Data and lifetime:** per method or per module, except `StackObjects`, which lives in `CodegenContext`.
- **Bottleneck:** to be measured.

#### Instruction selection and register allocation

Both are delegated to Clang and LLVM. Spacebound has no machine IR, instruction selector or register allocator. It passes only `-O0` or `-O2` and `-ffunction-sections` for IR modules (`Sources/Driver/OptimizationLevel.swift:47`). Time and memory are Clang's; see [03_COMPILATION_SPEED_AUDIT.md](03_COMPILATION_SPEED_AUDIT.md).

#### Code emission (LLVM IR text)

- **Files and entry:** `generateModuleLenient` (`Sources/Codegen/Codegen.swift:661-676`), `ModuleGen.runLenient` (`Sources/Codegen/Codegen.swift:795-1013`), `MethodEmitter` (`Sources/Codegen/Codegen.swift:1869-12296`) with extensions in 23 other files.
- **In and out:** class, analyses and `CodegenContext` (`Sources/Codegen/Codegen.swift:210-393`) to module bytes, diagnostics, consulted layouts and inlined symbols.
- **Which modules:** classes with reached methods, their superclasses, every loaded interface and every reached class (`Sources/Driver/Build.swift:1791-1812`).
- **Data and lifetime:** one `ModuleGen` per module and one `MethodEmitter` per method. Module bytes are dropped once the file is written.
- **Depends on:** `Analysis`, `Optimizer`, the runtime's C symbol names.
- **Concurrency:** parallel per module (`Sources/Driver/Build.swift:1975`). Workers share a lock-protected memo (`Sources/Codegen/Layout.swift:1741`).
- **Cost:** O(I) per emission plus O(T) text passes. Some methods are emitted more than once.
- **Caches:** the module index can skip a module entirely.
- **Bottleneck:** see [04_SWIFT_PERFORMANCE_AUDIT.md](04_SWIFT_PERFORMANCE_AUDIT.md); not re-measured here.

#### Object files

Clang writes the objects (delegated).

- **Files and entry:** batching (`Sources/Driver/BackendExecutor.swift:101-107`), `clang -c -x ir` (`Sources/Driver/ObjectCompiler.swift:175-203`), line tables (`Sources/Driver/LineTableFiller.swift:23`).
- **In and out:** `.ll` files to Mach-O or ELF objects with DWARF line tables. `LineTableFiller` copies the line table into the `sb_lines` section and recompiles the module when the room is too small (`Sources/Driver/ObjectCompiler.swift:127-141`).
- **Data and lifetime:** `.ll` and `.o` files in `$TMPDIR/spacebound-build-<UUID>`, removed when the build ends, also after a failure (`Sources/Driver/Build.swift:1774-1784`).
- **Concurrency:** up to `jobs` compile threads and two finalize threads. A batch holds 16 to 64 modules or 8 MiB. Clang runs one `cc1` process per module of a batch (PERF-001).
- **Cost:** Clang time and one Clang process tree per worker.
- **Caches:** object cache (section 5).
- **Bottleneck:** process start per module, see PERF-001.

#### Linking

Delegated to ld64 or the Linux linker through the Clang driver.

- **Files and entry:** `Sources/Driver/Build.swift:2178-2275`, dead-code flags (`Sources/Driver/OptimizationLevel.swift:78-83`).
- **In and out:** module objects, runtime and launcher objects and library archives to an executable. Archives are linked whole.
- **Data:** the command line, in a response file when long (`Sources/BuildSupport/ProcessRunners.swift:29-36`).
- **Depends on:** Clang, ld.
- **Concurrency:** one process.
- **Cost:** ld's. For the stamp, every `--lib` archive is read and hashed again (`Sources/Driver/Build.swift:2183-2189`).
- **Caches:** the link stamp skips an unchanged link (`Sources/Driver/Build.swift:2191-2206`).
- **Bottleneck:** to be measured.

#### Runtime integration

- **Files and entry:** `runtime/`, runtime sources (`Sources/Driver/Build.swift:2392-2424`), generated launcher (`Sources/Driver/Build.swift:2556-2690`), resource image (`Sources/Driver/Build.swift:2482-2554`).
- **In and out:** runtime C, generated `_launcher.c` (`main`, tables, registration symbols, resources through `.incbin`) to two objects.
- **Data and lifetime:** each module registers its class through data in a linker section and, when needed, a constructor (`Sources/Codegen/Codegen.swift:1600`, `Sources/Codegen/Codegen.swift:1708-1712`).
- **Depends on:** Clang; the runtime ABI version (`Sources/Driver/Toolchain.swift:29`).
- **Concurrency:** both objects are jobs in the backend pool.
- **Cost:** the runtime is compiled at `-O2` in every profile (`Sources/Driver/ObjectCompiler.swift:49`), once per cache.
- **Caches:** object cache, keyed by the whole runtime text.
- **Bottleneck:** to be measured.

#### Executable generation

- **Files and entry:** `Sources/Driver/Build.swift:2213-2265`; Swift packages in `Sources/SwiftInterop/SwiftPackage.swift:32`.
- **In and out:** link into a temporary directory beside `-o`, then `rename`. A failed build leaves the old output. A Swift library is a static archive per target slice.
- **Data and lifetime:** the temporary directory is removed after the link.
- **Concurrency and cost:** serial, one rename.
- **Caches and bottleneck:** none.

#### Caching and incremental compilation

See section 5.

#### Diagnostics

- **Files and entry:** `UnsupportedDiagnostic` (`Sources/Analysis/Diagnostics.swift:18`), `BuildError` (`Sources/BuildSupport/BuildError.swift:5`), `--why` (`Sources/Driver/Build.swift:141-256`), exit statuses (`Sources/spacebound/Spacebound.swift:840-882`).
- **In and out:** failures to messages on stderr and counts in `--stats-json`.
- **Data and lifetime:** verification and codegen collect every diagnostic before failing. `--inventory fail-fast` stops codegen at the first.
- **Depends on:** `Analysis` types, also from `BuildSupport`.
- **Concurrency:** diagnostics from workers are sorted before printing.
- **Cost:** O(diagnostics). No caches. Message quality is covered by the DX findings in 15_FINDINGS.md.

### 2.2 How many times one method is processed

A reachable method passes through these steps in one cold build:

1. Bytes in the class file, kept as `code: [UInt8]`.
2. `[Instruction]`, decoded for every method of every parsed class.
3. A rewritten copy, decoded again, if it has a custom `invokedynamic`, an old class literal or a dead branch.
4. Reachability scan or summary replay, once per pass.
5. Verifier fixed point over blocks. Entry frames are kept.
6. Stack analysis, unless `--dev`: an emitter is built for each method and recomputes the per-instruction frames (`Sources/Codegen/Codegen.swift:1996`). A second fixed point follows, then selected instructions are emitted to text and searched.
7. At `-O2`, short methods are emitted once more as inline candidates.
8. Module generation: a new emitter recomputes the frames again. At `-O2` the Java IR is built, optimized and lowered. `SlotValues` reads each line and `forwardingSlots` rewrites the body. A method with a frame-result variant is emitted twice.
9. The module text is trimmed, hashed, scanned for class names and written.
10. Clang parses and compiles it, and `LineTableFiller` reads the DWARF table back.

## 3. Ownership, lifetime and state

- **Front-end data.** `Universe`, the driver's `workingClasses`, the reachability session and the class catalogs live until `buildExecutable` returns. The same classes are held in `universe.app`, `universe.all`, `universe.jdkPinned`, `universe.hierarchy`, `workingClasses`, the session and two catalog caches (ARCH-010).
- **Analyses.** Released after module generation (`Sources/Driver/Build.swift:1997`).
- **Codegen.** `CodegenContext` is a value that holds the hierarchy, slot tables and method sets. Workers capture it in `@Sendable` closures. A `GeneratedModule` keeps digests and diagnostics, not the IR (`Sources/Driver/Build.swift:1848-1862`).
- **Shared mutable state within a build.** `LazyClassCatalog` and `OnDemandJDKCatalog` (one `NSLock` each), `BackendExecutor` (one `NSCondition`), `CodegenMemo`, `ReachabilitySummaryStore`, `FormatCollectionCache`.
- **Process-wide state.** The descriptor cache, library metadata caches (`Sources/Driver/Universe.swift:81-118`), the jmod cache (`Sources/ClassFile/Jmod.swift:73`), `BuildCancellation.shared` (`Sources/BuildSupport/Clang.swift:13`) and the Clang environment captured once (`Sources/Driver/BuildRecord.swift:123-125`).
- **Environment variables.** `Driver` and `Codegen` read `SPACEBOUND_*` variables directly. `SPACEBOUND_STRIP_LENGTH` changes generated code and is in no cache key, which `docs/java-ir.md:45` documents.

## 4. Concurrency model

Foundation `Thread`s with 16 MiB stacks and locks. The compiler targets use no Swift concurrency.

| Stage | Parallel? | Mechanism |
|---|---|---|
| toolchain probe, fingerprint, jar indexing, parsing, JDK admission | no | |
| reachability | no | single thread |
| verification | per method | `parallelMap` (`Sources/Driver/Parallel.swift:68-97`) |
| stack analysis | per class, then serial solve | `parallelMap` |
| layout, inlining, module index | no | |
| module generation | per module | `parallelMap` |
| Clang | per batch | `BackendExecutor` threads (`Sources/Driver/BackendExecutor.swift:33`) |
| line tables and cache store | up to 2 threads | finalize pool |
| link | no | one linker process |

`-j` defaults to the processor count and is capped at twice that (`Sources/Driver/Parallel.swift:7-29`). From 1,024 modules on, generation and Clang overlap and share the budget: a third for generation and the rest for Clang (`Sources/Driver/Build.swift:1874-1881`). Measured scaling is in [05_PARALLELISM_AUDIT.md](05_PARALLELISM_AUDIT.md).

## 5. Caches

```mermaid
flowchart LR
  subgraph cache["cache directory (--cache-dir, SPACEBOUND_CACHE_DIR or the user cache)"]
    B["builds/: build records, file digests, toolchain probe"]
    R["reachability/: manifests and method summaries"]
    Y["layout/: vtable slots and class shapes"]
    M["module-index/v2/: per-module records"]
    O["objects/: content-addressed .o with digests"]
    L["links/: link stamps"]
    P["packs/: .sbmeta and .a"]
  end
```

| Layer | Key | Invalidated by | Saves |
|---|---|---|---|
| build record (`Sources/Driver/BuildRecord.swift:131-178`) | options, tools, JDK file identities, SHA-256 of inputs and runtime | any of these | the whole build |
| file digests (`Sources/Driver/DigestCache.swift:15`) | size, times, inode | file change | reading unchanged files |
| toolchain probe | Clang identity and environment, `--version` compared | Clang change | `-dumpmachine` |
| reachability summaries (`Sources/Driver/ReachabilityCache.swift:75`) | class digest and variant, inside a context key with member shapes | a member or hierarchy change in any input class misses all | bytecode scans |
| layout (`Sources/Driver/LayoutCache.swift:89`) | class shapes and lambda sites | shape change | vtable numbering |
| module index | global key, then module source digest, signature and recorded dependencies | ARCH-004, ARCH-005, CACHE-008 | IR generation and Clang |
| object cache (`Sources/Cache/ObjectCache.swift:21`) | SHA-256 of IR or C inputs, flags and toolchain | input change | Clang |
| link stamp | object digests, runtime, launcher, archives, flags, output identity | any of these | the link |

The object cache stores a SHA-256 beside each object and checks it on reuse (`Sources/Cache/ObjectCache.swift:111-125`).

**Incremental compilation.** If nothing changed, the build record ends the build. Otherwise the front end runs again: loading, reachability (with summaries), verification of every method, layout and stack analysis. The module index then decides which modules to regenerate. Its global key holds whole-program facts (`Sources/Driver/ModuleObjectIndex.swift:152-226`), so adding a method or class regenerates every module (ARCH-004). Field offsets and sizes are recorded as dependencies since commit `c4cb4088`.

Two paths can still link a stale object. Both were found by reading the code and were not executed:

- A record kept from an older version of a module is checked only against the metadata of the last build (CACHE-008).
- A lambda class embeds the names of its interfaces and all their superinterfaces as strings, and no dependency records them (ARCH-005).

`--verify-module-index` would report both, and it is off by default.

**Dependency packs.** `pack create --from-project` compiles the dependency classes alone, with exact roots. `CodegenContext` turns direct calls on whenever it has a compiled-method set and no upstream library (`Sources/Codegen/Codegen.swift:385-391`), and `runLib` passes such a set for exact roots (`Sources/Driver/Lib.swift:600`, `Sources/Driver/Pack.swift:755`). A pack method that calls an overridable method, even on `this`, can then skip the application's override (CODEGEN-001). This was not executed.

`watch` polls the inputs and calls `runBuild` for each change (`Sources/Driver/Watch.swift:244-378`). No universe, analysis or reachability session survives from one rebuild to the next. Measurements are in [08_INCREMENTAL_COMPILATION_AUDIT.md](08_INCREMENTAL_COMPILATION_AUDIT.md).

## 6. Architectural problems

Fix costs are engineering estimates. No benefit below was measured on this commit.

| ID | Priority | Status | Problem | Cost to simplify | Benefit |
|---|---|---|---|---|---|
| CACHE-008 | P0 | open | old module records are reused without checking what they were built against | 1-2 days | removes a wrong-output path in cached builds |
| CODEGEN-001 | P0 | open | project-probed packs are compiled as if the program were whole | 1 day | application overrides are honoured; speed cost in pack code to be measured |
| ARCH-005 | P0 | partly-fixed | dependencies are inferred from emitted symbols and a few side sets | 1 day for lambdas, 1-2 weeks for recording accessors | correct incremental builds |
| ARCH-004 | P1 | open | whole-program facts in per-class modules and in the index key | 3-5 weeks | API edits regenerate dependents only; time saved to be measured |
| ARCH-006 | P1 | partly-fixed | reachability is serial and several passes start over | 3-6 weeks | edit-loop latency, to be measured |
| ARCH-001 | P2 | open | very large types and functions | 2-3 weeks | review and testing; no run-time effect |
| ARCH-002 | P2 | open | LLVM is reached only through text files | 2-3 weeks to record facts; months to replace text | fewer text passes, to be measured |
| ARCH-003 | P2 | open | JDK knowledge in many hand-kept tables | 3-6 weeks | one place to change for a hook |
| ARCH-009 | P2 | open | other passes use the emitter as their model of bytecode | 3-6 weeks | no matching on IR text; fewer emissions, to be measured |
| ARCH-010 | P2 | open | loaded classes in several maps synchronized by hand | 2-3 weeks | fewer synchronization bugs; needed for parallel loading |
| ARCH-007 | P3 | open | `build`, `lib` and `pack` orchestrate separately | 2-3 weeks | the same rules and parallelism for libraries |
| ARCH-008 | P3 | partly-fixed | responsibilities cross target boundaries | about 1 week | clarity |

**Circular dependencies.** The SwiftPM targets form a DAG. Logical cycles exist. Reachability needs predicates from `Codegen`, which `Driver` passes in (`Sources/Driver/Build.swift:840-850`, `Sources/Driver/OpenJDK.swift:1139`). Stack analysis runs the emitter, and the emitter reads the analysis result (ARCH-009). Shell expansion and reachability feed each other in a loop (`Sources/Driver/Build.swift:953-968`).

**Coupling.** `MethodEmitter` holds all per-method state, and 23 files besides `Codegen.swift` extend it. Module dependencies rely on symbol mangling.

**God objects (ARCH-001).** `MethodEmitter` is 10,428 lines, and its `emitIntrinsic` alone is 4,870 (`Sources/Codegen/Codegen.swift:6719-11588`). `buildExecutable` is one function of 1,604 lines with 47 statistics variables (`Sources/Driver/Build.swift:1336-1395`). `isIntrinsic` is 1,277 lines (`Sources/Codegen/Layout.swift:286-1562`). `ReachabilitySession` is 2,654 lines.

**Implicit contracts.** Whether the program is closed is not a parameter. `CodegenContext` infers it from `compiledMethods` and `libs`, and the pack path satisfies the test while being open (CODEGEN-001).

**Duplicated responsibilities.** What the runtime provides is listed separately in `isIntrinsic`, `emitIntrinsic`, `isHookedJDKBody`, `noteHookEdges` and several class sets (ARCH-003). `build` and `lib` repeat orchestration with different rules (ARCH-007). At `-O2` there are two code paths, direct emission and Java IR lowering, that must agree (`Sources/Codegen/JavaIRLowering.swift:5-12`).

**Leaky abstractions.** `BuildRequest` mixes user options with internal state. The class parser returns lowered code, not the class file. Analyses read emitter output text.

**Unnecessary indirection.** `failKeepingTemp` only rethrows (`Sources/Driver/Build.swift:1782-1784`). Method summaries are computed only to be logged (`Sources/Driver/Build.swift:1813-1824`). A legacy index loader remains for a test (`Sources/Driver/ModuleObjectIndex.swift:528`).

**Module fragmentation.** The small targets (`Hashing`, `Library`, `BuildSupport`, `Cache`) cost little. The fragmentation that matters is one type spread over 24 files without a boundary between them.

**Hidden mutable global state.** Listed in section 3. None of it was found to change output, except the documented strip length.

**Repeated transformations.** Besides section 2.2: Java IR dominators are computed twice per method (`Sources/Codegen/JavaIRLowering.swift:342`, `Sources/Codegen/JavaIRLowering.swift:404`), library slot layout is checked twice on a layout cache miss (`Sources/Driver/Build.swift:1701`, `Sources/Driver/Build.swift:1714`), `--lib` archives are hashed for validation and again for the link stamp, and each slice of a Swift library repeats the whole build.

**Redundant representations.** Code bytes and instruction arrays; `ClassFile` and a synthetic `ClassFile` view of `LibMeta`; the class maps of section 3; SSA values lowered back into stack slots that LLVM must promote again.

**Unnecessary serialization and filesystem work.** `lib` writes every `.ll` before looking in the cache, then reads all of them back to compute `modules_sha256` for the statistics, also without `--stats-json` (`Sources/Driver/Lib.swift:685-734`). `scripts/check-phase9.sh:127` compares that value, so a replacement must keep it. The runtime text is read again for the cache key after the fingerprint has hashed it (`Sources/Driver/Build.swift:2392-2424`). Statistics JSON is built on every successful build and kept in the build record (`Sources/Driver/Build.swift:2286-2291`). The module index file is rewritten whole.

**Passes that could be fused.** Trim, digest and dependency scan walk the same module bytes one after another, and the emitter already knows the classes it names. Stack analysis and module generation could share recomputed frames, at a memory cost. The two dominator computations can be one.

**Barriers to parallel compilation.** Reachability and class loading are serial and must finish first. Layout, the stack solve, inlining and the module index are serial. Catalog locks cover reads, and one also covers parsing. Swift slices build one after another.

**Barriers to incremental compilation.** The global key (ARCH-004). Index soundness (ARCH-005, CACHE-008), which must be fixed before the key can shrink. Whole-program reachability, numbering and stack analysis on every build. No in-memory state between `watch` rebuilds.

## 7. Rewrite or incremental change?

Incremental change is enough. The problems are local to identifiable parts: the module index, the reachability driver, the emitter's side channels and the orchestration code. Each can change behind existing types (`Universe`, `MethodAnalysis`, `CodegenContext`, `BackendExecutor`) and be checked with the JVM comparison gates, `--verify-module-index`, `--verify-reachability` and `scripts/compare-ir.py`, which shows that a refactor left every module's IR unchanged. The P0 items are days of work or less.

One change is hard to make in small steps: replacing the text emitter with an IR builder. There are 2,416 `emit("` calls in `Codegen`, plus the JDK hooks around them. Nothing measured for this report justifies it. A rewrite of the whole compiler would also have to rebuild the JDK knowledge (about 2,700 string literals naming JDK classes and about 1,600 runtime C functions), which is the part that is hardest to replace. [14_ARCHITECTURAL_ALTERNATIVES.md](14_ARCHITECTURAL_ALTERNATIVES.md) compares the options.
