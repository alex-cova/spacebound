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
| All objects (`module-index`) | Everything that code generation reads, of all classes | LLVM IR and Clang |
| One object (`objects`) | The LLVM IR of the class, the options and Clang | Clang for that class |
| The link (`links`) | All objects, the runtime, the resources and `-o` | The link |

The key of `module-index` covers the whole program, because the code of a class
can depend on any other class through vtables, layout and reflection. An edit
to one class therefore misses. It hits when only the resources or `-o` changed,
or when the sources are back in an earlier state, for example after a branch
switch. A new property of `CodegenContext` has to go into that key. Builds with
`--lib` or generated Spring classes do not use it.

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
