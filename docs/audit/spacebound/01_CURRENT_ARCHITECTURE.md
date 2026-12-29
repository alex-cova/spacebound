# 01 — Current architecture

Reconstructed from source at commit `c728d850` (main, 2026-12-29). Line numbers refer to that commit. Measured costs come from [02_PERFORMANCE_BASELINE.md](02_PERFORMANCE_BASELINE.md); finding IDs refer to [15_FINDINGS.md](15_FINDINGS.md).

## 1. What Spacebound is

A whole-program AOT compiler from JVM class files to a native executable. It is written in Swift (about 53,000 lines in `Sources/`), emits one textual LLVM IR module per Java class, and uses the system Clang as assembler-compiler and linker driver. Every executable links a C runtime (`runtime/spacebound_runtime.c`, 34,528 lines plus 21 headers, 55,154 lines in total) that is compiled from source by the build itself and cached. JDK classes come from a pinned JDK's `jmods` and are compiled with the same pipeline when reachable; about 100 JDK classes are replaced by Java sources in `runtime/java/` (106 files, 11,540 lines, precompiled to `runtime/classes/`).

| Module (`Package.swift`) | Lines | Files | Role |
|---|---:|---:|---|
| `ClassFile` | 3,806 | 17 | class-file parser, constant pool, disassembler, JAR/JMOD indexes, `.sbmeta` schema (`LibMeta.swift`) |
| `Analysis` | 10,857 | 27 | reachability (worklist), framework/reflection rules, format-string proofs, verifier (type dataflow), hierarchy |
| `Optimizer` | 1,175 | 6 | experimental SSA "Java IR" (`--java-ir`) and summaries |
| `Codegen` | 22,911 | 40 | LLVM IR text emission (`Codegen.swift` alone is 13,936 lines / 702 KB), layout, vtables, stack-allocation analysis, JDK "hooks" |
| `Driver` | 13,265 | 36 | build orchestration, caches, Clang/ld invocation, packs, libraries, Swift bindings, Spring helper, watch |
| `Cache` | 320 | 3 | SHA-256 (CryptoKit on Apple), content-addressed object store |
| `Library` | 3 | 1 | empty `public enum Library {}` stub, never used |
| `spacebound` (CLI) | 1,009 | 3 | swift-argument-parser commands: `build`, `watch`, `lib`, `pack`, `swift`, `cache`, `clean`, `dump`, `jdk-inventory`, `version` |

External dependencies: `swift-argument-parser` (CLI) and `ZIPFoundation` (JAR/JMOD reading). Implicit toolchain dependencies: Clang and ld64 (Xcode), a JDK 21 with `jmods` for default builds, `ar` for libraries, `libcompression` on macOS.

## 2. Pipeline

```mermaid
flowchart TD
  CLI["CLI: Sources/spacebound/Spacebound.swift<br/>BuildOptions → BuildRequest"] --> RB["runBuild (Build.swift:363)"]
  RB --> TC["probeBuildToolchain<br/>clang --version / -dumpmachine<br/>(cached per clang path+identity)"]
  RB --> FP1["fingerprint #1 (BuildRecord.swift:125)<br/>SHA-256 of every input file + runtime dir"]
  FP1 -->|record matches| UP["up to date: stop"]
  FP1 --> BE["buildExecutable (Build.swift:493, 1,433 lines)"]
  BE --> SPR["optional: makeSpringClasses (runs Spring on the JVM)"]
  BE --> UNI["prepareUniverse (Universe.swift)<br/>.sbmeta JSON + archive SHA-256<br/>JAR central-directory index (nested JARs inflated in memory)<br/>class dirs parsed eagerly"]
  UNI --> JDK["JDK admission + hierarchy shells (OpenJDK.swift)<br/>JmodClassIndex reads whole jmod into memory"]
  JDK --> RCH["reachability (OpenJDK.swift:937 → Analysis/Reachability.swift)<br/>worklist RTA-like, lazy class loading,<br/>framework + reflection rules, per-method summaries<br/>1..N outer passes"]
  RCH --> VER["verification: analyzeMethod per method<br/>(Analysis/Dataflow.swift) parallelMap"]
  VER --> LAY["layout: vtableSlots + sharedVtableNumbers + CodegenContext"]
  LAY --> STK["StackObjects: objectUses per class (parallel) + whole-program fixed point"]
  STK --> MOI["ModuleObjectIndex: global key + per-class metadata digests"]
  MOI --> GEN["module generation (parallelMap, one module per class)<br/>ModuleGen/MethodEmitter → [String] lines → String<br/>trimUnusedIRDeclarations → SHA-256 → dependency scan<br/>object cache lookup → write .ll"]
  GEN -->|IR file| BEX["BackendExecutor: persistent workers<br/>clang -c -x ir (16–64 modules per driver, one cc1 each)<br/>LineTableFiller patches sb_lines; ObjectCache.store"]
  BE --> RT["runtime .c + generated _launcher.c<br/>(class tables, resource image) → clang"]
  BEX --> LNK["link stamp check → clang (ld64)<br/>-dead_strip -no_exported_symbols -x → rename"]
  RT --> LNK
  LNK --> FP2["fingerprint #2 (inputs hashed again) → BuildRecord"]
```

### 2.1 Stage inventory

| Stage | Entry point | Input → output | Main data structures | Concurrency | Complexity / notes |
|---|---|---|---|---|---|
| CLI, configuration | `Sources/spacebound/Spacebound.swift` (`Build`, `BuildOptions`) | argv → `BuildRequest` (`Build.swift:17`) | value struct | serial | validation of exclusive flags; `-j` unbounded (CONC-002) |
| Toolchain probe | `probeBuildToolchain` (`Toolchain.swift:70`) | clang path → version + triple | JSON file `builds/toolchain-<key>.json` | serial | 2 subprocesses ≈ 136 ms when not cached; key uses the `/usr/bin/clang` shim's identity (SEC finding on stale probe) |
| Build fingerprint | `fingerprint(of:)` (`BuildRecord.swift:125`) | inputs, runtime dir, options, JDK file identities → digest | `contentParts`: SHA-256 per file | serial | O(input bytes); run before and after every non-trivial build (PERF-006) |
| JAR loading, ZIP | `ClassSource.buildIndex` (`ClassIndex.swift:47`), `JarReader` | JAR → `ClassIndex [binaryName: ClassLocation]` | `ZIPFoundation.Archive` | serial; reads under one `NSLock` (`LazyClassCatalog.swift:8`) | central directory read once per JAR; nested JARs are fully extracted into memory to index them and again to read |
| JMOD loading | `JmodClassIndex.init` (`Jmod.swift:160`), `JmodLoader.loadJavaBase` (`Jmod.swift:39`) | 20 MB `java.base.jmod` → entry map | `Data` of the whole file | under catalog lock | `loadJavaBase` rereads and rescans the whole jmod on every call, with a linear `wanted.contains` per entry (PERF-007) |
| Class-file parsing | `ClassFile.parse` (`ClassFile.swift:122`) | bytes → `ClassFile` | eager constant pool (`[ConstantPoolEntry?]`, every Utf8 decoded to `String`), every `Code` attribute disassembled to `[Instruction]`, raw `code` bytes kept too, SHA-256 of the bytes | serial (class dirs in `prepareUniverse`), lazy JAR classes parsed on demand during reachability | O(bytes); eager decoding of everything in each loaded class |
| Dead-branch folding | `withoutDeadBranches` (`Analysis/DeadBranches.swift:51`) | `ClassFile` → `ClassFile` | rewritten `CodeAttribute` | per class at load | JDK "questions with one answer" folded |
| Hierarchy | `ClassHierarchy` (`Analysis/Hierarchy.swift:56`) | `[String: ClassFile]` | dictionary keyed by `String`; linear `methods.first(where:)` lookups | value type copied into sessions | rebuilt from scratch by `syncUniverseAfterReachability` and admission (`ClassHierarchy(classes:)`) |
| Reachability | `computeProgramReachability` (`OpenJDK.swift:937`), `ReachabilitySession` (`Reachability.swift:139`) | entry methods → `ReachabilityResult` (methods, classes, sites, reflection facts) | `Set<MethodRef>` (three `String`s + cached hash), `sitesByRoot`, `objectsByRoot`, resolve caches cleared on every class load | serial | worklist with RTA-style virtual-site/object matching; up to 10 shell-expansion rounds plus reflection/expression/full passes, each a fresh session; persistent per-method action summaries replay unchanged methods (`ReachabilitySummary.swift`) |
| Framework rules | `FrameworkRules.swift`, `ReflectionInference.swift`, `SpringReflection.swift`, `FormatClosure.swift` | call sites → extra roots, dead invokes | pattern matches on JDK/Spring/Jackson/Thymeleaf names | inside reachability | about 2,400 string literals naming JDK classes across `Analysis`, `Codegen`, `Driver` (ARCH-003) |
| Verification | `analyzeMethod` (`Analysis/Dataflow.swift:54`) | method → `MethodAnalysis` (blocks, `[offset: Frame]` before every instruction) | `Frame { locals: [Slot], stack: [JvmType] }`, `JvmType.object(String)` | `parallelMap` over sorted methods | O(instructions × frame width × iterations); no `StackMapTable`; frames retained for every method until codegen ends (MEM-001) |
| Layout and dispatch numbering | `vtableSlots` (`Layout.swift:1897`), `sharedVtableNumbers` (`VtableNumbers.swift:42`), `instanceLayout` (`Layout.swift:1796`) | all classes → slot numbers, field offsets | `[String: Int]` keyed `"name\ndescriptor"` | serial | global: one numbering for the whole program (CACHE-002) |
| Stack allocation | `objectUses` + `StackObjects.init` (`Codegen/StackObjects.swift`) | methods → frame-placed objects, `into` variants | bitsets per method | `parallelMap` + serial fixed point | skipped by `--dev` |
| Java IR (experimental) | `buildFunction`, `optimize` (`Optimizer/`), `JavaIRLowering.swift` | bytecode → SSA → LLVM text through the same emitter | `Function`, `Block`, `JavaOperation` | per module | off by default (`--java-ir`) |
| IR emission | `generateModuleLenient` (`Codegen.swift:625`), `ModuleGen`, `MethodEmitter` (`Codegen.swift:2673`, about 10,200 lines) | class + analyses → LLVM IR text | `[String]` lines; `SlotValues` re-parses every emitted line (`SlotValues.swift:57`); 760 runtime `declare`s emitted per module (`Codegen.swift:968–1759`) then removed by `trimUnusedIRDeclarations` (`Codegen.swift:2363`) | `parallelMap` over modules | O(IR bytes) several times per module: emit, join, trim (byte scan + hash table), stats scan (`reflectionMetadataBytesEstimate`, `Build.swift:2399`), SHA-256, dependency trie scan, file write (PERF-002..005) |
| Module index | `ModuleObjectIndex` (`ModuleObjectIndex.swift:113`) | context + modules → reusable object digests | text file per global key under `module-index/v2/` | serial | global key covers class names, superclasses, vtable numbering, compiled/required method sets; dependencies found by scanning IR text for `sb_<class>` symbols (CACHE-001) |
| Object compilation | `BackendExecutor` (`BackendExecutor.swift:32`), `ObjectCompiler` (`ObjectCompiler.swift`) | `.ll` files → `.o` | queue under one `NSCondition` | `jobs` compile threads + up to 2 finalize threads; Clang drivers with 16–64 modules, one `cc1` process per module | Clang parses textual IR again; DWARF line table emitted and then re-encoded by `LineTableFiller.swift` |
| Runtime and launcher | `runtimeSources`, `launcherSource` (`Build.swift:2025`, `2166`) | runtime C + generated C | resource image file `_resources.bin` | 2 support jobs in the backend pool | runtime compiled from source when not in the object cache (0.4 s at `-O0`) |
| Linking | `runClang` with objects + archives (`Build.swift:1867`) | objects → executable (atomic `rename`) | link stamp file per `-o` | serial | `-all_load` for library archives |
| Caching | `ObjectCache` (`Cache/ObjectCache.swift`), `BuildRecord`, `ReachabilityCache`, `ModuleObjectIndex`, packs | — | content-addressed `.o` by input key, hard links in/out | concurrent builds safe by atomic rename | lookup checks only `size > 0`; prune walks the whole cache when a build has ≥ 100 misses |
| Incremental reachability | `ReachabilityCache.swift`, `ReachabilitySummary.swift` | per-method action lists keyed by class digest + session config | binary summary file per context (`.bin`, `.fmt`) | serial | any member-shape change misses every summary of the context |
| Diagnostics | `UnsupportedDiagnostic` (`Analysis/Diagnostics.swift`), `BuildError` (`Build.swift:112`), `explain`/`--why` | errors → stderr | path explanations from `foundIn` | — | see [12_DIAGNOSTICS_AUDIT.md](12_DIAGNOSTICS_AUDIT.md) |

### 2.2 How many times one method is processed

A reachable method passes through these representations in one cold build:

1. Bytes in the class file (kept as `code: [UInt8]`).
2. `[Instruction]` decoded at parse time for every method of every loaded class, reachable or not.
3. A second `CodeAttribute` when `withoutDeadBranches` rewrites it.
4. Reachability scan (constant-pool resolution repeated per call site).
5. Verifier frames: one `Frame` per instruction, kept until code generation ends.
6. Stack-allocation summary (`objectUses`), another abstract interpretation.
7. LLVM IR text, built as `[String]`, joined, trimmed (copied twice), hashed, scanned for dependencies and statistics, written to disk.
8. Optional: Java IR SSA (`--java-ir`), and for stack-placed results a second emission of the whole method (`into` variant).
9. Clang: textual IR parsed into LLVM IR, then MIR, then an object with DWARF line info.
10. `LineTableFiller` reads the object's DWARF line program and patches `sb_lines`.

None of these representations is streamed or released per method; the verifier frames and parsed classes for the whole program are alive at the same time as module generation.

## 3. Ownership, lifetime and state

- **Shared read-only state** during code generation: `CodegenContext` (`Codegen.swift:195`), a value type holding the `ClassHierarchy` (all `ClassFile`s), slot tables, override index, method sets and closures. It is captured by `@Sendable` closures and copied by value into every worker.
- **Mutable shared state**: `LazyClassCatalog` and `OnDemandJDKCatalog` (`@unchecked Sendable`, one `NSLock` each), `BackendExecutor` (one `NSCondition` for queues and stats), `ReachabilitySummaryStore`, `FormatCollectionCache`, and process-wide environment reads (`SPACEBOUND_*` variables read in many places).
- **Hidden global state**: Clang environment variables captured once (`clangEnvironment`, `BuildRecord.swift:117`); `Bundle.main.executablePath` used as compiler identity (fingerprint uses its file identity; the module index hashes the whole 10 MB executable on every build, `ModuleObjectIndex.swift:133`).
- **Lifetime**: everything lives until `buildExecutable` returns. `analyses` is released only after module generation (`Build.swift:1656`).
- **Temporary files**: one `spacebound-build-<UUID>` directory under `$TMPDIR` per build with every `.ll` and `.o`; kept on failure; argument response files per Clang call above 1,000 arguments.

## 4. Concurrency model

Foundation `Thread`s with 16 MiB stacks and locks; no Swift concurrency (2 incidental `async` mentions).

| Stage | Parallel? | Mechanism |
|---|---|---|
| toolchain, fingerprint, JAR indexing, class parsing, JDK admission | no | — |
| reachability (including lazy class loading and parsing) | no | single session |
| verification | yes | `parallelMap(width: jobs)` (`Parallel.swift:44`) |
| stack-allocation uses | yes, then serial fixed point | `parallelMap` |
| module generation | yes | `parallelMap(width: jobs)` |
| Clang compilation | yes | `BackendExecutor`: `jobs` threads, each running one Clang driver at a time; pipelined with generation above 1,024 modules |
| line-table fill, cache store | yes | up to 2 finalize threads |
| link | no | one ld64 process |

Both the module generators and the Clang workers default to `activeProcessorCount` (18 here), so the pipelined phase runs up to 18 Swift threads plus 18 Clang processes plus 2 finalize threads on 18 cores. Measured scaling is in [05_PARALLELISM_AUDIT.md](05_PARALLELISM_AUDIT.md).

## 5. Caches

```mermaid
flowchart LR
  subgraph cache["~/Library/Caches/spacebound (or SPACEBOUND_CACHE_DIR, --cache-dir)"]
    B["builds/<sha(-o)>.json<br/>BuildRecord: fingerprint → skip everything"]
    T["builds/toolchain-*.json<br/>clang version + triple"]
    R["reachability/manifests + summaries/*.bin, *.fmt<br/>per-method scan actions"]
    M["module-index/v2/<globalKey>.txt<br/>module → (source digest, signature, object digest, deps)"]
    O["objects/xx/<key>.o<br/>content-addressed by IR text + flags + toolchain"]
    L["links/<sha(-o)>.stamp<br/>link inputs → skip relink"]
    P["packs/<name>/<key>/<br/>.sbmeta + .a"]
  end
```

| Layer | Key | Invalidated by | Saves |
|---|---|---|---|
| build record | everything incl. SHA-256 of all inputs | any byte | the whole build (≈ 40 ms observed) |
| reachability summaries | class source digest + session config + member-shape context | any member/hierarchy change in any class misses all | bytecode scan per method |
| module index | global key (class names, superclasses, vtable numbering, method sets, …) + module source digest + IR-symbol dependencies | global key changes invalidate every module; dependencies miss field-layout facts (CACHE-001) | IR generation and Clang per module |
| object cache | SHA-256 of IR text + Clang flags + toolchain | IR text change | Clang per module |
| link stamp | object digests + runtime + launcher + flags + `-o` | anything linked | the link |

## 6. Architectural problems

| ID | Problem | Evidence | Cost to fix | Benefit |
|---|---|---|---|---|
| ARCH-001 | **God objects.** `Codegen.swift` is 13,936 lines with a 10,200-line `MethodEmitter`; `buildExecutable` is one 1,433-line function with 76 mutable locals for statistics; `Reachability.swift` is 2,945 lines. | line counts above | medium: mechanical splits along existing seams (hooks, invoke, fields, exceptions, metadata) | lower review cost; prerequisite for any IR change |
| ARCH-002 | **Textual IR as the only interface** between Swift and the backend: generated, joined, re-scanned three times in Swift, written, and parsed again by Clang. `SlotValues` even recovers emitter state by parsing the emitter's own output text. | `SlotValues.swift:57`, `Codegen.swift:2363`, `Build.swift:2399`; profile in [04](04_SWIFT_PERFORMANCE_AUDIT.md) | low for the Swift-side scans; high to replace text | see PERF-002..005 |
| ARCH-003 | **JDK knowledge spread through every layer.** About 2,400 literal JDK class names in Analysis/Codegen/Driver, 89 Spring/Hibernate/Jackson names, 1,385 runtime C entry points, private JDK field layouts hard-coded (`FileSystemHooks.swift:302`). The verifier, reachability rules, codegen hooks and runtime must agree on each JDK internal. | grep counts; JAVA-001 | high | correctness across JDK builds; smaller trusted base |
| ARCH-004 | **Whole-program numbering inside per-class modules.** Vtable slot indices, the "no class below overrides" devirtualization, and the class-name set are compile-time constants in every module, so the module index puts them in a global key. Adding one method or class regenerates every module. | `ModuleObjectIndex.swift:141–196`; CACHE-002 measured | medium: move numbering into link-time symbols or one dispatch module | incremental API edits from O(program) to O(dependents) |
| ARCH-005 | **Dependency tracking by symbol scan.** Module dependencies are the classes whose mangled names appear in the IR. Facts that are inlined as numbers (field offsets, object sizes, `Unsafe` offsets) have no symbol, so their owners are not dependencies. | CACHE-001 (confirmed miscompile) | low–medium: record consulted classes in the emitter | correctness of every incremental build |
| ARCH-006 | **Reachability is a serial, monolithic, re-run analysis.** `findReachable` rebuilds the whole closure for shell-expansion rounds, reflection fallback, expressions and call classes; class loading and parsing happen inside it under a lock. | `Build.swift:716–856` | medium | edit-loop latency on framework apps |
| ARCH-007 | **Two pipelines.** `Build.swift` and `Lib.swift` (924 lines) duplicate admission, reachability and backend orchestration; `pack` and `swift` add more entry paths. | file inventory | medium | fewer divergent behaviours |
| ARCH-008 | **Module boundaries do not match responsibilities.** `Library` is an empty stub; the `.sbmeta` schema lives in `ClassFile`; `Driver` contains Spring JVM orchestration and Swift package generation; `ClassFile` depends on `Cache` only to SHA-256 every parsed class. | `Package.swift`, `Sources/Library/Library.swift` | low | clarity |

No circular module dependencies exist (`Package.swift` is a DAG: ClassFile → Cache; Analysis → ClassFile; Optimizer → Analysis; Codegen → Optimizer; Driver → all). The coupling problem is inside modules rather than between them.

### Passes that could be fused or dropped

- The three post-emission text scans (`trimUnusedIRDeclarations`, `reflectionMetadataBytesEstimate`, `ClassSymbolIndex.dependencies`) can be replaced by facts the emitter already knows when it writes a line (used runtime functions, emitted reflection tables, referenced classes).
- The second fingerprint after the build exists only to detect inputs changing during the build; file identities (size, mtime, inode) captured before the build detect the same race without rehashing.
- Verification and the stack-allocation use analysis both run an abstract interpretation over the same bytecode; `objectUses` could consume verifier frames.
- Class parsing decodes every method of every loaded class; reachability touches only reachable ones.

### What blocks parallel and incremental compilation

- Reachability and class loading are serial and must finish before any verification or codegen starts.
- Global numbering (ARCH-004) makes every module depend on every class's method list.
- `CodegenContext` is one large value with closures; there is no per-module dependency record beyond IR symbols.

## 7. Rewrite or incremental change?

The architecture works: it compiles Spring Boot and PetClinic, it has content-addressed caching, deterministic module ordering, and good diagnostics. The measured costs ([03](03_COMPILATION_SPEED_AUDIT.md)) are concentrated in a few places that can be changed one at a time: Clang `-O0` over verbose text, three Swift text scans, global numbering in the cache key, and serial whole-program reachability. None of them needs a rewrite. [14_ARCHITECTURAL_ALTERNATIVES.md](14_ARCHITECTURAL_ALTERNATIVES.md) compares the options.
