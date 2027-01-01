# Compiler performance

> Platform note: CI and the supported target are macOS 14+ arm64. Timings in this file and in the older audit that are labelled Linux x86-64 were measured with local wrappers not in the repository and are historical.

What a build reuses, when, and how to measure a change to the compiler. The
older audit is in [05_PERFORMANCE_BASELINE.md](audit/beta/05_PERFORMANCE_BASELINE.md).

## Where Java modules are compiled

LLVM compiles each module in the compiler's process (`Sources/CLLVMBridge`); Clang compiles only the runtime and the launcher, and links. No `.ll` files are written (`--emit-ir` writes them). The sections below that speak of Clang batches and Clang times for modules describe the builds before that.

Against the compiler that ran Clang (`4edf5fd`), on 2026-12-31 on an 18-core
Mac, release builds, medians of 3 runs, with the runtime's object cached and
every module's not:

| Program, level | Modules | Backend | Whole build |
|---|---:|---:|---:|
| LangCore, `-O0` | 486 | 0.56 → 0.32 s | 0.97 → 0.71 s |
| LangCore, `-O2` | 486 | 0.77 → 0.75 s | 1.32 → 1.28 s |
| LocalizedDates, `-O0` | 938 | 1.08 → 0.62 s | 2.16 → 1.68 s |
| LocalizedDates, `-O2` | 938 | 1.54 → 1.53 s | 2.95 → 2.90 s |

- With an empty cache, the gain is 1 to 5%: Clang takes about 2.9 s for the
  runtime alone, and the modules compile beside it.
- At `-O2`, LLVM's own work is most of the time, and batched Clang processes
  already spread their startup over up to 64 modules.
- The compiler's peak resident memory about doubles (248 → 423 MB for
  LocalizedDates with an empty cache). The old figure leaves out the Clang
  processes, so this does not say what the whole build needs.
- The compiler grows from 11 to 60 MB.
- In a `-O0` build of LocalizedDates, parsing the text is 1.2 s of the 7.4 s
  that the workers spend on modules, and writing objects 6.0 s. A builder
  without text could save at most the parsing.
- Not measured: a Spring Boot application (the machine had no Maven).

### Instruction selection at `-O0`

At `-O0` LLVM selects AArch64 instructions with GlobalISel, which cannot select
`llvm.threadlocal.address` or `llvm.frameaddress`. Each function that calls one
is selected again by SelectionDAG: 1,668 of 2,288 functions in a sample of a
Spring Boot program. On arm64 macOS and Linux spacebound asks for FastISel
instead. A cold `-O0` build of that program (Spring Boot 4.2.1, 15,106 modules,
18 cores, two runs):

| | Wall | CPU | Executable |
|---|---:|---:|---:|
| GlobalISel | 25.3 s | 223 s | 157.8 MB |
| FastISel | 23.0 s | 162 s | 150.0 MB |

`SPACEBOUND_ISEL=default` gives LLVM's choice back, and `SPACEBOUND_ISEL=fast`
asks for FastISel on another target. `-O2` is not affected.

## What a build reuses

All of it is in the cache directory. `--no-cache` turns it off,
`spacebound cache describe` inspects it, `spacebound cache clean` deletes it
(`spacebound clean` remains an alias), and a file that is missing or damaged is treated as a cache miss and rebuilt; security-relevant caches also verify integrity before use.

| Reused | If this is unchanged | Saves |
|---|---|---|
| The executable (`builds`) | Inputs, options, compiler, Clang, JDK and `-o` | The whole build |
| A method's reachability scan (`reachability`) | Class source digest, method code, session/call/initial-class state and structural shape context | Bytecode scanning, resolution and rules for unchanged methods; format-closure collections are cached separately, and monotonic `findReachable` passes continue one session instead of replaying (stable generated call classes keep all Boot passes reused; searched-method names/types are batched per drain and method-name buckets/ancestors cached). Body edits append only new entries to `.bin.delta`/`.fmt.delta` sidecars until they compact at 1 MiB or 4,096 entries |
| Layout/vtable numbering (`layout`) | Structural class/hierarchy/lambda-site shapes, libraries, reserved slots, toolchain and JDK identity | `vtableSlots`, shared vtable numbers and enum classes; per-class shape hashes are cached by source digest so body edits keep the layout cache hit (Boot edit layout 0.75 s → 0.35 s) |
| A dependency pack (`packs`) | Inputs/project digests, options, compiler/toolchain, JDK identity and upstream libraries | Probe reachability, Clang and codegen for the dependency/JDK closure; cross-project builds reuse the `.sbmeta` archives (Spring Boot project B 64.4 s → 6.7 s) |
| A module's object (`module-index`) | Its own source digest, its module signature, its context key, and the structural metadata of the classes its IR names | LLVM IR and Clang for that class |
| One object (`objects`) | The LLVM IR of the class, the options and Clang | Clang for that class |
| The link (`links`) | All objects, the runtime, the resources and `-o` | The link |

`module-index` stores one record per module. Each record lists the classes
whose symbols its generated IR references and a structural digest of each
class's metadata (members, interfaces, attributes and method code presence,
not method bodies). A method-body edit therefore changes only the edited
module's source digest. A field, signature or hierarchy change invalidates the
modules that depend on the changed class (including subclasses through the
recursive superclass/interface digest). The index keeps earlier records for a
module too, so switching back to an earlier source state still reuses its
object. A new property of `CodegenContext` has to go into the shared context
key. Builds with `--lib`/`--pack` include the library metadata digests and
compact vtable numbering in the context key; generated Spring classes still
skip the index.
The superclass of every class is in that key, because a call is direct when no
class below the receiver's overrides the method: a class that starts to extend
another one regenerates all modules, as an added class does.
`--verify-module-index` (or `SPACEBOUND_VERIFY_MODULE_INDEX=1`) regenerates
every module and fails if any reused object would differ.

Persistent backend workers compile LLVM modules in adaptive, byte-balanced
batches (16–64 modules, 8 MiB cap; see Phase 5 below) and overlap Clang with
module generation on large builds. Each module still has its own object and
object-cache key; if a batch fails, its files are compiled one by one so the
diagnostic names the class. Codegen also emits only the declarations, external
globals and private constants each module uses.

## Historical timings (pre-freeze Linux wrappers)

These numbers are historical and are **not** a current supported-platform
measurement. They were taken on Linux x86-64 with four cores, main at
`1e85ca0`, using local compiler wrappers that are not in the repository. They
predate the v12 freeze. Current supported-platform measurements are in the
macOS arm64 sections below and the linked evidence directories.

| Build | Before | After |
|---|---|---|
| Nothing changed | 0.15 s | 0.15 s |
| Another `-o`, or sources back in an earlier state | 8.9 s | 6.0 s |
| One class changed | 8.9 s | 9.1 s |
| Clean | 25 to 29 s | 28 to 30 s |

Clean builds vary by 5 s from run to run, so that difference is not a finding.

## Tried and left out

- **A cache of the verifier's result.** Verifying the 15,681 methods of Shop
  takes 0.25 s. Reading their frames back took 27 s, and they took 136 MB.
- **Indexes of the methods and fields of each class.** Reachability took 0.4 s
  longer, and code generation no less time.
- **Starting Clang on the largest classes first.** Clean builds took as long.
- **Clang `-fintegrated-cc1` on Apple Clang 21.** A 32-module batch stayed at
  ~0.63 s with or without the flag, so the batched driver path is unchanged.

## Post-merge PetClinic baseline (macOS arm64, 2026-12-27)

Fresh-cache PetClinic build on the final tree (`df8e04d` plus unwind tables
removed): `-O2` phase times were reachability 62.24 s, codegen 32.54 s,
Clang 177.68 s, link 2.99 s, total 289.68 s (298.79 s including the HTTP
gate); `-O0` total was 195.44 s (Clang 81.54 s). The optimized binary is
360.88 MiB. On `2c5d712` the same tree measured 287.00 s / 356.38 MiB before
the upstream `string-literals` merge. The 35,055 counted Clang calls cover
about 35,000 class modules in about 2,200 driver batches, each still
spawning a `cc1` per module; a probe
of 16 tiny IR files in one driver took 0.166 s (~10 ms/file) versus 2.225 s
for 100 one-file drivers (~22 ms/file). On a 400-module retained pre-merge IR
sample `-O1`/`-Os`/`-Oz` matched `-O2` object size (11.38/11.35/11.35 vs
11.38 MiB), so selective optimization levels are not a size win.
Measurements and GC/startup profile:
[`docs/audit/beta/evidence/29-post-merge-audit-2026-12-27/`](audit/beta/evidence/29-post-merge-audit-2026-12-27/NOTES.md).

## Phase 5 backend throughput (macOS arm64, 2026-12-29)

`Sources/Driver/BackendExecutor.swift` keeps `jobs` persistent compile workers
plus up to two finalization workers for a build or `lib` invocation. Module
generation writes an IR file and submits it to the live queue immediately;
compile workers form adaptive byte-balanced batches (16–64 modules, 8 MiB
default cap, `SPACEBOUND_CLANG_BATCH_MODULES`/`SPACEBOUND_CLANG_BATCH_BYTES`)
and hand finished objects to finalization workers for line-table filling and
cache publication. Pipelining turns on automatically at 1,024+ expected
modules (or `SPACEBOUND_CLANG_PIPELINE=1|0`). This replaces the old static
`balancedBatches(maxCount: 16)` loops in `Build.swift` and `Lib.swift`.

Release before (`636e665`) vs after on the same M1 Pro (10 cores), JDK 21.0.11,
fresh caches, `--dev` for LangCore and Boot no-pack:

| Case | Before | After | Notes |
|---|---:|---:|---|
| LangCore cold (5-run median) | 2.242 s | 2.229 s | 414 IR modules; pipeline off below threshold; 26 batches of 16 |
| Boot no-pack cold (wall / stats) | 64.39 / 64.36 s | 63.06 / 63.03 s | 215 IR batches (max 64, max 8.36 MB); 217 Clang processes; 25.61 s pipeline overlap |
| Boot no-pack, pipeline off | — | 63.36 s | isolates batch grouping + persistent workers (−1.0 s) |
| Boot pack create (13,597 classes) | 88.36 s | 85.42 s | lib stats: 213 batches, 20.77 s overlap, total 64.38 s |

Boot's module generation stretches from 11.6 s to 25.65 s during overlap and
Clang finishes in an 11.7 s tail; both stages are CPU-bound, so the pipeline
saves about 1.3 s over baseline (and 0.3 s in the final paired pipeline-off/on
run) rather than hiding the full Clang stage. The remaining backend costs are
visible in new stats: Boot Clang compile task sum 365.2 s, line-table fill
2.9 s, cache store 23.1 s. Raw evidence:
[`docs/development-evidence/phase5/summary.json`](development-evidence/phase5/summary.json).

## The quick check

`scripts/check-happy.py` builds the debug compiler and compares 17 ordinary
programs with the JVM. Measured on 2026-12-29 on an 18-core Mac, including the
`swift build`:

| Case | Time |
|---|---|
| Nothing changed | 11 to 21 s |
| A compiler edit that leaves the generated IR alone | about 25 s |
| No cache of its own, or an edit that changes the IR everywhere | 40 to 60 s |

`ObjectStreams` is the longest build. The compiler is built for debugging
because after a one-line edit in `Codegen` that build took 22 s and the release
build 115 s, more than the release compiler saves.

## CI budgets

The `budgets` job in `.github/workflows/ci.yml` runs
`python3 scripts/check-budgets.py` with the pinned JDK and release compiler.
The ceilings and provenance live in `scripts/budgets.json`:

- `langcore-cold`: median wall time of three clean `fixtures/core` `LangCore`
  builds with fresh caches (`-O0`, default JDK), budget 30 s.
- `langcore-warm-noop`: median wall time of three unchanged rebuilds against
  one primed cache, budget 2 s.
- Executable sizes: `fixtures/phase4` `Ops` at `-O0` and `-O2` (450 KB each)
  and `fixtures/core` `LangCore` at `-O0` (10 MB).

The ceilings are deliberately loose because hosted runners vary; they are
regression fences, not benchmark claims. When intentionally changing a budget,
measure on the pinned CI runner, record the new baseline and reason in the PR,
and update `scripts/budgets.json` together with this section. The local
baseline on Apple M1 Pro (10 cores), macOS 27.3, Corretto 21.0.11.10.1 was
5.97 s cold, 0.13 s warm, 219,024 bytes for `Ops`, and 4,437,592 bytes for
`LangCore`. `SPACEBOUND_BUDGET_RESULTS=/tmp/budgets.json` writes the machine
readable results uploaded by CI.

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
   using their documented Spring/AspectJ versions, downloaded and verified with
   `scripts/fetch-spring-jars.sh`.
3. A pinned standard Spring Boot Web executable JAR once it links, starts
   without a runtime JVM, serves expected JSON from a real HTTP request and
   shuts down cleanly.

## Next experiments, gated by measurements and correctness

- If outer reachability pass counts and profiles justify it, replace full
  recomputation with incremental discovery while preserving reflection roots,
  JDK admission, dynamic edges, format suppression and exact diagnostics.
  The current driver still runs the existing fixed-point passes.
- Persist class-archive indexes/parsed summaries only once an eviction and
  exact-input identity policy is proven. For resource images with large
  retained files, measure a streamed writer.
- Trace per-module codegen dependencies (including changes in virtual slots,
  constant/annotation metadata, and call resolution) before narrowing the
  conservative snapshot key for bytecode edits. Compare IR/object digests
  with a fresh full build and test class addition, removal, signatures,
  annotations, resources, JDK and runtime changes. Avoid unsafe partial keys.
- Measure Clang process startup versus optimization. Phase 5 added persistent
  Spacebound backend workers, adaptive batches and pipelining while retaining
  deterministic diagnostics/rejection; a truly persistent Clang/LLVM server
  (avoiding one `cc1` per module) remains to be evaluated against CPU/RSS and
  correctness budgets.
- Run the documented `.sbmeta` precompiled-library workflow with pinned
  framework/JDK inputs. Compare against ordinary builds at both optimization
  levels; preserve library ABI/slot consistency and reflection semantics.
- Spring proxy generation can execute user static initializers. Do not cache
  generated classes across changed inputs unless all external inputs and
  relevant environment are explicitly declared. Measure helper startup
  separately before changing its lifecycle.


## Benchmark of `9eacec4` against its parent `aa2c52c` (macOS arm64, 2026-12-27)

This benchmark exercises the reachability, code generation and Clang-batching
change in commit `9eacec4` directly. Both compilers were built in release mode
from clean worktrees on the same Mac (Apple M1 Pro, 10 cores, macOS 27.3,
Swift 6.4.4, Apple Clang 21, JDK 21.0.11). The input was a freshly compiled
`fixtures/core/src/LangCore.java` class directory (`--release 21`), and the
edit replacement added one dead local-increment branch at the start of
`main` without changing signatures. Each cell is the median of five complete
runs on a fresh cache per run; `/usr/bin/time -l` supplied peak RSS and
`--stats-json` supplied phase times. Raw results and provenance are in
[`docs/audit/beta/evidence/26-goals-2026-12-27/benchmark/`](audit/beta/evidence/26-goals-2026-12-27/benchmark/).

| Workload / phase | `aa2c52c` before | `9eacec4` after | Change |
|---|---:|---:|---:|
| Cold clean build: reachability | 4.094 s | 2.050 s | -50% |
| Cold clean build: analyze | 0.082 s | 0.078 s | -5% |
| Cold clean build: codegen | 1.252 s | 1.560 s | +25% |
| Cold clean build: Clang objects | 8.772 s | 4.481 s | -49% |
| Cold clean build: link | 0.328 s | 0.331 s | 0% |
| Cold clean build: total (stats) | 15.207 s | 9.182 s | -40% |
| Cold clean build: external wall | 15.281 s | 9.229 s | -40% |
| Cold clean build: peak RSS | 503 MB | 501 MB | -0% |
| Nothing changed: external wall | 0.203 s | 0.205 s | 0% |
| Another `-o`: external wall | 5.612 s | 3.680 s | -34% |
| One method body edited: external wall | 6.605 s | 3.786 s | -43% |
| `--no-cache`: external wall | 14.673 s | 8.722 s | -41% |
| `--no-cache`: peak RSS | 502 MB | 501 MB | 0% |

The reachability and Clang batching gains are real and large. Cold codegen is
slower by about 0.31 s on this fixture; the small-input path still pays the
extra bookkeeping of the module-index/dependency snapshots. On the edited
input, only one of 2,026 modules regenerates, so the codegen cost is paid
once and the wall time drops by 43%. The PetClinic executable and its build
timing are measured separately in [`docs/binary-size.md`](binary-size.md);
the previous partial Boot observation in the section below remains the
reference for that workload.

## Measurements on macOS arm64 (2026-12-27)

> The tables in the rest of this section are the earlier measurements from
> the same day, kept for the Boot and Shop figures. The `LangCore` rows above
> repeat and supersede the `Small fixtures/core` rows there.

Apple M1 Pro (10 cores), macOS 27.3, Swift 6.4.4, Apple Clang 21, JDK
21.0.11, release Spacebound, `-O0`, fresh cache per run. Every figure is the
median or stable value of repeated runs (`--stats-json` phase timings; peak
RSS from `/usr/bin/time -l`).

| Workload / phase | Before (`aa2c52c`) | After |
|---|---:|---:|
| Small `fixtures/core` `LangCore` clean: reachability | 4.02 s | 2.04 s |
| Small `LangCore` clean: Clang objects | 8.60 s | 4.48 s |
| Small `LangCore` clean: codegen | 1.25 s | 1.54 s |
| Small `LangCore` clean: total | 14.93 s | 9.16 s |
| Small `LangCore` clean: peak RSS | 500 MB | 502 MB |
| Small `LangCore` method-body edit: modules regenerated | all | 1 of 2,026 |
| Small `LangCore` method-body edit: codegen | 1.25 s | 0.64 s |
| Boot clean: reachability | 17.19 s | 8.90 s |
| Boot clean: codegen | 8.99 s | 11.09 s |
| Boot clean: IR bytes generated | 2,262,121,564 | 1,758,155,508 |

Boot on this branch stops at four pre-existing codegen diagnostics in
`--reflection=app` builds with JDK 21.0.11, so its Clang and link phases are
not measured; its reachability phase and IR volume are.

On `fixtures/phase8` (a small program) a build after editing one method body
regenerates one of 27 modules and reuses the other 26; `--verify-module-index`
regenerates all 27 and matches. The object files of `LangCore` are
byte-identical after PRs 1, 2 and 4.

## Invalidation by recorded facts (2026-12-31)

`fixtures/core` `LangCore` (486 modules), release compiler, JDK 21, 18 cores,
`-O0`; medians of five runs, `HEAD` (`c945ada`) against the working tree.

| Build | Before | After |
|---|---:|---:|
| Cold: total | 3.346 s | 3.370 s |
| Cold: reachability | 0.147 s | 0.163 s |
| Body edit: total | 0.334 s | 0.358 s |
| Body edit: modules regenerated | 1 | 1 |
| Added method: total | 0.481 s | 0.368 s |
| Added method: modules regenerated | 486 | 1 |
| Added method: summaries reused / scanned | 0 / 2637 | 2623 / 14 |

Checking facts costs a body edit 24 ms. The summary file grew from about 1.0 MB
to 1.5 MB. A run of all programs of `check-happy.py` took 28-29 s whether each
build got all cores or a third of them, so the job settings are unchanged.

### Spring Boot

`fixtures/boot` (15,104 modules), `--reflection=app --missing-classes=runtime`,
medians of five runs on the same machine.

| Build | Before | After |
|---|---:|---:|
| Cold: total | 22.4 s | 24.3 s |
| Method-body edit: total | 8.1 s | 8.8 s |
| Added method: total | 17.6 s | 9.6 s |
| Added method: modules regenerated | 15,104 | 3 |

**Cold builds and body edits are slower**, unlike the 24 ms above: recording
facts adds about 1 s to cold reachability, and a body edit spends 0.3 s more
there and 0.3 s more in the module index, which is a text file of about 48 MB.
The index refers to facts by number; looking them up by string made a body edit
9.6 s.

Not measured: PetClinic and Linux.

## Reuse between projects, before shared keys (2026-12-31)

Release compiler at `773d8af`, JDK 21, 18 cores, `--dev`. A and B are
`fixtures/boot` and a copy with another package, controller and DTOs, with the
same 35 nested jars. Raw numbers, and the LangCore and small-program runs:
`development-evidence/cross-project/summary.json`.

| B built | Wall | Reachability | Modules reused |
|---|---:|---:|---:|
| Alone | 21.9 s | 6.5 s | 0 |
| After A, as the compiler is | 18.4 s | 6.5 s | 0 (only 22 of 15,105 objects are compiled) |
| After A, with shared cache keys (experiment, not committed) | 9.4 s | 3.9 s | 15,068 of 15,105 |

The experiment removes the main class from the module index key and the input
paths from the summary key, and moves the embedded JDK data from the index key
to the modules that read it. `--verify-reachability` (3 passes) and
`--verify-module-index` passed on B. An application with other dependencies
(11 of 35 jars the same) went from 22.6 s to 15.4 s. Small unrelated programs
reuse less: vtable numbers differ, and one that has call classes changes every
module.

## Reuse between projects with shared keys (2026-12-31)

The same machine, applications and flags, with the keys of the module index and
of the reachability summaries free of paths and main class. Medians of three
rounds: `development-evidence/cross-project/shared-keys.json`.

| Build | Wall | Reachability | Codegen | of it module index | Modules reused |
|---|---:|---:|---:|---:|---:|
| A, empty cache | 22.5 s | 6.8 s | 9.6 s | 0.1 s | 0 |
| A, nothing changed | 0.05 s | | | | |
| A, body edit | 8.2 s | 3.5 s | 2.3 s | 0.9 s | 15,102 |
| A, added method | 8.3 s | 3.5 s | 2.4 s | 0.9 s | 15,102 |
| B, empty cache | 22.6 s | 6.9 s | 9.6 s | 0.1 s | 0 |
| B after A | **8.8 s** | 3.5 s | 2.5 s | 0.9 s | 15,068 |

B after A reused all 7,799 library modules, 7,099 of 7,116 JDK modules and 170
of 190 application modules. Against the first table, cold builds (22.0 s) and
body edits (8.15 s) are as before. After all these builds the cache held 730 MB,
80 MB of it module index and 100 MB reachability summaries.

What is left of B after A, and of a body edit: reachability (3.5 s, which
replays every summary), reading and checking the module index (0.9 s), the rest
of code generation (about 1 s), the C and support objects (1.1 s) and the link
(0.6 s). Packs of the same code could not remove reachability, which is the
largest part, so they wait.

A build with JDK 25 after one with JDK 21 reused no module: classes that the
programs share differ between the two.
