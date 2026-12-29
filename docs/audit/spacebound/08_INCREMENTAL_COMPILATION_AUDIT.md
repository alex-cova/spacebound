# 08 — Incremental compilation audit

What the caches do on each kind of change, measured on synthetic workloads and the Spring Boot fixture, plus one confirmed miscompilation. Cache design is described in [01 §5](01_CURRENT_ARCHITECTURE.md#5-caches); raw results are in `benchmarks/results/`.

## 1. Rebuild behaviour by change type

Workload `classes` (generator `benchmarks/generators/genjava.py`): N classes `C<i>` extending a shared `Base` and implementing a shared `Op` interface, called from group classes `G<g>`. Edits target class `C<N/2>`. Every edited binary was run and matched the JVM's output for the edited sources. Default profile, `-O0`, warm cache from the original inputs, edited class files staged at the original input path. Medians: 10 runs (N ≤ 100), 5 runs (N = 1,000), 3 runs (N = 10,000), 1 run (N = 50,000).

| Change | Modules regenerated / total (N = 1,000) | Objects compiled | Wall N = 100 | N = 1,000 | N = 10,000 | N = 50,000 |
|---|---|---:|---:|---:|---:|---:|
| nothing (same `-o`) | 0 / 1,196 | 0 | 0.048 s | 0.084 s | 0.456 s | 1.94 s |
| nothing, new `-o` (relink) | 0 / 1,196 | 0 | 0.376 s | 0.958 s | 7.40 s | 38.8 s |
| one method body | 1 / 1,196 | 1 | 0.419 s | 1.098 s | 8.34 s | 48.1 s |
| private method body | 1 / 1,196 | 1 | 0.423 s | 1.102 s | — | — |
| every method body of one class | 1 / 1,196 | 1 | 0.425 s | 1.106 s | — | — |
| static initializer | 1 / 1,196 | 1 | 0.418 s | 1.104 s | — | — |
| `static final int` constant (javac inlines it into one other class) | 3 / 1,196 | 2 | 0.454 s | 1.118 s | — | — |
| public method added (API) | **1,196 / 1,196** | 2 | 0.520 s | 1.381 s | 10.47 s | — |
| method added to the superclass of all classes | **1,196 / 1,196** | **1,002** | 0.663 s | 2.243 s | 19.49 s | — |
| default method added to a shared interface | **1,196 / 1,196** | **1,001** | 0.672 s | 2.269 s | — | — |
| cold (empty cache) | 1,196 / 1,196 | 1,198 | 1.125 s | 2.597 s | 19.92 s | 104.0 s |

### Spring Boot fixture (`fixtures/boot`, 34 dependency JARs, 11,201 classes, 86,117 reachable methods)

Corretto 21.0.11.10.1, `--missing-classes=runtime --reflection=app`, default profile, warm cache.

| Change | Wall | Reachability | Codegen | Link | Modules regenerated | Objects compiled |
|---|---:|---:|---:|---:|---:|---:|
| nothing | 0.05 s | — | — | — | 0 | 0 |
| new `-o` | 16.96 s | 9.20 s | 4.67 s | 0.68 s | 0 | 0 |
| one method body, no new constant-pool structure (`name` → `name.trim()`) | 17.75 s | 9.33 s | 4.94 s | 0.87 s | 1 | 2 |
| one method body adding a string concatenation (`"edited:" + …`) | 19.40 s | 10.55 s | 5.20 s | 0.85 s | 4 | 1 |
| the same edit rebuilt through Maven (Spring AOT renumbers two CGLIB classes) | 29.23 s | 16.70 s | 8.79 s | 0.84 s | 13,914 | 5 |
| cold | 34.94 s | 13.06 s | 11.37 s | 0.66 s | 13,914 | 13,916 |

The HTTP response of the edited binary reflected the edit (`{"message":"edited:Hi, Ada"}`).

## 2. What the measurements show

1. **Unchanged builds are fast** because the build record short-circuits after hashing the inputs (CACHE ok): 48 ms at 100 classes, 0.46 s at 10,000, 1.9 s at 50,000. The cost is the SHA-256 of every input file (`BuildRecord.swift:125`); there is no stat-only fast path.
2. **A one-method edit costs O(program), not O(change).** At 10,000 classes, 8.34 s for one regenerated module: input hashing twice (0.91 + 0.44 s), parsing all classes (0.37 s), reachability replay (1.21 s), verifying every reachable method again (0.65 s), stack-allocation analysis (0.26 s), module-index digests (0.63 s), fetching 10,285 objects into the temp directory by hard link (most of module generation's 1.81 s), linking 10,286 objects (0.58 s), and about 1.3 s of untimed work (temp-directory removal, index and stats writing). Only Clang is incremental. At 50,000 classes the same edit takes 48 s.
3. **API and hierarchy edits regenerate every module.** The module index has one global key that includes every class name, every superclass, the vtable slot numbering and the compiled-method sets (`ModuleObjectIndex.swift:141–196`). Adding one public method changes the numbering, so all 1,196 modules (or 10,286) regenerate their IR; the object cache then recompiles only those whose IR text changed (2 objects). Adding a method to a superclass or interface changes every subclass's vtable contents, so every subclass module is also recompiled by Clang (1,002 of 1,198 objects; at 10,000 classes 19.5 s, the same as a cold build).
4. **Reachability summaries are all-or-nothing per context.** The summary context key includes the member shape of every class (`ReachabilityCache.swift:85–175`). A body edit hits 101,582 of 101,591 summaries at 10,000 classes; an API edit misses all of them (0 hits), so reachability re-scans everything (2.7 s instead of 1.2 s).
5. **Summaries replay rather than skip.** On Boot a pure body edit still spends 9.3 s in reachability: 6.1 s replaying 258,002 recorded actions across 3 outer passes and 7.4 s of "scan" time (the two overlap within the phase timer). The closure is rebuilt from scratch on every build.
6. **The Spring AOT step defeats reuse.** Rebuilding the jar through Maven made Spring renumber methods inside two generated CGLIB classes (`Greeters$$SpringCGLIB$$0`, `$$FastClass$$0`, renamed constant-pool entries only). Their member shapes changed, which changed the reachability context (0 summary hits) and the module-index global key (13,914 modules regenerated). Objects were still reused by content (5 compiled).

## 3. Confirmed miscompilation from stale cached objects (CACHE-001, P0)

**Reproduction:** `evidence/regression-tests/incremental-field-layout/run.sh` (result `result-c728d85.txt`).

| Case | JVM | Incremental native build | Fresh native build |
|---|---|---|---|
| `B.read(A x) { return x.b; }`; a field is inserted before `b` in `A` | `b=2` | **`b=1`** | `b=2` |
| `B.set(A x, Object v) { x.o = v; }`; four `long` fields are removed before `o` in `A` | `direct=v0` | **`direct=null`** (writes 32 bytes past the new field, into the next object) | `direct=v0` |
| the second case under `SPACEBOUND_GC_STRESS=1000` | exit 0 | **SIGSEGV (139)** | exit 0 |

`B.class` and `Main.class` are byte-identical between the two versions; only `A.class` changes. The build reports `A` as "class structure/metadata changed" and `Main` as "dependency changed", but reuses `B`'s object.

**Root cause.** `ModuleObjectIndex` records a module's dependencies by scanning its IR text for `sb_<mangled class>` symbols (`ClassSymbolIndex.dependencies`, `ModuleObjectIndex.swift:57`). An instance field access is emitted as `getelementptr i8, ptr %recv, i64 <byteOffset>` with the offset computed from the owner's layout at codegen time (`Codegen.swift:4872`, `4908`), so no symbol of the owner class appears in the reader's module. The same applies to other compile-time constants taken from another class: object sizes for frame-allocated objects (`emitFrameObject(size: layout.size)`, `Codegen.swift:7172`), `Unsafe.objectFieldOffset` folding (`Codegen.swift:12918`), `VarHandle` offsets (`VarHandleHooks.swift:115`) and file-attribute layouts (`FileSystemHooks.swift:262`). `--verify-module-index` detects the stale object (`module-index check failed for B: reused object would differ`) but is not on by default and no test or CI gate exercises a cross-class layout change.

**Impact.** Silent wrong results and heap corruption in the default edit-build-run loop (the cache is on by default) after an ordinary edit: adding, removing, reordering or retyping a field of a class whose fields another class accesses directly.

**Fix (minimal).** Record a dependency on a class whenever the emitter consults its layout or any other derived constant: add the owner (and, for inherited fields, the declaring class) to the module's consulted set in `emitInstanceField`, `emitFrameObject`, `constantField` and the hook emitters, the same way `consultedInlines` is recorded today. The index's recursive metadata digest already covers field changes and superclass chains, so recording the dependency is sufficient. Acceptance: the regression script passes; `--verify-module-index` passes on the edit matrix; a randomized "edit one class, compare incremental vs fresh IR digests" test runs in CI.

**Status (working tree on `f9a4d44`, not committed): fixed.** Every layout lookup in code generation goes through `MethodEmitter.layout(of:)` or `ModuleGen.layout(of:)`, which record the class. `emitField` also records the class that the field reference names, and `constantField` the class of an `Unsafe`/`VarHandle` offset, whether or not the field is found. `generateModuleLenient` and `generateMetadataModule` return the set, and the driver adds its loaded classes to the module's dependencies (`ModuleObjectIndex.classDependencies`). Evidence:
- `evidence/regression-tests/incremental-field-layout/result-f9a4d44-fixed.txt`: every case ok, `--verify-module-index` exit 0.
- Test "Cross-class field layout: a moved field regenerates the classes that read it" (`Tests/DriverTests/DevelopmentProfileTests.swift`): fails on unfixed `f9a4d44` with 4 issues (the program prints `1` instead of `3`), passes with the fix. It runs in `swift test`, which CI runs on macOS and Linux.
- `evidence/regression-tests/edit-matrix-verify/results-f9a4d44.jsonl`: the 8 edits of the 1,000-class workload, each as a normal and a `--verify-module-index` build. All pass, and the number of regenerated modules per edit is the same as before the fix (body, private, clinit, classimpl 1; constant 3; api, interface, superclass all 1,196).
- `swift test` (228 tests), `scripts/check-dev-profile.sh` and `scripts/check-phase8.sh` pass.

The randomized incremental-versus-fresh test is not written yet.

## 4. What happens on other changes (source inspection)

| Change | Invalidated | Assessment |
|---|---|---|
| compiler binary | build record (file identity), module index (SHA-256 of the executable), reachability context (path + identity), object keys (version string only) | the object cache keys on `Toolchain.version` ("0.1.0"), not on the compiler binary: a rebuilt compiler with different codegen but the same IR text for a module reuses that object, which is correct because the object depends only on IR text and Clang |
| runtime sources | link stamp, runtime object key (all files in `runtime/`) | correct |
| Clang / Xcode | object keys use the probed version; the probe cache is keyed on the `/usr/bin/clang` shim's identity | under-invalidation when the shim stays and Xcode changes (SEC-005 in [11](11_SECURITY_AND_ROBUSTNESS.md)) |
| JDK | fingerprint uses `release` and jmod file identities; module index includes JDK data files | correct for file replacement |
| `-O`, profile, reflection mode, missing-classes mode | part of every key | correct |
| target architecture | target triple in every key | correct |
| resource-only change | build record; launcher + link | no codegen ("only the resources" path) |
| class added anywhere | module-index global key (class-name list) | every module regenerates |
| `--lib` / `--pack` | library digests in context keys | correct; pack metadata (50 MB JSON for Boot packs) is parsed on every build per `docs/development-compilation.md` |

### Dependencies introduced by optimization

- **Inlining:** `--java-ir -O2` cross-class inlining records the body digest of every inlined callee (`ModuleObjectIndex.inlineDependency`); correct.
- **Devirtualization:** direct calls when "no compiled class below the receiver overrides" are covered only by the global superclass list in the key, so they are correct but force global invalidation.
- **Constant propagation:** javac inlines compile-time constants into the reading class's bytecode, so a constant change shows up as a changed class file (`edit:constant` regenerates 3 modules, correct).
- **Class initialization:** guard elision is per module; `clinits` set is in the global key.
- **Reflection tables:** in the defining class's module; correct.

## 5. Cache costs

| Item | Measurement |
|---|---|
| cache size after one cold 10,000-class build | see `benchmarks/results/summary.json` (`cache_mb`) |
| module index | one text file per global key; rewritten whole on every build with misses |
| object fetch | `link` + `unlink` + `utimes` per reused object into the temp directory, then the linker reads them from there |
| pruning | when a build has ≥ 100 misses, `ObjectCache.prune` enumerates every file under `objects/` and `module-index/` (`ObjectCache.swift:96`) |
| reachability summaries | the whole `.bin` file is rewritten on every edit (0.5–0.8 s on Boot) |

## 6. A minimal correct invalidation model

1. **Per-module dependency records that cover every consulted fact**, not only symbols: (class, fact kind, digest) pairs where fact kind ∈ {layout, method list, vtable slots, override set, constant value, init behaviour}. Emit them from the code paths that read the facts. This fixes CACHE-001 and is a prerequisite for the next step.
2. **Move whole-program numbering out of per-class IR.** Make vtable slot indices and selector numbers link-time symbols (`@slot.<name>.<descriptor>` external constants) or per-class tables generated into one small "dispatch" module, so a numbering change regenerates one module instead of all. The vtable *contents* of a class depend only on its own hierarchy and should key on that.
3. **Skip work for reused modules.** If a module's object is reused, its methods need neither re-verification nor stack-allocation analysis; the verifier result is implied by the unchanged dependency record. Link directly from cache paths instead of fetching objects into the temp directory.
4. **Make reachability incremental at class granularity.** Keep the previous closure; on change, remove the changed classes' contributions and re-propagate from them. The existing per-method summaries are the right building block; replaying all of them on every build is what costs 6–9 s on Boot.
5. **Replace input hashing with a stat-first check.** Hash a file only when its (size, mtime, inode) changed since the last build record.

Steps 1 and 5 are small. Step 2 is the change that makes API edits cheap. Steps 3–4 are what is needed to approach the 150 ms single-method target on large programs; see [16](16_RECOMMENDED_ARCHITECTURE.md).
