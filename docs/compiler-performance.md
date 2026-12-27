# Compiler performance

> Platform note: CI and the supported target are macOS 14+ arm64. Timings in this file and in the older audit that are labelled Linux x86-64 were measured with local wrappers not in the repository and are historical.

What a build reuses, when, and how to measure a change to the compiler. The
older audit is in [05_PERFORMANCE_BASELINE.md](audit/beta/05_PERFORMANCE_BASELINE.md).

## What a build reuses

All of it is in the cache directory. `--no-cache` turns it off,
`spacebound clean` deletes it, and a file that is missing or damaged only
makes the build take longer.

| Reused | If this is unchanged | Saves |
|---|---|---|
| The executable (`builds`) | Inputs, options, compiler, Clang, JDK and `-o` | The whole build |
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
key. Builds with `--lib` or generated Spring classes do not use the index.
`--verify-module-index` (or `SPACEBOUND_VERIFY_MODULE_INDEX=1`) regenerates
every module and fails if any reused object would differ.

The clean-build Clang step groups up to 16 LLVM modules per Clang process,
balanced by IR size. Each module still has its own object and object-cache
key; if a batch fails, its files are compiled one by one so the diagnostic
names the class. Codegen also emits only the declarations, external globals and
private constants each module uses.

## Timings

The Spring program `shop.Shop` at `-O0` on Linux x86-64 with 4 cores, main at
1e85ca0 against this change. Not measured on macOS.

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
- Measure Clang process startup versus optimization. A fused pipeline must
  retain deterministic diagnostic aggregation and the guarantee that
  rejected input is not linked; concurrent IR generation and Clang must
  share CPU/RSS budgets.
- Run the documented `.sbmeta` precompiled-library workflow with pinned
  framework/JDK inputs. Compare against ordinary builds at both optimization
  levels; preserve library ABI/slot consistency and reflection semantics.
- Spring proxy generation can execute user static initializers. Do not cache
  generated classes across changed inputs unless all external inputs and
  relevant environment are explicitly declared. Measure helper startup
  separately before changing its lifecycle.


## Measurements on macOS arm64 (2026-12-27)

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
