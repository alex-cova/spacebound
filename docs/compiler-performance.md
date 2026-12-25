# Compiler performance: measurable work for the Spring Boot beta

Baseline source: `068a18770a0b83f5cb46d0ac96a869f51f24cda1`. The historical
performance audit is in [05_PERFORMANCE_BASELINE.md](audit/beta/05_PERFORMANCE_BASELINE.md).
Do not publish a speedup from a faster rejection of an unsupported application.

## Changes in this branch

- Verifier: ordered basic-block instruction ranges are built once. Exception
  handlers are indexed by block, preserving exception-table order and exact
  protected ranges; an oversized index falls back to the old exact scan.
- Resolution: class-local method/field indexes are maintained when classes
  load. The static post-reachability hierarchy precomputes superclass/interface
  closures; adding a class invalidates the snapshot.
- Verification cache: successful frames, keyed by exact source-class digest,
  compiler identity and the complete type hierarchy shape. An unrelated
  method-body edit can reuse frames. A type-set/parent/interface change,
  unknown source identity or compiler change forces recomputation.
  `--no-cache` disables reuse. No failed verification is cached.
- LLVM object index: reuse cached objects before emitting LLVM text, but only
  for an exact codegen snapshot (class identities, ordered methods, reflection,
  dispatch layout, compiled set, JDK data, missing-class policy and toolchain).
  This saves IR generation for output-path or resource-only changes. A class
  change conservatively invalidates the shortcut; the pre-existing IR-content
  cache still reuses identical objects. Synthetic/precompiled library metadata
  and generated Spring inputs deliberately fall back to the regular path.
- Resources: reuse opened archives from the lazy reader and the existing
  neighbor index for app reflection. Do not inflate excluded class payloads
  just to discard their bytes. Resource names, duplicate handling and lookup
  order remain unchanged. Actual retained archives still carry their contents.
- Clang: submit large IR modules first within the existing bounded worker
  pool; link order remains deterministic. Read the subprocess pipe before
  waiting so a large diagnostic cannot deadlock the compiler.
- Hashes: use CryptoKit SHA-256 where available with the original portable
  fallback and identical digest framing; avoid extra byte-array copies.
- Statistics: preserve successful verifier count before eviction, separate
  cache hits and misses, count generated IR bytes and metadata modules, and
  include toolchain, pre/post input digest, Spring generation, layout,
  resource and launcher work. Layout is a subset of codegen; external wall
  time remains the final benchmark authority. Unchanged builds report zero
  work for verification/codegen and still report their fingerprint time.

Cache paths are part of `spacebound clean` and the existing pruning policy.
Caches are disposable and trusted local artifacts, not a distributed cache
format. No new runtime ABI or library slot numbering is introduced.

## Benchmark protocol

Build **release** Spacebound binaries at the baseline and candidate commits,
in different worktrees on the same supported Mac; verify their `version`.
Pin the JDK, Clang, macOS version, dependency JARs, and application inputs.
Use a dedicated benchmark directory per candidate:

```sh
python3 scripts/benchmark-compiler.py \
  --compiler /path/to/baseline/.build/release/spacebound \
  --input /path/to/pinned-app.jar \
  --replacement /path/to/body-edit-app.jar \
  --output-dir /tmp/spacebound-bench-base --runs 20 \
  -- --jdk "$JAVA_HOME" -O0

python3 scripts/benchmark-compiler.py \
  --compiler /path/to/candidate/.build/release/spacebound \
  --input /path/to/pinned-app.jar \
  --replacement /path/to/body-edit-app.jar \
  --output-dir /tmp/spacebound-bench-head --runs 20 \
  -- --jdk "$JAVA_HOME" -O0
```

Repeat for `-O2`, and for a dependency edit by passing a replacement for the
appropriate `--replacement-index`. Each repeat uses a fresh cache and
stages the replacement at the original input path. The same-input,
alternate-output, edit, and no-cache cases run separately. The script
records compiler+input digests and individual stdout/stderr/stats, external
wall time, binary size, and macOS maximum RSS. It reports median/p95 only
for successful linked builds. `--allow-rejected` is for diagnostic inventory,
not a performance win. The harness does **not** establish runtime correctness:
run the JVM/native parity gates independently.

Workload order:

1. Branch-heavy verifier fixture and small phase-8 cache fixture.
2. The pinned Spring Framework DI/AOP probes in `scripts/spring-inventory.sh`
   using their documented Spring/AspectJ versions.
3. A pinned standard Spring Boot Web executable JAR once it links, starts
   without a runtime JVM, serves expected JSON from a real HTTP request and
   shuts down cleanly. Boot is the beta gate, not a claim made by this PR.

Suggested targets (not measured speedups): 30% lower cold wall time, 2x
faster method-body rebuild, unchanged under one second for the chosen
Spring workload, and no parity regression or unjustified RSS increase.

## Next experiments, gated by measurements and correctness

- If outer reachability pass counts and profiles justify it, replace full
  recomputation with incremental discovery while preserving reflection roots,
  JDK admission, dynamic edges, format suppression and exact diagnostics.
  The current driver still runs the existing fixed-point passes.
- Persist class-archive indexes/parsed summaries only once an eviction and
  exact-input identity policy is proven. For resource images with large
  retained files, measure a streamed writer; this branch filters excluded
  class payloads, not all resource buffers.
- Trace per-module codegen dependencies (including changes in virtual slots,
  constant/annotation metadata, and call resolution) before narrowing the
  conservative snapshot key for bytecode edits. Compare IR/object digests
  with a fresh full build and test class addition, removal, signatures,
  annotations, resources, JDK and runtime changes. Avoid unsafe partial keys.
- Measure Clang process startup versus optimization. A fused pipeline must
  retain deterministic diagnostic aggregation and the guarantee that
  rejected input is not linked; concurrent IR generation and Clang must
  share CPU/RSS budgets. This branch uses longest-estimated-module-first,
  not a speculative backend rewrite or LTO.
- Run the documented `.sbmeta` precompiled-library workflow with pinned
  framework/JDK inputs. Compare against ordinary builds at both optimization
  levels; preserve library ABI/slot consistency and reflection semantics.
- Spring proxy generation can execute user static initializers. Do not cache
  generated classes across changed inputs unless all external inputs and
  relevant environment are explicitly declared. Measure helper startup
  separately before changing its lifecycle. This branch does not introduce
  a new generated-class cache.

## Validation

The PR should run the standard macOS arm64 release build, unit tests,
all parity scripts and both optimization jobs. Phase 8 now checks verifier
cache hits/misses for a body edit, IR-cache reuse for a warm different
output, honest unchanged-build counters and JVM-equivalent output.
The new unit tests cover block ranges/handler coverage, indexed hierarchy
replacement, omitted resources and cache invalidation/corruption.
No speedup claim until the same-machine baseline and candidate results
have been collected.
