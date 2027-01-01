# Backend performance audit: code generation, LLVM, Clang and linking

Measured on 2027-01-01 at `b4316c9` plus the opt-in trace described below.
Apple M-series, 18 cores, 64 GB, macOS 27.3, Apple Clang 21.0.0, LLVM 22.1.8 in
process, JDK 21.0.11. The program is `fixtures/boot`, built as the incremental
benchmark builds it (`--dev --missing-classes=runtime --reflection=app`). Nothing
here changes what a build makes, and no optimization has been implemented.

**Measured** means a number in `docs/development-evidence/backend-audit/`.
**Estimated** means an inference from those numbers; no estimate has been tried.

## Summary

A body edit takes **5.15 s** (median of 5, range 5.12–5.18).

- **Clang is not the cost.** The reported "clang 1.37 s" is the time from the
  first backend job to the last, which overlaps module generation. The one
  compilation (`_launcher.c`) takes 0.10 s. Clang is otherwise asked its version
  twice (9 ms each) and drives the link.
- **LLVM is not the cost.** One module of 15,104 is regenerated; its LLVM job takes
  5.6 ms.
- **The cost is whole-program work that each build repeats**: reachability
  (1.10 s), link (0.62 s), module index (0.61 s), checking cached objects
  (0.54 s), verifying every method (0.50 s), resources and launcher (0.47 s),
  grouping methods by class (0.36 s).
- **The 1.92 GB peak is the linker's**, not the compiler's. `ld` run alone peaks
  at the same 1.92 GB. The compiler's own footprint peaks at 1.36 GB and it still
  holds 1.31 GB while `ld` runs. Earlier reports of mine gave 1.92 GB as the
  memory of the compiler; that was wrong for incremental builds.

## Pipeline

```
 in the compiler process                                       external process
 ------------------------------------------------------------  -------------------
 probe toolchain ............................................. clang --version
 fingerprint inputs --(unchanged and output intact)--> done
 load inputs, JDK index
 reachability  (summaries, snapshot, class parsing)
 verify every reachable method            [parallel]
 group methods by class
 layout: vtable numbers, codegen context  (cache)
 module index: which modules read nothing that changed
 for each of 15,104 modules:              [parallel]
   reused  -> read object, SHA-256, touch
   else    -> bytecode -> (Java IR at -O2) -> LLVM IR text
              -> parse -> O0/O2 passes -> object
              -> fill line table -> store            (LLVM C++ API)
 resources image, launcher.c ................................. clang -c _launcher.c
 runtime units (only if not cached) .......................... clang -c  x 25
 store module index; link stamp
 link ........................................................ clang -> ld
 publish (rename), stats, build record
```

Through the LLVM API: IR parsing, passes, instruction selection, object writing.
A fresh `LLVMContext` per module, one `TargetMachine` per worker that compiles.
IR is not verified by the release compiler (`SPACEBOUND_VERIFY_IR` turns it on).
IR passes from codegen to LLVM as text in memory; it reaches disk only with
`--emit-ir`. Temporary files of a body edit: `_launcher.c`, `_launcher.o`,
`_resources.bin`, one module object (50 MB in all), and a response file for the
link.

External: Clang for C (runtime and launcher) and as the link driver; `ld`. `ar`,
`llvm-objcopy` and `xcrun` serve libraries, Swift packages and iOS, which this
program does not use.

## Scenarios

Medians of 5 rounds. Each build follows the one above it into one cache.

| Scenario | Wall s | CPU s | Peak RSS MB | Subprocesses | LLVM modules | Cache written MB |
|---|---|---|---|---|---|---|
| cold | 23.41 | 151.5 | 4,328 | 31 | 15,104 | 649 |
| unchanged | 0.05 | 0.0 | 30 | 1 | 0 | 0 |
| same inputs, new output | 5.52 | 19.6 | 1,918 | 3 | 0 | 4 |
| body edit | 5.15 | 19.9 | 1,918 | 4 | 1 | 59 |
| added call already made | 5.36 | 21.3 | 1,918 | 4 | 1 | 59 |
| newly reachable call | 7.87 | 23.6 | 1,918 | 4 | 4 | 68 |
| added method | 7.90 | 23.7 | 1,918 | 4 | 4 | 73 |
| removed method | 7.33 | 23.0 | 1,918 | 3 | 0 | 34 |

Subprocesses do not count `ld`, which the link driver starts.

### Clang invocations

| Invocation | When | Inputs | Output | Wall / CPU s | Reusable? |
|---|---|---|---|---|---|
| `--version` (twice) | every build | – | text | 0.009 / 0.006 | It keys the cache. The second call could use the first's answer. |
| `-dumpmachine`, `-###` | new cache | – | triple | 0.007, 0.010 | Already cached. |
| `-c` runtime unit (25) | new cache, new runtime or Clang | one C file and headers | object | 3.9 in sum, of which `spacebound_runtime.c` 1.53 | Already cached. |
| `-c _launcher.c` | cold and every edit measured | 4.5 MB of C and a 25.6 MB resource image | 24.7 MB object | 0.097 / 0.09 (frontend alone 0.06) | Not as it is: see below. |
| link | every build that is not up to date | 15,130 objects, 426 MB | 146 MB | 0.59 / 4.85 | Skipped when the stamp matches. |

`_launcher.o` must change on a body edit: the resource image it embeds holds the
bytes of the program's class files, which Spring reads. The tables beside it are
program-wide (registrations, outlines, resources). "Removed method" compiles no
launcher because the cache holds the one of that program.

In the edits, both inputs and output of the launcher and of the link changed.
For "same inputs, new output" neither did: that build repeats 5.5 s of work to
write the same program elsewhere.

## Critical path

The main thread's phases follow one another and it waits for all parallel work,
so the wall times below add up to the build and nothing is counted twice.
Concurrency is the CPU seconds of the phase over its wall time.

| Phase of a body edit | Wall s | CPU s | Concurrency | Waits on |
|---|---|---|---|---|
| reachability | 1.10 | 1.87 | 1.7 | CPU; 0.23 s on class-preparing threads |
| link | 0.62 | 4.87 in `ld` | 7.9 | `ld` |
| module index | 0.61 | 1.84 | 3.0 | CPU |
| module generation | 0.54 | 3.00 | 5.6 | workers (6 of them) |
| verify methods | 0.50 | 6.59 | 13.1 | workers |
| resources and launcher source | 0.47 | 0.47 | 1.0 | CPU |
| group by class | 0.36 | 0.38 | 1.1 | CPU |
| load | 0.31 | 0.31 | 1.0 | CPU |
| layout | 0.27 | 0.27 | 1.0 | CPU |
| stats | 0.11 | 0.11 | 1.0 | CPU |
| launcher compile (rest of it) | 0.11 | 0.09 | – | `clang` |
| fingerprint, toolchain, record, others | 0.12 | 0.13 | – | |
| process start and exit | 0.03 | – | – | |

Build-wide: 3.9 cores of 18 on average; 0.74 s (14%) waiting on external
processes; no disk reads (the page cache is warm) and about 60 MB written. The
build is CPU-bound, and most of its sequential time
is on one thread.

The `codegen 2.0 s` of `--stats-json` is group by class, layout, module index and
module generation together. Only part of the last is code generation.

## Code generation on a body edit

- 1 class regenerated (`OrderService`, 47.6 KB of IR; the class has 4 methods with
  code), 15,103 objects reused, no runtime unit compiled. `methods_emitted`
  (90,894) counts the methods of all modules, not those lowered.
- Invalidation is per class and precise for body changes.
- A newly reachable call regenerates 4: the edited class and `Math`,
  `StrictMath`, `FdLibm$Cbrt`, which have new reachable methods. Genuine.
- An added method regenerates the IR of 8 modules, of which 4 give a new object;
  **the other 4 were regenerated for nothing**. `ShopController`, `WatchEvent`,
  `FileWatcher$WatcherThread` and `sun.nio.fs` classes miss on "vtable number of
  `context()`" or `all()`: vtable numbers are shared by the whole program, so a
  method added to one class renumbers slots that unrelated classes call. Which of
  the 8 were unchanged was not recorded. It costs little here.

**Every method is still verified** (0.50 s, 6.6 CPU s), although in `--dev` only
regenerated modules use the result.

**The analyses are never released.** `analyses.removeAll` after code generation
frees nothing, because `byClass` and `moduleMethods` hold the same values. A heap
snapshot taken during the link shows 90,894 block lists and frame maps alive.

## Checking cached objects

Each build reads every reused object, hashes it and updates its time: 15,130
objects, 401 MB, **2.45 CPU s** of checking and 0.30 of touching, inside the 0.54 s
of module generation.

**Correction (2027-01-01).** This section first said that
`Sources/Hashing/SHA256.swift` does not use the processor's SHA instructions. That
holds only without CryptoKit, as on Linux. On macOS the digest already was
CryptoKit's. Most of the 2.45 CPU s was per object overhead around the hashing:
`URL`, `String(contentsOf:)` and `Data`, and the system calls. Checking by path
with `open` and `read` takes it from 2.32 to 1.59 CPU s and the body edit from
4.94 to 4.84 s (medians of 6, alternating the two compilers).

## Linking

Measured on the commands of a body edit, each run alone, median of 5.

| | Wall s | CPU s | Peak RSS MB | Executable bytes |
|---|---|---|---|---|
| `clang` driver (with `ld`) | 0.595 | 4.85 | 1,919 | 146,319,816 |
| `ld` alone | 0.450 | 4.70 | 1,919 | same |
| `ld` without `-dead_strip` | 0.43 | 4.64 | 1,924 | 148,671,928 |
| `ld` without `-x` | 0.48 | 4.82 | 1,970 | 179,261,416 |
| `ld`, unchanged modules joined into 1 object | 0.556 | 1.14 | 1,251 | 146,319,816 |
| `ld`, joined into 18 objects | 0.274 | 1.66 | 1,364 | 146,319,816 |

- The driver adds about 0.15 s.
- `ld` reads all 15,130 objects every time, of which an edit changes 2 (1 module
  and the launcher). 14,915 modules are JDK or library classes.
- `ld -print_statistics`: parse 231 ms, layout 101, resolve 92, write 68,
  dead-strip 41, linkedit 26, fixups 26, debug map 4.
- About 6.2 million relocations, 2.6 million symbols. DWARF is about 20 MB of the
  objects (`__debug_line` 12.8, `__debug_frame` 5.5); no `dsymutil` runs.
- No static archives for this program. Dead stripping saves 2.4 MB, `-x` 33 MB;
  neither costs measurable time.
- Joining needs `ld -r -keep_private_externs`; without it the link fails on the
  runtime's hidden symbols. Joining took 0.6–0.8 s one group after another. **Not
  verified**: that a program linked from joined objects runs, or is byte for byte
  deterministic.
- Packs and libraries are archives linked with `-all_load`, which by the code
  still gives `ld` every member. Not measured.

## Memory, disk and processes

Compiler footprint (dirty memory) at the end of each phase of a body edit: load
0.31 GB, reachability 1.06, verify 1.18, group 1.27, layout 1.05, module index
1.21, resources 1.31, link 1.32. Cold: 1.59 after reachability, **4.21 after
module generation**.

Heap of the compiler while `ld` runs (1.33 GB in 4.5 million allocations):

| What | MB |
|---|---|
| arrays of decoded instructions | 279 |
| strings (1.8 million) | 196 |
| byte arrays | 178 |
| `Data` buffers and their objects | 171 |
| 9 `[MethodRef: MethodRef]` dictionaries | 69 |
| constant pools | 55 |
| 13 `[String: ClassFile]` dictionaries | 47 |
| 36 `Set<MethodRef>` | 38 |
| frame maps and block lists of the analyses | 49 |

The two processes are resident together, so the machine needs about 3.2 GB for a
body edit (estimated: the sum of separate peaks).

A body edit writes 59 MB to the cache: the reachability snapshot 26.9 MB, the
launcher object 24.7 MB, shapes 2.7, manifest 2.7, link stamp 1.2, one index
shard 1.2. At that rate the 5 GB limit is reached in about 85 edits (estimated).

## Cold builds

Not the subject, but seen on the way:

- Runtime units are submitted after module generation, so the build then waits
  1.52 s for them, about what `spacebound_runtime.c` takes.
- `SPACEBOUND_BACKEND_PIPELINE=0` builds cold in **21.32 s instead of 23.41** (3
  rounds), at 4.91 GB instead of 4.33. A body edit is the same either way
  (5.09 against 5.15).
- Storing the module index takes 1.59 s on one thread.
- Module generation runs 14 of 18 cores (124 CPU s in 8.7 s), with one LLVM
  context for each of 15,104 modules.

## Repeated or unnecessary work

Found on a body edit; each is described above.

1. Every reachable method is verified; one module's results are used.
2. The methods are sorted three times and asked twice whether they are intrinsic.
3. Every reused object is read and hashed, then read again by the linker.
4. Unchanged resources are inflated from the jar and laid out again.
5. `clang --version` is run twice.
6. A build of unchanged inputs to a new path runs everything again (5.5 s).
7. Codegen is held to 6 workers to leave cores for a backend that has one module;
   this costs about 0.05 s.

## Opportunities

Ranked for the body edit, by gain against risk. None changes the executable or its
speed unless said. "Memory" is the compiler's.

| # | Opportunity | Measured cost | Avoidable work | Estimated gain | Complexity | Correctness risk | Memory |
|---|---|---|---|---|---|---|---|
| 1 | Check cached objects with less overhead (first listed as hardware SHA-256; see the correction above) | 2.45 CPU s in object checks | the overhead around hashing | measured: 0.1 s wall, 0.7 CPU s | low | low: the digests are identical | none |
| 2 | Sort the methods once and classify each once | three sorts of 90,000 methods (0.14 s sampled), `isIntrinsic` over all of them twice (0.23 s sampled) | the repeats | 0.2–0.3 s | low | low: same order, same answers | slightly less |
| 3 | Verify only the methods whose module is regenerated | 0.50 s, 6.6 CPU s | nearly all on an edit | 0.4–0.45 s | medium–high | **medium–high**: a verdict depends on the class hierarchy, which the module facts do not record. Needs its own facts and a differential check | about −0.1 GB |
| 4 | Link unchanged modules as a few joined objects | `ld` 0.45 s, 1.9 GB | re-reading 14,900 objects | 0.18 s, 3 CPU s, −0.55 GB of peak | high: a new cached artifact, excluded for now | medium: determinism and running unverified | linker −29% |
| 5 | Resources: do not inflate and place unchanged entries again; outlines likewise | 0.47 s | part: inflating 0.13, placing 0.08, outlines about 0.1 | 0.1–0.3 s | medium | medium: stale resources | less |
| 6 | Release analyses and class data before the link | 1.31 GB held during the link | unknown part of it | no time; lower combined peak, not estimated | low–medium | low | the point of it |
| 7 | Call `ld` directly | 0.15 s of driver | most of it | 0.1 s | medium | medium: SDK and platform arguments must follow Clang's | none |
| 8 | Resource image in an object of its own, not in the launcher's | 24.7 MB cached for each edit | recompiling the tables with the data | little time; cache grows about 40% slower | low–medium | low | none |

For cold builds: compile runtime units from the start (up to about 1.4 s, low
risk); revisit the pipeline's split of cores (2.1 s on this machine against
0.6 GB, needs a smaller machine too); store the module index in parallel (1.59 s).

The two largest items left, reachability (1.10 s) and the module index (0.61 s),
are what Stages 4.3, 4.4 and Batch 3 address. They stay deferred.

1 and 2 together are the cheapest start: about 0.5 s of 5.15 (estimated). With 3,
about 0.9 s. Nothing here brings a body edit near 1 s; that needs the
whole-program steps to stop being repeated.

## A correctness matter, apart

The known stack overflow of `check-spring-reflection.sh` is in `Inlining.bodies`,
which only optimized builds run, on the calling thread. Code generation workers
have 16 MB stacks; this pass has the caller's, which in Swift Testing is small.
Whether the recursion is deep or only its frames large was not established. It
does not affect the measurements here (`--dev` does not inline).

## Not measured

- `--release` builds, where Java IR, inlining and stack allocation also run.
- Linux.
- Which objects hold the 279 MB of instructions, and what of the heap could be
  released.
- Why module generation scales poorly: 18 threads instead of 6 take the same
  0.5 s with twice the CPU. Contention in the file system calls is a guess.

## Reproducing

`SPACEBOUND_TRACE=<file>` makes the compiler write the phases of its main thread
(wall, CPU, footprint, disk bytes), every worker job and subprocess, and counts of
the object checks. `SPACEBOUND_TRACE_KEEP_TEMP=1` keeps the temporary directory.
Without the variables each site is a test for nil, and the program built from the
Boot fixture is byte for byte what it was before the trace.

```sh
swift build -c release
docs/development-evidence/backend-audit/measure.py inventory inventory.json
docs/development-evidence/backend-audit/measure.py timing timing.json 5
docs/development-evidence/backend-audit/measure.py commands commands.json 5
```

The heap and source-line figures came from `heap` and `sample` on one build.
