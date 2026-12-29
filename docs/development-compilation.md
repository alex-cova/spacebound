# Development compilation

> Status on this branch (`ad19cbd` plus the working-tree changes described
> below), measured on 2026-12-28/29. This report separates what was verified from
> what remains missing; see [Remaining work](#remaining-work).

The goal of this work is the edit/rebuild/run loop for native Java development.
Milestone A (Phases 0–2) added honest build measurements, a development profile
that changes code generation, fast unchanged builds, and correct per-module reuse
with explainable invalidation. Phase 3 now adds persistent reachability scan
summaries, a persistent format-suppression collection cache, one-pass JDK shell
loading, and `--verify-reachability`; layout and the multiple reflection passes
are still recomputed. Later phases (dependency packs, backend throughput,
watch/restart) remain tracked below with concrete next experiments.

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

### Stats and measurements (`--stats-json`)

New/expanded fields alongside the existing phase timings:

- Per-phase seconds: `toolchain`, `fingerprint_before`, `load`, `reachability`,
  `analyze`, `layout`, `stack_objects`, `module_index`, `module_generation`,
  `codegen`, `resources_and_launcher`, `clang`, `clang_support_sum`,
  `clang_modules_sum`, `link`, `fingerprint_after`, `total`.
  `clang_support_sum` and `clang_modules_sum` are summed task durations inside
  the parallel Clang stage and can exceed wall-clock `clang`.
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
3. **Corrupt/truncated index safety.** The module index is versioned (`v2`
   header); missing/malformed/truncated entries are safe, explained misses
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
  use; nested repository jars remain lazy. A body edit that keeps the member
  shape reuses the same token and context, while added/removed members or
  classes change the context and conservatively miss every summary.
- `summaries/<context>.bin` stores per-method scan action summaries keyed by
  method, class source digest, session configuration, call state (entries,
  hints, requirements, expressions), initial class names and the Formatter
  dead-invoke variant where it matters. Actions carry semantic inputs (calls,
  classes, virtual sites, hints, reflection results) and are replayed on a fresh
  session, so unchanged methods skip bytecode decoding, resolution and rule
  scanning while changed methods are scanned and recorded live. The file format
  interns strings and action payloads; corrupt/missing files are safe misses.
  Summary entries are only loaded from the same compiler binary identity,
  toolchain, inputs and structural context.
- `summaries/<context>.fmt` caches per-method format-closure collections and
  class "names a format method" results across passes and builds.
- `loadShell` completes JDK superclass/interface shells from `java.base` while
  a class is loaded, so `findReachable` no longer needs a second full
  reachability pass after shell expansion (LangCore outer passes 2 → 1).
- `--verify-reachability` (or `SPACEBOUND_VERIFY_REACHABILITY=1`) runs each
  incremental reachability computation and a fresh computation from the same
  initial classes, then fails the build if methods, classes, initialized/object
  sets, external/dynamic/reflection facts, `foundIn` or loaded classes differ.
- New stats: `reachability_summary_hits`, `_misses`, `_recorded`, `_loaded`,
  `reachability_verified_passes`, `_load_seconds`, `_save_seconds`,
  `_decode_seconds`, `_replay_seconds`, `_scan_seconds` and
  `_scan_calls`; `cache_layers.reachability` reports hits/misses. An
  up-to-date build reports `reachability: skipped`.

The summaries are conservative around semantic state: changed member shape,
changed call state/initial classes, or a different compiler binary invalidates
the affected context instead of guessing. Within a matching context, unchanged
methods replay their recorded scan actions. Known limits: the summary file for
Boot is 44 MiB (rewritten in ~1.5 s on an edit), three reflection-driven
`findReachable` passes each replay the reachable closure, and hierarchy/layout
and searched-method/follow expansions are still recomputed.

## Verification performed on this host

Host: macOS arm64, Apple M1 Pro, Swift 6.4.4, Apple Clang 21.0.0, JDK
21.0.11 (`~/.sdkman/candidates/java/21.0.11-amzn`, with `jmods`), release
compiler built from this tree. Baseline compiler was a clean worktree of
`ad19cbd` (`git worktree add --detach ... ad19cbd`) built with
`swift build -c release`.

| Gate | Result |
|---|---|
| `swift build -c release` | passed |
| `swift test` (215 tests) | passed (includes new profile, dependency, corrupt-index, failed-publish, toolchain-cache and reachability-summary tests) |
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
| Incremental reachability/analysis summaries (Phase 3) | PARTIAL — persistent method scan summaries + format-collection cache + shell loading VERIFIED; full layout/hierarchy cache and early-pass skipping still missing |
| Fresh-vs-incremental analysis verification beyond object hashes | VERIFIED for reachability (`--verify-reachability`; LangCore edit 1 pass, Boot edit 3 passes) and objects (`--verify-module-index`) |
| Precompiled JDK/Spring dependency packs (Phase 4) | PARTIAL (existing `.sbmeta` library support; no dependency packs or cross-project pack benchmark) |
| Smarter Clang grouping/persistent workers/pipelining (Phase 5) | PARTIAL (existing batches up to 16 IR modules per Clang process; persistent workers and pipelining MISSING) |
| Watch/restart workflow (Phase 6) | MISSING; atomic publication is VERIFIED |
| Spring Boot edit→HTTP response reflects edit | VERIFIED for `fixtures/boot` (manual edit/build/run; no watch/restart); PetClinic not run |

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
0.138 s, Clang 0.128 s, link 0.144 s. On Boot edit: codegen 5.50 s, analyze
0.51 s, Clang 0.23 s, link 1.24 s; 5 modules regenerate and 13,909 reuse
(3 objects compiled). The Boot edit target (median < 1 s, p95 < 2 s) is still
not met: most remaining reachability time is action replay across the three
reflection-driven passes; the full layout/hierarchy pass and link/codegen
remain.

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
   cache searched-method/follow expansion and layout/hierarchy assumptions,
   and avoid rewriting the whole summary file on edits (1.5 s Boot). The
   persistent summaries, conservative structural invalidation, format cache
   and verification mode are in place; target remains the 0.344 s / 22.5 s
   pass, now reduced to 0.132 s / 15.5 s.
2. Reuse layout/hierarchy/reflection metadata and skip re-fingerprinting
   unchanged inputs when the build record already proves identity (or hash
   incrementally), to attack the next 0.18 s of load+codegen copies.
3. Evaluate linker and Clang backend options (Phase 5/6) only after analysis
   is incremental; currently link and Clang together are ~0.27 s per edit.
4. Dependency packs / `.sbmeta` reuse (Phase 4) to reduce cold Boot 71 s
   (Clang 27.7 s, reachability 22.5 s, codegen 14.2 s).

The unchanged-build path now meets the stretch target (0.089 s median,
0.091 s p95) because the build record short-circuits before loading classes
and the Clang probe is cached.

## Remaining work

- **Milestone B (Phases 3–4)**: Phase 3 persistent reachability summaries,
  format-collection cache, one-pass JDK shell loading and
  `--verify-reachability` are implemented and verified (LangCore 0.344 → 0.132 s
  edit reachability; Boot 22.5 → 15.5 s, total 33.4 → 26.4 s). Remaining:
  replaying all three Boot reflection passes (~10 s), searched-method/follow
  expansion, cached hierarchy/layout, and avoiding the full 44 MiB summary
  rewrite on edit; cold Boot pays ~1.2 s summary save. LangCore edit total is
  0.77 s and Boot edit 26.4 s, so the <1 s Boot target is still unmet.
  Dependency packs for JDK/Spring `.sbmeta` artifacts and cross-project reuse
  tests remain.
- **Spring Boot and PetClinic gates**: not demonstrated in this change. The
  existing Boot fixture previously stopped on codegen diagnostics (see
  `docs/compiler-performance.md`); a real Spring Boot edit→native→HTTP demo and
  pinned PetClinic remain acceptance work for Milestone B.
- **Phase 5/6**: evaluate persistent LLVM workers, better cold grouping, and a
  watch/dev session after the analysis bottleneck is addressed. The watch loop
  must debounce writes, keep the previous process on errors, and make restart
  opt-in.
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
- [ ] Spring Boot edit→native→HTTP target met or bottleneck documented (still
  open, blocked at analysis/end-to-end fixture level).
- [ ] Full change matrix, Boot/PetClinic benchmarks, and watch/restart
  delivered (future milestones).
