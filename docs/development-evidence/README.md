# Development compilation evidence

Raw summaries, toolchain/input provenance and selected raw build results for
[`../development-compilation.md`](../development-compilation.md). Measured on
2026-12-28/29 on Apple M1 Pro (10 cores), macOS 27.3, Swift 6.4.4, Apple Clang
21.0.0, JDK 21.0.11 (`/Users/alex/.sdkman/candidates/java/21.0.11-amzn`,
with `jmods`). Do not treat these as a guarantee for another host/toolchain.

## Files

- `baseline/summary.json`, `baseline/provenance.json` — clean worktree at
  `ad19cbd` (`/.../sb-baseline`, release compiler SHA-256
  `d8ea13b642e5d7d485a1fa5539462ff339bb7cac7849ce11e4c475a1e78255c0`),
  flags `--jdk <JDK21> -O0`.
- `candidate/summary.json`, `candidate/provenance.json` — working tree
  release compiler (SHA-256
  `a376f52a72f4b04ef6448105e58e50fa0201aa7b34fe32cba627034ae0601511`),
  flags `--jdk <JDK21> -O0 --dev`.
- `candidate/run-001/*.json` — one complete raw `result.json` per case from
  the candidate run, including stats and executed-binary stdout preview/hash
  (cold/reverted hash `a7c5cbb3…`, edited hash `58f81ea8…`).
- `boot/summary.json` — Spring Boot fixture cold/unchanged/edited build
  summaries (full cold stats included 13,914 changed module names; the
  summary keeps the count and full phase seconds, edited names/reasons).
- `dev-profile-gate.log` — output of `scripts/check-dev-profile.sh` on the
  final tree.
- `phase3/summary.json` — trimmed Phase 3 reachability summary measurements
  (LangCore and Boot cold/edit/edit-with-`--verify-reachability`), single runs
  with the release compiler `--dev`; stats fields are those of the build.
- `phase4/summary.json` — Phase 4 Spring Boot dependency-pack benchmark
  (pack create/reuse, edited project B with and without pack, warm/alternate
  output, pack artifact sizes/features/key, and JVM/HTTP verification).
- `phase4/packs-gate.log` — final `scripts/check-packs.sh` output on the
  release compiler.
- `phase5/summary.json` — Phase 5 backend throughput before/after (LangCore
  5-run medians, Boot no-pack baseline vs pipeline off/on, pack creation and
  validation) plus gate status; `phase5/langcore-before-summary.json` and
  `phase5/langcore-after-summary.json` are the raw benchmark summaries and
  `phase5/gates.log` records the final test/gate outcomes.
- `phase6/summary.json` — Phase 6 watch/restart session summary, with
  `watch-gate.log`, `session-restart.log` and `session-opt-in.log` recording
  debounce, restart, keep-previous-process, opt-in restart and signal cleanup
  observations.
- `summary-delta/summary.json` — reachability and format-cache delta-sidecar
  verification on LangCore (`--dev`, JDK 21): cold base write vs body-edit
  delta append, unchanged base hashes, save time, and unit/driver test gates.
- `runtime-gc/summary.json` — `SPACEBOUND_MAX_HEAP` heap-limit/OutOfMemoryError
  and Cleaner results on JDK 21 and 27, plus the `check-gc.sh` gate.
- `pack-resources/summary.json` — `scripts/check-packs.sh` result showing
  project B reads a dependency resource from the pack `resources.zip` without
  the dependency directory/JAR on the build input list.
- `replay-fast-paths/summary.json` — LangCore body-edit before/after for the
  already-applied-action fast paths in reachability summary replay.
- `reachability-continuation/summary.json` — Boot `--dev` cold + body-edit
  before/after stats and three-pass `--verify-reachability` for monotonic
  reachability session continuation (with rewritten-class fallback).
- `stack-slots/summary.json` — `StackSlots` GC fixture before/after output and
  `check-gc.sh`/`swift test` results for clearing generated reference stack
  slots.
- `layout-cache/summary.json` — Boot `--dev` cold + body-edit stats, layout
  cache hit/timings, two-pass continuation reuse and `--verify-reachability`
  after consistent `CallClass` generation and structural layout caching.
- `boot-runtime/summary.json` and `check-boot.log` — `scripts/check-boot.sh
  --dev` JVM/native parity after fixing annotation-proxy dispatch.
- `search-batch/summary.json` — Boot `--dev` cold/edit/verify stats after
  batching searched-method replay and caching method-name buckets/ancestors.
- `pack-metadata/summary.json` — compact `.sbmeta`/`pack.json` size reduction
  and process-local metadata cache details, with `check-packs.sh` gate.
- `module-index-fast/summary.json` — Boot `--dev` cold/edit/verify stats after
  allocation-free cache-key hashing and direct module-index method-set hashing.
- `object-link-path/summary.json` — Boot `--dev` cold/edit/verify stats after
  linking cached objects directly from the object cache and avoiding temp
  hard-links/paths for reused modules.
- `module-index-set/summary.json` — Boot `--dev` cold/edit/verify stats after
  replacing sorted method-set hashing with order-independent set digests.
- `resource-image-fast/summary.json` — Boot `--dev` cold/edit/verify stats
  after edge-hashed resource dedup keys, memcmp nested-resource matching and
  grouped method sorting.
- `module-index-stream/summary.json` — Boot `--dev` cold/edit/verify stats
  after streamed metadata digests and 128-bit method-set digests, plus exact
  metadata-digest equivalence across all 14,554 classes.

## LangCore benchmark

Inputs were compiled once with `javac --release 21`:

```sh
# original: fixtures/core/src/LangCore.java copied to src-orig/
javac --release 21 -d orig/classes src-orig/LangCore.java
# edited: same file with System.out.println("edit-marker-2") added at the
# end of main, compiled to edited/classes
javac --release 21 -d edited/classes src-edited/LangCore.java
```

The edit changes only `LangCore.class` (8 class files total). Provenance
digests in the JSON files are `sha256` of input trees (`orig/classes`
`59dc09959c37…` and replacement `3a24740543af…` in the recorded digest
format).

Exact benchmark commands (20 runs each, fresh cache per run, binaries
executed after every successful build):

```sh
BASE=/.../sb-baseline/.build/release/spacebound
CAND=$PWD/.build/release/spacebound

python3 scripts/benchmark-compiler.py \
  --compiler "$BASE" --input .../orig/classes --replacement .../edited/classes \
  --output-dir .../sb-bench-20/baseline --runs 20 --execute -- \
  --jdk "$JAVA_HOME" -O0

python3 scripts/benchmark-compiler.py \
  --compiler "$CAND" --input .../orig/classes --replacement .../edited/classes \
  --output-dir .../sb-bench-20-final/candidate --runs 20 --execute -- \
  --jdk "$JAVA_HOME" -O0 --dev
```

## Spring Boot fixture

`check-boot.sh` parity:

```sh
KEEP_JAR=1 scripts/check-boot.sh --dev
# ok on the JVM; ok natively, profile default; ok natively, profile formal
```

Manual edit→native→HTTP run used `fixtures/boot/target/beta.jar` (SHA-256
`4468f19c41d24bf51fdb266877be68de7221a212b1de423a7111a9a9b041ff4f`) with
`spring.aot.enabled=true` in an adjacent `app/spring.properties`, and an
edited jar built offline from a copy of `fixtures/boot/src` with
`ShopController.greeting` changed from

```java
return Map.of("message", greeter.greet(name));
```

to

```java
return Map.of("message", "edited:" + greeter.greet(name));
```

(`mvn -q -B -o package` in the copy; edited jar SHA-256
`58e3c5197430f1015e53b072523b3e931c52df6bc3bdf261bdafc8ed19652f09`). Build
command:

```sh
spacebound build --dev --jdk "$JAVA_HOME" \
  --missing-classes=runtime --reflection=app \
  --cache-dir .../cache --stats-json .../<case>.json \
  -o .../beta .../input/app .../input/beta.jar
```

After the edited rebuild, `SERVER_PORT=18093 .../beta` served
`GET /greeting?name=Ada` → `{"message":"edited:Hi, Ada"}` with HTTP 200 and
shut down gracefully on SIGTERM (exit 143). The original and edited jar differ
in application/AOT classes; the edited build reported 5 regenerated modules
and 13,909 reused.

## Gates run on the final tree

```sh
swift build
swift build -c release
swift test                                      # 215 tests passed
scripts/check-dev-profile.sh                    # output in dev-profile-gate.log
scripts/check-opt-levels.sh core phase8 reflection  # 25 checks at each level
SPACEBOUND_VERIFY_MODULE_INDEX=1 ... build --dev ...  # 414 forced, matched
KEEP_JAR=1 scripts/check-boot.sh --dev
```

Not run: full `scripts/ci.sh`, PetClinic gate, Spring Boot cold/warm 20-run
statistics (Boot numbers are single runs), watch/restart workflow.
