# Development compilation

> Status on this branch (`ad19cbd` plus the working-tree changes described
> below), measured on 2026-12-28/29. This report separates what was verified from
> what remains missing; see [Remaining work](#remaining-work).

The goal of this work is the edit/rebuild/run loop for native Java development.
Milestone A (Phases 0–2) added honest build measurements, a development profile
that changes code generation, fast unchanged builds, and correct per-module reuse
with explainable invalidation. Phase 3 adds persistent reachability scan
summaries, a persistent format-suppression collection cache, one-pass JDK shell
loading, and `--verify-reachability`; layout and the multiple reflection passes
are still recomputed. Phase 4 adds cached dependency packs (`spacebound pack`
and `build --pack`), JDK/Spring `.sbmeta` pack workflows, and removes the
`--lib` exclusions from default-JDK admission, the module index and the
reachability cache. Phase 5 adds a persistent backend worker pool, adaptive
byte-balanced Clang batches up to 64 IR modules, a codegen/Clang pipeline with
separate object-finalization workers, and shared backend statistics for both
`build` and `lib`. Phase 6 adds `spacebound watch`: debounced input watching,
an optional development process, opt-in restart, failure handling that keeps
the previous process and atomic output, and clean signal shutdown.

## What exists now

### Profiles and CLI

```sh
spacebound build --dev app.jar -o app       # development native executable
spacebound build --release app.jar -o app   # optimized native executable
spacebound build -O0 app.jar -o app         # unchanged default behavior
spacebound build --dev -O2 app.jar -o app   # explicit level overrides profile default
```

- `--dev` and `--release` cannot be combined (usage exit status 2).
- Without a profile flag the existing default is unchanged: `default` profile,
  `-O0`, stack allocation enabled.
- `--release` defaults to `-O2`; an explicit `-O0`/`-O2` always overrides a
  profile's default level.
- Both profiles produce verified native executables through the same pipeline;
  no JVM, interpreter, or runtime fallback is involved.
- `--dev` skips the optional interprocedural stack-allocation pass
  (`Sources/Codegen/StackObjects.swift`) and allocates those objects on the
  heap through the existing runtime. Verifier, Java semantics, exceptions,
  class initialization, dispatch, reflection, GC, safepoints and line traces
  are unchanged. `--release` keeps the pass.
- The profile is included in the build fingerprint, module-index context,
  LLVM-module object cache key and link stamp. C runtime/launcher objects stay
  shared between profiles when inputs and flags match.
- The selected values are reported in `--stats-json` as `profile`
  (`default`, `dev`, `release`) and `opt_level` (`0`, `2`).

### Watch and restart (Phase 6)

```sh
spacebound watch --dev --main-class Main -o app classes/ -- --port 8080
spacebound watch --dev --no-run classes/
spacebound watch --dev --restart classes/
```

`watch` shares all build flags through the same option structure as `build`,
then takes input paths followed optionally by `--` and program arguments. It
polls the input paths recursively (plus explicit `--lib` metadata paths), keeps
a canonical snapshot of file identity/size/mtime, ignores the output
executable, stats file and cache directory even inside a watched tree, and
rebuilds once changes have been quiet for the debounce window (`--debounce-ms`,
default 150 ms; `--poll-ms`, default 100 ms). A burst of writes therefore
coalesces into one rebuild.

The first successful build launches the native executable by default
(`--run`/`--no-run`; `--once` exits after one build and, when running, waits
for the program). Program arguments after `--` are forwarded. On a failed
rebuild, the diagnostic is printed and the previous process keeps running;
atomic output publication leaves the previous executable untouched. On a later
successful rebuild the running process is kept unless `--restart` is set; with
`--restart`, the old process gets SIGTERM (SIGKILL after the grace period) and
the new executable starts. `SIGINT`/`SIGTERM` stop the watcher and its child.
The implementation lives in `Sources/Driver/Watch.swift` and
`Sources/spacebound/WatchCommand.swift`; `Build`/`Watch` share `BuildOptions`.

### Stats and measurements (`--stats-json`)

New/expanded fields alongside the existing phase timings:

- Per-phase seconds: `toolchain`, `fingerprint_before`, `load`, `reachability`,
  `analyze`, `layout`, `stack_objects`, `module_index`, `module_generation`,
  `codegen`, `resources_and_launcher`, `clang`, `clang_support_sum`,
  `clang_modules_sum`, `pipeline_overlap`, `link`, `fingerprint_after`, `total`.
  `clang_support_sum` and `clang_modules_sum` are summed task durations inside
  the parallel backend stage and can exceed wall-clock `clang` (and the
  pipeline overlap can make the sum of phase times exceed `total`).
- Backend shape (`--dev`/normal builds and `lib`): `clang_pipeline_enabled`,
  `clang_ir_batches`, `clang_ir_modules`, `clang_ir_batch_max_modules`,
  `clang_ir_batch_max_bytes`, `clang_processes`, `clang_compile_sum_seconds`,
  `clang_line_table_sum_seconds`, `clang_cache_store_sum_seconds`,
  `pipeline_overlap_seconds`, `backend_span_seconds`. Legacy
  `clang_invocations` keeps its object-work semantics (cache misses plus link)
  for existing gates; `clang_processes` counts actual driver invocations
  (support jobs, IR batches and any per-file fallback). Tune the batching with
  `SPACEBOUND_CLANG_BATCH_MODULES` and `SPACEBOUND_CLANG_BATCH_BYTES`; force
  pipeline mode on or off with `SPACEBOUND_CLANG_PIPELINE=1|0`.
- Reuse counters: `modules_reused`, `modules_regenerated`, `changed_modules`,
  `objects_compiled`, `ir_bytes_generated`, `ir_cache_hits`.
- Explainable misses: `module_miss_reasons` counts (no prior context, method
  body changed, class structure/metadata changed, module signature changed,
  dependency changed, cache index unreadable/corrupt, cached object
  missing/unreadable, forced regeneration by verification).
- `cache_layers` for `build_record`, `module_index`, `object`, `link`.
- Work/identity/size: `input_bytes`, `resources_bytes`, `output_bytes`,
  `peak_rss_bytes`, `stack_objects_placed`, `stack_objects_methods`.
- Unchanged builds (`up_to_date: true`) reset work counters coherently and mark
  module-index/object/link layers skipped rather than reporting stale values.

`scripts/benchmark-compiler.py` now also records median per-phase seconds,
reuse/compile counts, stack placements, cache-layer summaries, and (with
`--execute`) each built executable's exit status and stdout hash/preview.
`reverted-input` was added after `edited-input` so a reverted edit is measured
too.

### Incremental artifact reuse (Phase 2)

Already present and reused: lazy JAR catalog/indexing, module-index object
reuse, content-addressed object cache, link stamp, build record, parallel
compilation, runtime/precompiled-library reuse.

Fixes and additions in this change:

1. **Cross-class dependency scanning.** `ClassSymbolIndex` built its trie with
   the `sb_` prefix while scanning skipped past `sb_`, so it never matched any
   class. Every module's recorded dependencies were effectively only itself.
   A structural change in `Helper` therefore did not invalidate `Caller`.
   The trie now starts at the mangled class name and structural edits
   invalidate callers.
2. **Constant-pool-independent structural metadata.** `metadataDigest` used
   raw attribute bytes. A body edit that inserted a constant pool entry shifted
   later indices (for example in `BootstrapMethods`/`InnerClasses`), changing
   the metadata digest and misclassifying body edits as structural changes;
   reverting an edit then failed to reuse the original object. Structural
   metadata now canonicalizes attributes semantically (signature strings,
   resolved annotations, exceptions, constant values, nests, records, inner
   classes, bootstrap entries, and so on). Method code bytes remain the
   module source digest. Unknown attributes are kept verbatim,
   conservatively.
3. **Corrupt/truncated index safety.** The module index is versioned (`v4`
   header, see [Invalidation by recorded facts](#invalidation-by-recorded-facts)); missing/malformed/truncated entries are safe, explained misses
   and are rebuilt. Older index files are rejected rather than
   misinterpreted.
4. **Atomic publish and last-good output.** A successful link publishes the
   executable with an atomic rename. Failed builds/link leave the previous
   `-o` executable untouched instead of deleting it. Cache entries are
   content-addressed and written atomically (existing `ObjectCache` and
   `write(atomically:)` paths).
5. **Toolchain probe cache.** Clang version and target triple are cached under
   `builds/toolchain-<key>.json`, keyed by Clang path, file identity and the
   environment that can affect it. This removes two Clang subprocesses from
   warm builds while keeping cold/no-cache probes fresh. Corrupt/missing cache
   files fall back to probing.
6. **Verification.** `--verify-module-index` remains the fresh-vs-reused
   module/object check and reports forced regeneration separately in stats.

### Incremental reachability summaries (Phase 3)

Reachability now keeps persistent semantic summaries under
`<cache>/reachability/`:

- `manifests/<input-set>.txt` records each input class's cheap archive
  fingerprint, its member shape (`superclass`, interfaces, fields, method
  declarations and code presence, not method bodies or attributes) and a
  stable shape token. Root archive classes have their shape computed on first
  use; nested repository jars remain lazy. A body edit keeps the token.
- `summaries/<context>.bin` stores per-method scan action summaries keyed by
  method, class source digest, session configuration and the Formatter
  dead-invoke variant where it matters, together with the facts that the scan
  read. Actions carry semantic inputs (calls, classes, virtual sites, hints,
  reflection results) and are replayed on a fresh session, so unchanged methods
  skip bytecode decoding, resolution and rule scanning while changed methods
  are scanned and recorded live. The file format interns strings and action
  payloads; corrupt/missing files are safe misses. The context is the compiler
  binary, toolchain, options, JDK, libraries, `--admit` and input paths, not the
  classes in the inputs.
- `summaries/<context>.fmt` caches per-method format-closure collections and
  class "names a format method" results across passes and builds.
- `loadShell` completes JDK superclass/interface shells from `java.base` while
  a class is loaded, so `findReachable` no longer needs a second full
  reachability pass after shell expansion (LangCore outer passes 2 → 1).
- `findReachable` continues one `ReachabilitySession` across monotonic passes
  that only append roots, expression names or generated `CallClass` classes
  (`ReachabilitySession.extend`), instead of replaying the already-scanned
  closure. A pass falls back to a fresh session when a class file is rewritten
  incompatibly, a root/expression is removed, or configuration changes.
  Generated `CallClass` definitions are now produced consistently by the
  expression and runtime-reflection passes and may gain methods while
  preserving existing method bytecode, so Boot reuses both later passes
  (`continuation_reuses=2, continuation_rejects=0`). Within a continued
  session, callers that saw a missing external class are rescanned when it
  loads, delayed member-type work and throwable copy checks are retried,
  superclass copy constructors are kept when the thread pool is active, and
  synthetic member classes are dropped once their real class loads.
- Searched-method replay (`Method.getName` comparisons and member lookups)
  batches newly found names and object-capable types until the queue drains,
  runs `follow` once per type per batch with only new names, iterates the
  smaller of per-class method-name buckets and hint names, and caches session
  `ancestors(of:)` results. Boot edit replay fell 3.68 s → 2.32 s and
  reachability 5.91 s → 4.82 s (`docs/development-evidence/search-batch/summary.json`).
- Cache-key hashing writes hex and decimal framing without per-byte/per-part
  String allocations, and the module index hashes sorted compiled/required
  method sets directly instead of one hex String per method. Boot edit
  module-index construction fell 1.81 s → 1.33 s and edit total 15.26 s →
  14.79 s (`docs/development-evidence/module-index-fast/summary.json`).
- Cached module objects link directly from the object cache (with an LRU
  timestamp touch) instead of being hard-linked into the temporary directory,
  and temporary module names/paths are computed only for regenerated modules.
  Boot edit module generation fell 2.40 s → 0.36 s, codegen 4.62 s → 2.58 s,
  and edit total 14.79 s → **11.49 s** (−22.3%)
  (`docs/development-evidence/object-link-path/summary.json`).
- Module-index compiled/required method sets use an order-independent 256-bit
  digest (XOR of per-method digests plus framed count) instead of sorting
  88k method references. Boot edit module-index fell 1.33 s → 1.15 s and edit
  total 11.49 s → **11.26 s** (`docs/development-evidence/module-index-set/summary.json`).
- Resource images use edge-hashed `Data` dedup keys with exact equality and
  compare decompressed nested resources with `memcmp`; reachable methods are
  grouped by class before per-class sorting. Boot edit resources/launcher fell
  1.00 s → 0.66 s and total 11.26 s → **10.87 s**
  (`docs/development-evidence/resource-image-fast/summary.json`).
- Module-index metadata digests hash one assembled length-prefixed byte stream
  per class, and compiled/required method sets use a deterministic 128-bit XOR
  of FNV-1a lanes instead of per-method SHA-256 contexts. Boot edit module-index
  fell 1.13 s → 0.92 s and total 10.87 s → **10.74 s**; all 14,554 metadata
  digests matched the previous index exactly
  (`docs/development-evidence/module-index-stream/summary.json`).
- Layout derivation is cached under `cache/layout/v1/<key>.txt`: the global
  vtable slot table, shared vtable numbers and enum classes are persisted
  against a structural key over all loaded classes, hierarchy, lambda
  metafactory sites (ignoring method bodies and non-lambda invokedynamic),
  libraries, reserved slots and toolchain/JDK identity. Per-class shape hashes
  are cached by source digest in `shapes.txt`, so a body edit only reshapes the
  edited class. On Boot, edit layout fell from 0.75 s to 0.35 s with a cache
  hit (key 0.13 s, file lookup 0.16 s, JDK data 0.03 s); a miss computes and
  stores the cache (0.69 s compute + 0.25 s key on cold).
- `--verify-reachability` (or `SPACEBOUND_VERIFY_REACHABILITY=1`) runs each
  incremental reachability computation and a fresh computation from the same
  initial classes, then fails the build if methods, classes, initialized/object
  sets, external/dynamic/reflection facts, named classes or loaded classes
  differ (`foundIn` is diagnostic-only and depends on traversal order, so a
  continued session keeps its earlier finder).
- New stats: `reachability_summary_hits`, `_misses`, `_recorded`, `_loaded`,
  `reachability_verified_passes`, `_load_seconds`, `_save_seconds`,
  `_delta_writes`, `_full_writes`, `_delta_rewrites`, `_full_compactions`,
  `_decode_seconds`, `_replay_seconds`, `_scan_seconds` and
  `_scan_calls`, plus `reachability_continuation_reuses` and
  `reachability_continuation_rejects`; `cache_layers.reachability` reports
  hits/misses. An up-to-date build reports `reachability: skipped`.
- Body edits append new reachability summaries to `<context>.bin.delta` and
  format-collection changes to `<context>.fmt.delta`, leaving the base files
  untouched. Deltas are rewritten only while small and compact back into the
  base atomically once they exceed `min(1 MiB, max(64 KiB, baseSize / 4))` or
  4,096 collection entries; a damaged delta is ignored as a safe miss. On
  LangCore a cold build wrote the base files once, an edit appended
  `24 KiB`/`37 KiB` deltas to the `806 KiB`/`1.3 MiB` base files, and the
  post-edit summary save fell from 37 ms to 0.44 ms. Replay also skips
  actions whose class/object/initialization/enqueue/member-type effect is
  already present: on the same LangCore debug edit measurement, reachability
  fell from 0.473 s to 0.456 s and summary replay from 279 ms to 264 ms
  (`docs/development-evidence/replay-fast-paths/summary.json`).

A summary is replayed only while its facts have their answers.
On the Boot body-edit benchmark
(JDK 21, release compiler, fresh cache) session continuation, layout caching,
searched-method batching, allocation-free cache-key hashing, direct cached
object linking, set-digest module indexing, streamed metadata hashing and
resource-image hashing reduced edit total 24.45 s → **10.74 s** (−56.1%),
reachability 13.51 s → **4.88 s** (−63.9%), summary replay 9.53 s → 2.32 s,
layout 0.75 s → 0.35 s (cache hit), module-index 1.81 s → 0.92 s, module
generation 2.40 s → 0.38 s, resources 1.00 s → 0.68 s and scan calls 266,693 →
177,993; both continuation passes reused (`reuses=2, rejects=0`) and three
passes verified equal (`--verify-reachability`). Cold Boot fell 73.11 s →
57.55 s (reachability 23.84 s → 8.83 s). Remaining limits: Boot's 44 MiB
summary plus ~10 MiB format cache still need one-time cold writes (edits
append a delta), layout key and text-cache lookup still cost ~0.30 s, and the
<1 s Boot edit target remains open. See
`docs/development-evidence/module-index-stream/summary.json`,
`docs/development-evidence/resource-image-fast/summary.json`,
`docs/development-evidence/module-index-set/summary.json`,
`docs/development-evidence/object-link-path/summary.json`,
`docs/development-evidence/module-index-fast/summary.json`,
`docs/development-evidence/search-batch/summary.json` and
`docs/development-evidence/layout-cache/summary.json`.

### Invalidation by recorded facts

Both the module index and the reachability summaries record what they read about
the rest of the program (`Sources/Analysis/Facts.swift`) and are reused while
the answers are the same. This replaces keys that held every class name,
superclass, method list and member shape, so that adding one method missed
everything.

**Code generation** (`module-index/v4`). The whole-program properties of
`CodegenContext` are private, and their accessors record a fact: a class (its
metadata with that of its supertypes, or that there is none), what the program
does with a method, a vtable number, whether something overrides a method, or
what could be inlined. `ClassTable` records each lookup of a class. A new
whole-program property needs an accessor and an answer in `answer(_:)`.
`ClassTable.all` records nothing: use it only for what has a fact of its own,
and note the class in `instanceLayout`-like memos, which answer without a
lookup. What is not a fact is in the key of the index: compiler, options,
libraries, whether the output is a library, and
`CodegenContext.programKeyEntries`. The contents of JDK files that a build embeds
are in the signature of the modules that read them. A module
keeps up to 16 records, so undoing an edit finds the object of before. The
`module_miss_facts` stat names a fact that changed.

**Reachability** (summary format 5). While a method is scanned, the lookups of
classes, class-name prefix searches and archive comparisons are recorded. Memos
of the session and of `FrameworkRules` are not used then. What a recorded
action does is not recorded, because replay does it again. A class fact says
whether the class was loaded before the scan, whether loading it finds a class
file, its member shape and its archive. **The first two matter:** which JDK
classes can be loaded differs between programs with the same JDK, and without
them summaries of one program gave a wrong result in the next one.

Checks: `check-phase8.sh` edits a program in ten ways and back, with
`--verify-module-index --verify-reachability`, and builds four unrelated
programs from one path so that their JDK summaries meet. Both flags now build
even when the output is up to date; before, they checked nothing then.

To roll back: `--no-cache` builds without any of this, and
`spacebound cache clean` removes the stored files. The older `module-index/v2`
files are not read, and pruning removes them in time.

**Not done: skipping replay.** An unchanged program still replays every summary
after an edit. Comparing only the changed methods' new actions with the stored
ones is not sound as it stands, since a scan's result depends on which classes
were loaded when it ran. The replay took 39 ms of a 356 ms body edit of
`LangCore`.

**Open: cost on large programs.** On Spring Boot, cold builds and body edits are
about 9% slower than before; see `compiler-performance.md`.

### Sharing between programs

Builds that use one cache directory share what they have in common, without
configuration. Nothing in the keys of the module index or of the reachability
summaries names an input path, a jar or a main class: a class is known by a
digest of its bytes, and what its code reads of the rest of the program by
facts. An archive appears in a summary fact as the number of its input and its
path inside that, so that two classes of one jar still differ from two of
different jars.

- **Concurrency.** A build adds to a shard or a summary file under a `flock` on
  `<file>.lock`, reading the file again first, and replaces it by renaming.
- **Damage.** Shards and summary files end in the SHA-256 of their contents; one
  that differs is a miss. Objects were already checked on every use.
- **Bounds.** A shard holds at most 8 MB and a summary file 256 MB, dropping what
  the writing build does not have first. The whole cache is pruned by last use,
  as before.
- **Diagnostics.** `--stats-json` has `module_layers` (`jdk`, `library`,
  `application`: `reused`, `same_object`, `compiled`), `module_miss_reasons`,
  `module_miss_facts` and, when no record exists for a build's context,
  `module_cache_context_changes`, which names what differs from the nearest one.
  `-v` prints the layers. `library` is what is in another jar than the main
  class.

`scripts/check-shared-cache.py` checks this against the JVM: two programs with a
library in common, a changed library under the same name, a repacked jar,
profiles, concurrent builds, damaged and evicted entries and, with `OTHER_JDK`,
two JDKs. `scripts/check-nested-jars.sh` checks duplicate classes and resources
and multi-release jars in Spring Boot jars. Neither is in `scripts/ci.sh`.

Programs share less where a whole-program property differs, for instance when
only one of them has call classes, and where their vtable numbers differ.

### Cache eviction

`spacebound cache` pruning now also covers `reachability/` (a summary leaves
with its `.delta` and `.fmt` files) and `layout/`, by last use, and runs after a
whole summary file is written as well as after 100 object misses. A large cache
from before is cut to about 4 GB by the next such build.

### Dependency packs (Phase 4)

`spacebound pack` builds reusable dependency packs in the cache. A pack is a
content-addressed directory `<cache>/packs/<name>/<key>/` containing a small
`pack.json` manifest and one or more `.sbmeta` + `.a` libraries (upstream
libraries/packs are copied in, so a pack is self-contained):

```sh
spacebound pack create --name shop-deps --cache-dir /shared/cache \
  --from-project app-a/classes --main-class a.Main --reflection=app \
  --missing-classes=runtime deps/*.jar
spacebound pack list --cache-dir /shared/cache
spacebound pack show shop-deps --cache-dir /shared/cache --json
spacebound pack path shop-deps --cache-dir /shared/cache
spacebound pack clean --cache-dir /shared/cache --dry-run
```

The key covers dependency input digests, probe-project input digests, options
(reflection, missing classes, Spring classes, optimization, roots/admits),
compiler/toolchain/target, resolved JDK identity (release and JMOD identities)
and upstream library/pack contents. Repeating `pack create` with the same
inputs returns `reused` without recompiling. `pack list/show/path` read the
manifest; `pack clean` removes only `<cache>/packs` and supports `--dry-run`.
Cache describe/clean include the new `packs` and `reachability` categories.

**Creation models.**

- `--from-project` runs the normal build reachability probe over the project
  and dependency inputs with the requested `--reflection`, `--missing-classes`,
  `--spring-classes`, JDK and optimization settings. It records the reached
  dependency/JDK methods as roots, all loaded dependency/JDK classes as
  metadata shells, the Formatter dead-invoke set and runtime features
  (`readsGenerics`, `convertsCharsets`, `findsResources`, `makesProxies`).
  `runLib` then compiles those exact roots (`exactRoots`): no closure
  recomputation is needed, so a representative closure stays deterministic and
  fast. Class files are written in parallel, the persistent backend compiles
  adaptive byte-balanced batches of up to 64 IR modules (16 minimum in the
  automatic formula, 8 MiB byte cap), and `ar` is chunked under the
  argument-size limit.
- Explicit packs (`--root`, `--admit`, `--jdk`, optional `--lib`/`--pack` and
  `--default-jdk`/`--no-default-jdk`) use the extended `spacebound lib`
  compiler. `lib` gained `--reflection`, `--reflection-strict`,
  `--missing-classes`, `--spring-classes`, `--default-jdk`, `--pack`,
  `--include-class`, JDK admission for any default on-demand JMOD module plus
  Spacebound's runtime-overlay classes, parallel module codegen and batched
  persistent-worker Clang compilation (with the same optional codegen/Clang
  pipeline). Its reachability uses the same metadata/Spring hints and
  service-provider hooks as a build.

**`.sbmeta` extensions** are backward compatible (format remains 1; older
readers ignore extra optional fields):

- `LibClassMeta.uncompiledMethods` keeps concrete method declarations whose
  bodies are not in the archive. Callers resolve their signatures, vtable
  entries trap instead of referencing missing symbols, and a reachable call
  still produces the actionable "not compiled into its archive" diagnostic.
- `LibMeta.vtableNumbers` records compact shared vtable numbers for pack
  modules. Signatures that never co-occur on one class may share an index,
  keeping large archive modules small. Consumers keep every recorded number
  exact and allocate new signatures above the highest recorded index; old
  linear `vtableSlots` are still written and validated for compatibility.
- `LibMeta.features` propagates runtime flags from library bodies so a
  consumer's launcher registers generic reflection tables, charset conversion
  helpers and resources/proxy support even though it did not scan library
  bytecode. `LibMeta.openjdk` provenance records the JMOD module for non-base
  classes and runtime-overlay entries.

**Consumption.** `build --pack <name-or-path>` resolves to the manifest's
libraries. Classes supplied by a pack may shadow identical classes in input
JARs/directories: this lets a project keep dependency JARs on the command line
for resources (`META-INF/spring.factories`, service files, properties) while
linking the precompiled union. Plain `--lib` still rejects a class present in
both. The updated build behavior removes the old `--lib` constraints:

- Default JDK admission runs with `--lib`/`--pack`. Classes already supplied by
  a library are skipped during admission and on-demand loading; JDK hierarchy
  shell expansion also skips library-provided classes. A default build requires
  a supported JDK (21 through 27) with `jmods`; `--no-default-jdk` opts out.
- The module index and reachability summary cache are enabled with libraries.
  Library metadata/archive identity is included in their context keys; the
  module index's `vtableSlots` map is hashed into its global key. Warm and
  alternate-output builds reuse app modules with packs linked.
- Shared vtable numbering pins library numbers and places new signatures above
  them. Pack compiles populate `includeClasses` metadata shells and embed JDK
  data files (`tzdb.dat`, charset/currency tables and manifest package
  versions). Consumer builds include library class names in resource images so
  `ClassLoader.getResource("...class")` resolves resources from the dependency
  inputs instead of trapping.
- Pack manifests and `.sbmeta` files are validated (manifest digests, target
  triple, runtime ABI, archive SHA-256); tampering or stale metadata is
  rejected before linking.

**JDK and Spring workflows.**

1. *JDK pack*: `spacebound pack create --name jdk-collections --jdk "$JAVA_HOME"
   --admit java/util/ArrayList ... --root 'java/util/ArrayList.get(I)Ljava/lang/Object;'`
   produces a reusable JDK `.sbmeta`. A project can build with
   `--no-default-jdk --pack <path>`; `fixtures/pack/jdk` and
   `scripts/check-packs.sh` verify JVM parity. Default builds can also use a
   JDK pack while still admitting any JDK classes it does not provide.
2. *Spring probe pack*: `spacebound pack create --name wire --from-project
   app/classes --main-class shop.App --reflection=app --missing-classes=runtime
   framework.jar` probes the reflection-using framework and compiles it plus
   its JDK dependencies. `scripts/check-packs.sh` runs this on
   `fixtures/spring/framework` and builds a project with
   `--no-default-jdk --reflection=app --missing-classes=runtime --pack ...`.
3. *Spring Boot*: for `fixtures/boot/target/beta.jar` split into app classes
   and 34 dependency JARs, the pack probe compiles 13,597 classes (including
   5,915 JDK/runtime-overlay classes) and the consumer project has only 90 app
   classes. A second project (the edited Boot jar with the same dependency
   JARs) builds natively in 6.7 s with the pack versus 64.4 s without it and
   serves `{"message":"edited:Hi, Ada"}`, `/shop` and orders over HTTP. JDK
   data files, resource lookups, generic reflection, charset tables and
   reflection invocation metadata all come from the pack plus dependency input
   resources.

**Limitations.** A probe pack is a representative closure of the project used
to create it: methods a different project reaches that were not reached by the
probe produce the existing uncompiled-method diagnostic. Pack creation is
currently a one-time ~89 s / ~380 MB archive for Boot (13.6k classes); its
`pack.json` + `.sbmeta` metadata is compact deterministic JSON (~34% smaller
than the earlier pretty JSON; wire pack 1.23 MB → 0.81 MB, Boot `.sbmeta`
50.5 MB → ~34.7 MB projected). `loadLibInfo` caches decoded metadata and
successful archive validation per process and lets fingerprinting avoid
building synthetic class files; each build still decodes the metadata once
(`docs/development-evidence/pack-metadata/summary.json`).
Non-class resources from the dependency inputs and upstream packs are stored
in `resources.zip` and added as a build input automatically; dependency JARs
are no longer needed for those, but `.class` resource bytes still come from
dependency inputs. Uncompressed archive members are linked whole, so the
native binary is 153 MB vs 148 MB without the pack. A probe pack with no probes
reached falls back to explicit roots. The pack key includes project inputs, so
two different projects that want the same dependency pack should share the
created pack instead of running `pack create` themselves.

## Verification performed on this host

Host: macOS arm64, Apple M1 Pro, Swift 6.4.4, Apple Clang 21.0.0, JDK
21.0.11 (`~/.sdkman/candidates/java/21.0.11-amzn`, with `jmods`), release
compiler built from this tree. Baseline compiler was a clean worktree of
`ad19cbd` (`git worktree add --detach ... ad19cbd`) built with
`swift build -c release`.

| Gate | Result |
|---|---|
| `swift build -c release` | passed |
| `swift test` (236 tests) | passed (adds 5 Watch watcher/session tests: snapshot exclusions, debounce, restart/keep process, opt-in restart/passthrough, help/validation; plus backend batching/count/byte/pipeline override and pack/LibMeta tests) |
| `scripts/check-packs.sh` | passed: cross-project shared-library pack, reuse, shadowing/duplicate rejection, module index with pack, JDK `.sbmeta` pack, Spring reflection Wire pack, pack list/show/path/clean |
| `scripts/check-phase7.sh`, `scripts/check-phase9.sh` | passed after legacy archive-only cases opt into `--no-default-jdk` (new default-JDK-with-`--lib` behavior is covered by `check-packs.sh`) |
| `KEEP_JAR=1 scripts/check-boot.sh --dev` | passed after the annotation-proxy runtime fix (`ok natively` for default and formal profiles; `docs/development-evidence/boot-runtime/`) |
| Boot pack benchmark | passed: pack create 89.2 s (13,597 classes, 380 MB archive); project B with pack 6.70 s vs 64.36 s without; warm 0.72 s; alternate output reused 118 modules; HTTP edited response verified |
| Phase 5 backend benchmark | passed: Boot no-pack 64.39→63.06 s (pipeline overlap 25.61 s, 215 IR batches/max 64 vs 857/16), pack create 88.36→85.42 s, LangCore 2.242→2.229 s median; pack reuse/build still valid (0.90 s / 5.32 s) |
| Phase 6 `scripts/check-watch.sh` | passed: debounced burst→one rebuild, restart only with `--restart`, failed build keeps previous PID, fixed input restarts with new code, output/stats inside watched dir ignored, args after `--` forwarded, SIGTERM stops watcher and child |
| `scripts/check-dev-profile.sh` | passed: StackObjects JVM parity at `--dev`, `--dev -O2`, `--release`, standard `-O0`; standard placed 39 objects in 35 methods and dev placed 0; body edit/rebuild/revert (including a concatenation adding a bootstrap entry); structural invalidation; suites `core`, `classes`, `phase8` with `--dev` |
| `SPACEBOUND_VERIFY_MODULE_INDEX=1` on LangCore | passed: 414 modules regenerated and matched; forced-regeneration reason reported |
| `scripts/check-opt-levels.sh core phase8 reflection` | passed: all 25 checks at each of `-O0` and `-O2`, outputs identical between levels |
| `scripts/check-boot.sh --dev` | passed: Spring Boot `fixtures/boot` matches JVM for default and formal profiles; native binary has no JVM |
| Real Boot edit→native→HTTP | passed: `ShopController.greeting` body edited to `"edited:" + ...`, rebuilt natively, HTTP returned `{"message":"edited:Hi, Ada"}` (200), graceful shutdown |
| Phase 3 `--verify-reachability` | passed for LangCore edit (1 pass) and Boot edit (3 passes), plus new unit test in `DevelopmentProfileTests` |
| Phase 3 `scripts/check-core.sh` | passed with a fresh cache (LangCore, CollectionsCore, ConcurrencyCore and their gc-stress variants) |
| `scripts/check-petclinic-kotlin.sh`, full `scripts/ci.sh` | not run in this change (time); see remaining work |
| Full CI (`scripts/ci.sh`) | not run end-to-end here; see remaining work/blocked gates |

### Classification of planned capabilities

| Capability | Status |
|---|---|
| CLI profile flags and precedence | VERIFIED |
| Development profile changes code generation (not an `-O0` alias) | VERIFIED (`stack_objects_placed` 39 → 0 on `StackObjects`) |
| Release profile selects `-O2`, explicit `-O` overrides | VERIFIED |
| Profile in cache identity/link stamp/fingerprint | VERIFIED |
| Phase timings and stats above | VERIFIED (archive indexing/parsing remain grouped in `load`; verification in `analyze`) |
| Object/module/link/build-record reuse | VERIFIED |
| Explainable miss reasons | VERIFIED |
| Cross-class structural invalidation and body-edit reuse | VERIFIED (tests + gate script) |
| Reverted edit reuses prior cached objects | VERIFIED |
| Corrupt index safe miss and atomic publish | VERIFIED |
| Unchanged-build target (p95 < 250 ms) | VERIFIED after toolchain cache (see table below) |
| Incremental reachability/analysis summaries (Phase 3) | PARTIAL — persistent summaries, format cache, shell loading, delta saves, monotonic session continuation (2/2 reused), structural layout cache, searched-method batching, faster cache-key/module-index hashing, direct cached object linking, set-digest method indexing, streamed metadata hashing and resource-image hashing VERIFIED (Boot edit 10.74 s, 3 verify passes); <1 s target and remaining replay/module-index/link/resources costs still open |
| Fresh-vs-incremental analysis verification beyond object hashes | VERIFIED for reachability (`--verify-reachability`; LangCore edit 1 pass, Boot edit 3 passes after session continuation) and objects (`--verify-module-index`) |
| Precompiled JDK/Spring dependency packs (Phase 4) | VERIFIED — `pack` cache/create/list/show/path/clean, probe-derived Spring/Spring Boot packs, JDK pack, compact vtable numbers, `.sbmeta` features/declarations, `--lib` default-JDK/module-index/reachability-cache support, cross-project reuse and Boot benchmark |
| Smarter Clang grouping/persistent workers/pipelining (Phase 5) | VERIFIED — persistent compile/finalize worker pools shared by build and lib, adaptive byte-balanced batches up to 64 modules with env overrides, codegen/Clang pipeline above 1,024 modules, backend stats/tests and before/after measurements (Boot −2.1%, pack create −3.3%, LangCore −0.6% within noise, no semantic/cache regressions) |
| Watch/restart workflow (Phase 6) | VERIFIED — `spacebound watch` with recursive debounced polling, `--run/--no-run`, `--once`, opt-in `--restart`, `-- program args`, canonical output/stats/cache exclusions, keep-previous-process-on-error, SIGINT/SIGTERM child cleanup, shared `BuildOptions`, tests and `check-watch.sh` gate |
| Spring Boot edit→HTTP response reflects edit | VERIFIED for `fixtures/boot` (manual edit/build/run; Phase 6 watch/restart verified separately on the gate fixture; PetClinic not run under watch) |

## Measurements

> Everything below is a single-host measurement, not a guarantee. Raw summaries
> and provenance are stored in
> [`docs/development-evidence/`](development-evidence/) with the exact command
> lines and fixture/toolchain digests.

### LangCore (plain Java fixture), 20 runs

Input: `fixtures/core/src/LangCore.java` compiled with `javac --release 21` (8
class files). Edit: one added `System.out.println("edit-marker-2")` in `main`,
which changes only `LangCore.class` (and inserts a constant-pool entry).
Fixture directory and edit directory are separate; the benchmark stages the
replacement at the original path. Flags: baseline `-O0`; candidate
`-O0 --dev`. Executed binaries confirmed output change (`edit-marker-2`) and
reverted output restored.

| Case (LangCore, 20 runs) | Baseline `-O0` median / p95 | Candidate `--dev` median / p95 | Change (median) |
|---|---:|---:|---:|
| Cold build (fresh cache) | 2.309 s / 2.391 s | 2.318 s / 2.432 s | +0.4% (noise; no cold regression) |
| Unchanged build | 0.243 s / 0.245 s | **0.089 s / 0.091 s** | **-63%** (meets p95 < 250 ms and stretch < 100 ms) |
| Alternate output (objects cached, relink) | 1.056 s / 1.063 s | 0.903 s / 0.921 s | -14.5% |
| One method-body edit | 1.176 s / 1.212 s | **1.022 s / 1.060 s** | **-13.1%** (target < 500 ms not met) |
| Reverted edit | 1.061 s / 1.074 s | 0.902 s / 0.914 s | -15.0% (modules regenerated 0 vs 414 reused) |
| `--no-cache` cold build | 2.101 s / 2.200 s | 2.139 s / 2.206 s | +1.8% (noise) |

Details on the candidate edit path: `modules_regenerated` = 1 of 414,
`modules_reused` = 413, `objects_compiled` = 1, miss reason
`"method body changed"`: 1, `stack_objects_placed` = 0 (standard `-O0`
places 39 objects in 35 methods on `StackObjects`). Mean peak RSS on the edit
case was 148.4 MB baseline vs 147.6 MB candidate; unchanged peak RSS 17.0 MB
vs 10.7 MB; output 4,124,096 vs 4,107,568 bytes. All executed runs exited 0;
the edited binary printed the new `edit-marker-2` line
(stdout SHA-256 `58f81ea8…`), while cold and reverted binaries printed the
original output (`a7c5cbb3…`), confirming the benchmark changed real behavior.

Candidate edit-path phase medians (seconds): toolchain 0.001,
fingerprint_before 0.037, load 0.086, reachability 0.344, analyze 0.015,
layout 0.022, stack_objects 0, module_index 0.040, module_generation 0.067,
codegen 0.143 (includes layout/module_index/module_generation), resources and
launcher 0.004, clang 0.126, link 0.147, fingerprint_after 0.034; stats
`total` 0.979 s, external wall median 1.022 s. Unchanged warm: toolchain
0.001 s + fingerprint_before 0.034 s = 0.036 s stats total (0.089 s wall).

### Spring Boot fixture (`fixtures/boot`, `--dev`)

`fixtures/boot/target/beta.jar` (20,209,237 bytes, SHA-256
`4468f19c…`) with `--reflection=app --missing-classes=runtime --dev`;
edited jar changes only `ShopController.greeting` to prefix `"edited:"`
(Maven `process-aot`; jar SHA-256 `58e3c519…`).

| Case | Wall | Stats total | Key phases / result |
|---|---:|---:|---|
| Cold original jar (fresh cache) | 71.11 s | 71.06 s | 13,914 modules / 13,916 objects compiled; reachability 22.46 s; codegen 14.23 s (module generation 11.52 s, module index 1.47 s); Clang 27.73 s; link 1.19 s; peak RSS 2.11 GB; output 143,957,872 B |
| Unchanged warm | 0.06 s | 0.044 s | up to date; 13,914 modules reused, 0 compiled |
| One controller method-body edit | 33.41 s | 33.38 s | reachability 22.54 s (67% of build); codegen 5.59 s (module generation 2.58 s, module index 1.77 s); analyze 0.52 s; Clang 0.16 s; link 1.22 s; peak RSS 2.04 GB; 5 modules regenerated, 13,909 reused, 3 objects compiled (`class structure/metadata changed` 1, `dependency changed` 3, `method body changed` 1) |
| Edited binary HTTP | — | — | `GET /greeting?name=Ada` → `{"message":"edited:Hi, Ada"}` HTTP 200; SIGTERM graceful shutdown |

The edit is one method body; adding a string concatenation adds
`MethodHandles$Lookup` to the class's `InnerClasses` and a bootstrap entry, so
the conservative canonical structural digest also invalidates that class's
dependents (5 modules out of 13,914). The dominant cost is unchanged: full
reachability analysis, not object reuse. The Boot target (median < 1 s, p95
< 2 s) is **not met** without incremental analysis.

### Phase 3 incremental reachability measurements

Single runs on the same host, release compiler `--dev`, fresh caches for cold
builds. Evidence summaries and trimmed stats are in
[`development-evidence/phase3/summary.json`](development-evidence/phase3/summary.json).
The baseline values are the 20-run medians from the earlier report below.

| Workload / case | Before | Phase 3 | Change |
|---|---:|---:|---:|
| LangCore cold total wall | 2.318 s | 2.12 s | -9% (single run; cold summary recording/save is offset by one-pass reachability) |
| LangCore cold reachability | 0.344 s | 0.218 s | -37% |
| LangCore body edit total wall | 1.022 s | **0.77 s** | **-25%** |
| LangCore body edit reachability | 0.344 s | **0.132 s** | **-62%** |
| LangCore edit summaries | — | 2,167 hits / 12 misses (2,179 loaded) | 1 outer pass; 12 changed-method entries recorded |
| LangCore edit with `--verify-reachability` | — | 0.89 s, 1 verified pass, linked | equal to fresh reachability |
| Boot cold total wall | 71.11 s | 72.22 s | +1.5% (summary save 1.20 s; reach 23.88 s vs 22.46 s) |
| Boot body edit total wall | 33.41 s | **26.41 s** | **-21%** |
| Boot body edit reachability | 22.54 s | **15.54 s** | **-31%** |
| Boot edit summaries | — | 257,981 hits / 147 misses / 147 recorded (3 outer passes) | replay 10.07 s, scan 12.14 s, load 0.15 s, save 1.47 s |
| Boot edit with `--verify-reachability` | — | 44.12 s, 3 verified passes, linked | equal to fresh reachability on every pass |

Other edit phases on LangCore remain: load 0.086 s, analyze 0.015 s, codegen
0.138 s, Clang 0.128 s, link 0.144 s. On Boot edit after session continuation,
layout caching, searched-method batching, cache-key/module-index work,
direct cached object linking, set-digest method indexing, streamed metadata
hashing and resource-image hashing: total 10.74 s, reachability 4.88 s,
codegen 2.14 s, module generation 0.38 s, module-index 0.92 s, layout 0.35 s,
analyze 0.54 s, Clang 0.19 s, link 1.15 s, resources 0.68 s; 5 modules
regenerate and 14,519 reuse (3 objects compiled). The Boot edit target
(median < 1 s, p95 < 2 s) is still not met: reachability replay/scanning,
module-index construction, link and resources remain.

### Phase 4 dependency pack measurements

Single release-compiler runs on the same host, JDK 21.0.11. Evidence:
[`development-evidence/phase4/summary.json`](development-evidence/phase4/summary.json).
Pack input: `fixtures/boot/target/beta.jar` split into app classes and 34
dependency JARs; project B is the same dependency set with the edited
`ShopController` app. All builds use `--reflection=app --missing-classes=runtime`.

| Workload / case | Value |
|---|---:|
| `pack create spring-boot` (probe + exact compile of 13,597 classes) | 88.78 s stats / 89.21 s wall; peak RSS 3.01 GiB; archive 379,643,920 B; sbmeta 50,495,508 B |
| `pack create` repeat (cache reuse) | 0.89 s stats / 0.90 s wall; `reused: true` |
| Project B cold build with pack (fresh build cache) | **6.69 s stats / 6.70 s wall**; 118 app modules, 120 objects; 153 MB binary |
| Project B cold build without pack (fresh cache) | 64.33 s stats / 64.36 s wall; 13,699 modules, 13,701 objects; 148 MB binary |
| Speedup (cold project B) | **9.6×** (statistics total; wall 9.6×) |
| Project B unchanged warm with pack | 0.72 s stats; `up_to_date: true` (fingerprint still reads the pack metadata) |
| Project B alternate output with pack | 5.42 s stats; 118 modules reused, 0 regenerated; module-index hits 118 |
| Small shared-library fixture pack (`check-packs.sh`) | 90 classes, 4 roots; project B with pack build 1.10 s (fresh cache); plain `--lib` duplicate still rejected |
| JDK `.sbmeta` pack (ArrayList slice) | 6 classes; `--no-default-jdk --pack` parity passed |

Project B with pack phase split (seconds): load 0.985, reachability 0.497,
analyze 0.010, codegen 0.853, resources/launcher 0.524, Clang 0.832, link
0.957, fingerprint before/after 0.664/0.626, total 6.689. The pack build
compiles no JDK classes (`jdk_classes_compiled: []`) and reuses the
13,597-class pack archive; without the pack it compiles 2,551 JDK classes and
13,699 modules.

### Phase 5 backend throughput measurements

Release compiler before (`636e665`) and after (working tree) on the same host,
JDK 21.0.11. Evidence and exact command lines:
[`development-evidence/phase5/summary.json`](development-evidence/phase5/summary.json).
The backend pool has `jobs` persistent compile workers plus up to two
finalization workers (line-table fill and cache publish). Module generation
feeds IR files directly into the queue; batches are formed from the live queue
with adaptive size (16–64 modules, 8 MiB cap) and evenly-spaced byte sizes for
backlogs. Pipelining is enabled automatically at 1,024+ expected modules and
can be forced with `SPACEBOUND_CLANG_PIPELINE=1|0`.

| Workload / case | Before | After | Change |
|---|---:|---:|---:|
| LangCore cold total (5-run median, fresh caches) | 2.242 s | 2.229 s | -0.6% (within run noise; no small-build regression; 26 batches of 16, pipeline off) |
| Boot no-pack cold wall | 64.39 s | **63.06 s** | **-2.1%** (−1.33 s) |
| Boot no-pack with pipeline forced off | — | 63.36 s | batch grouping/persistent workers: −1.6% |
| Boot no-pack stats total | 64.36 s | 63.03 s | −2.1% |
| Boot Clang IR batches / driver processes | 857 batches (up to 16) / 13,702 object-work count | 215 batches (max 64, max 8.36 MB) / 217 driver processes | 4× fewer IR batches |
| Boot codegen/Clang overlap | 0 s | 25.61 s | pipelined (0.30 s extra wall saving over pipeline-off in this pair) |
| Pack create `spring-boot` (13,597 classes, fresh cache) | 88.36 s wall | **85.42 s** wall | **-3.3%**; lib stats total 64.38 s, 213 batches, overlap 20.77 s; archive byte-identical to Phase 4 (`3b918ca1…`) |
| Pack reuse / pack-backed project build | 0.90 s / 6.70 s | 0.90 s / 5.32 s | valid archive, 118 modules reused, 120 objects compiled |

The pipeline overlaps module generation with Clang but both stages are
CPU-bound on this 10-core host, so the gain is modest rather than the full
overlap, and single Boot runs vary by a few tenths of a second. During the
25.61 s overlap, Boot module generation stretches from 11.6 s to 25.65 s while
Clang finishes in an 11.7 s tail; the pipeline-off run already captures most of
the improvement through adaptive 16→64-module batches and persistent workers,
because Clang still runs a separate `cc1` per module. `lib` uses the same
backend and pipeline (3.3% on pack creation). The new stats also split Clang
compile, line-table fill and cache store time so future backend work can
target the remaining costs.

### Phase 6 watch/restart measurements

Evidence: [`development-evidence/phase6/summary.json`](development-evidence/phase6/summary.json),
with the full gate log and session logs in that directory. Host: macOS arm64
(Apple M1 Pro, 10 cores), JDK 21.0.11, release compiler. `scripts/check-watch.sh`
and the 5 Watch tests cover:

| Scenario | Result |
|---|---|
| Initial watch build and launch (`--dev`, `--no-default-jdk`, small class dir) | 1.10 s build; program ran with forwarded `-- hello` args |
| Three rapid class-file replacements | debounced into one rebuild (build 2, 0.22 s); no extra build from output/stats writes inside the watched dir |
| `--restart` after successful rebuild | old PID stopped and replaced by new PID; new code observed |
| Broken class-file build | failed with diagnostic, previous PID stayed alive and kept running; output executable unchanged |
| Fix after failure | rebuilt (build 4, 0.23 s), restarted to a third PID, new code observed |
| Same rebuild without `--restart` | successful build kept the original PID and printed the restart-disabled message |
| Watcher SIGTERM | watcher and child both stopped |
| `--once` with passthrough `-- arg` | build succeeded, program printed forwarded argument, exited 0 |
| Help and validation | `watch --help` lists options; `--restart` + `--no-run` combination rejected with exit 2 |

Remaining watch limitations are explicit: it is a portable polling watcher
rather than FSEvents/inotify, it watches input files and explicit library
metadata (not arbitrary external dependency-pack cache contents), and a child
that ignores SIGTERM is killed after a 1 s grace period.

### Remaining critical path and next experiments

Ranked candidate edit critical path (LangCore, 414 modules, 1.022 s wall):

1. **Full reachability re-analysis.** Before Phase 3 this was 0.344 s (35%)
   on LangCore and 22.5 s of 33.4 s on Boot; after Phase 3 it is 0.132 s and
   15.5 s. The analyzer still rebuilds the whole reachable graph through
   action replay and the reflection-driven passes; module-index reuse starts
   only at codegen. Reducing the replay cost and reflection passes remains the
   main Milestone B bottleneck.
2. **Link, 0.147 s (15%).** One link of the unchanged runtime plus changed
   object; runtime objects are reused, the executable is relinked because its
   module digest changes.
3. **Codegen stage, 0.143 s (15%)**, nested: module generation 0.067 s
   (one edited class + metadata modules), module-index construction/lookup
   0.040 s (canonical metadata over 414 classes), layout 0.022 s.
4. **Clang, 0.126 s (13%).** One edited module object (batched path startup +
   compile), not a whole-program rebuild.
5. **Load, 0.086 s (9%).** Class parsing/JAR indexing and parsing the 414
   loaded classes.
6. **Fingerprinting, 0.071 s (7%)** before + after (hashing inputs twice to
   reject builds whose inputs changed during the build).
7. **Analyze/verify 0.015 s, resources 0.004 s, toolchain 0.001 s;** process
   startup and stats writing account for the ~43 ms gap between stats total
   and external wall.

Next experiments, in order:

1. Finish Phase 3: stop replaying unchanged method summaries for the
   reflection-driven passes (the three Boot passes cost ~10 s of replay),
   cache searched-method/follow expansion and layout/hierarchy assumptions.
   The persistent summaries, conservative structural invalidation, format
   cache, verification mode and delta sidecars for both summary caches are in
   place; target remains the 0.344 s / 22.5 s pass, now reduced to
   0.132 s / 15.5 s.
2. Reuse layout/hierarchy/reflection metadata and skip re-fingerprinting
   unchanged inputs when the build record already proves identity (or hash
   incrementally), to attack the next 0.18 s of load+codegen copies.
3. Evaluate linker and Clang backend options (Phase 5/6) only after analysis
   is incremental; currently link and Clang together are ~0.27 s per edit.
4. Dependency packs (Phase 4) reduce cold project B from 64.4 s to 6.7 s;
   pack creation is a one-time 89 s for Boot. Packs now carry non-class
   resources in `resources.zip`; `.class` resource bytes still require the
   dependency inputs. The remaining pack costs are loading/parsing the 380 MB
   archive + 50 MB metadata (~1 s) and linking the whole archive (~1 s).

The unchanged-build path now meets the stretch target (0.089 s median,
0.091 s p95) because the build record short-circuits before loading classes
and the Clang probe is cached.

## Remaining work

- **Milestone B (Phases 3–4)**: Phase 3 persistent reachability summaries,
  format-collection cache, one-pass JDK shell loading,
  `--verify-reachability`, monotonic session continuation, structural layout
  caching and searched-method batching are implemented and verified. LangCore
  edit reachability is 0.132 s; Boot body edit is 24.45 s → 10.74 s total and
  13.51 s → 4.88 s reachability after continuation/layout/search batching,
  cache-key/module-index hashing, direct cached object linking, set-digest
  method indexing, streamed metadata hashing and resource-image hashing (cold
  73.11 s → 57.55 s). Delta sidecars avoid full 44 MiB summary and ~10 MiB
  format-cache rewrites on edits; remaining are replay method-action costs,
  faster layout key/lookup serialization, module-index construction, link,
  resources and the <1 s Boot target (still unmet).
  Phase 4 dependency packs, JDK/Spring workflows and cross-project reuse tests
  are implemented (project B 64.4 s → 6.7 s with a pack; one-time Boot pack
  creation 89 s). Pack creation is a representative closure; packs now carry
  non-class resources (class-file resource bytes still need dependency
  inputs), and smaller/lazily parsed metadata remains future work.
- **Spring Boot and PetClinic gates**: the Boot fixture builds and runs with
  and without a dependency pack; a real Spring Boot edit→native→HTTP demo and
  pinned PetClinic remain acceptance work for Milestone B.
- **Phases 5–6**: persistent Spacebound backend workers, adaptive grouping and
  codegen/Clang pipelining are implemented and measured (Boot −2.1%, pack
  creation −3.3%, LangCore −0.6% within noise). Clang itself still runs one
  driver process per batch and `cc1` per module; a true long-lived LLVM/Clang
  server or in-memory IR path remains future work if it can share compiler
  internals without a fork/exec per module. `spacebound watch` now provides
  debounced rebuilds, failure-safe keep-previous-process behavior and opt-in
  restart with SIGTERM/SIGINT cleanup; using OS notification APIs and watching
  external pack contents remain possible future refinements.
- **Operational notes**: the unchanged path still pays process startup and
  input fingerprinting; toolchain caching uses Clang's file identity (same trust
  model as the existing build fingerprint). Builds without a cache directory
  always probe Clang. Stats report grouped phases (`load` includes archive
  indexing and class parsing; `analyze` includes verification); finer splits
  should be added only if profiles show they matter.

## Definition-of-done audit for this change

- [x] `--dev` produces a verified native executable with no JVM at runtime.
- [x] Development profile changes generated code and is cache-identified.
- [x] Unchanged and body-edit builds reuse unchanged modules/objects, with
  explainable invalidation and clean equivalence tests for the exercised cases.
- [x] Existing default behavior and `-O0`/`-O2` semantics preserved by tests.
- [x] Dependency packs, JDK/Spring `.sbmeta` workflow, cross-project reuse and
  Boot pack benchmark documented and gated.
- [ ] Spring Boot edit→native→HTTP <1 s target met or bottleneck documented
  (pack build is 6.7 s for the 90-class app, still above 1 s without pack).
- [x] `spacebound watch` debounces input changes, keeps the previous process
  across build errors, makes restart opt-in, forwards program arguments after
  `--`, and cleans up the child on SIGINT/SIGTERM.
- [ ] Full change matrix and Boot/PetClinic benchmarks delivered (future
  milestones); watch/restart itself is verified on the gate fixture.
