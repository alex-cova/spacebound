# Backend optimization phase: measurements

**Closed and accepted on 2027-01-01.** Deferred: verification reuse, reachability
Stages 4.3 and 4.4, Batch 3 persistent proofs, pre-linked object artifacts, new
cache formats and vtable changes.

Measured on 2027-01-01 on an Apple M5 Max (18 cores), macOS 27.3, JDK 21.0.11,
release compilers, on `fixtures/boot` as the
[backend audit](../../backend-performance-audit.md) builds it (`--dev`).

- `before-timing.json`, `before-memory.json`: the compiler at `90dc05d`, by
  `../backend-audit/measure.py timing` (5 rounds) and `memory` (3 rounds).

## Batch 1: object checks and SHA-256

Medians of 6 body edits, alternating the compilers, one cache each.

| | Before | After |
|---|---|---|
| Body edit wall s | 4.94 | 4.84 |
| CPU s | 19.62 | 18.96 |
| Object checks, CPU s | 2.32 | 1.59 |
| Module generation wall s | 0.51 | 0.40 |
| Compiler and linker peak MB | 3,441 | 3,440 |

The new compiler built on the old one's cache: it regenerated the IR of all
15,104 modules, because the module index is keyed by the compiler, compiled none
of them, and found 15,129 objects (the launcher was the one miss).

The portable digest, 256 MiB on Linux arm64 in Docker:

| MB/s | Swift | With the processor |
|---|---|---|
| Release | 390 | 3,330 |
| Debug | 24 | 415 |

The x86 SHA path was compared with a plain implementation under Docker's
emulation, not on x86 hardware.

## Batch 2: classify the reachable methods once

The reachable methods were sorted four times (the reflection warning sorted all
of them a second time before it kept the application's) and asked twice whether
they are intrinsic. Medians of 6 body edits, alternating with Batch 1's compiler.

| | Batch 1 | Batch 2 |
|---|---|---|
| Body edit wall s | 4.86 | 4.58 |
| CPU s | 18.95 | 18.62 |

Cold builds, a body edit and an added method made the same objects, the same
executable and the same messages as Batch 1's compiler.

## Batch 4: what a build writes into the cache

`writes.py` made `cache-writes.json`: MB written per artifact and scenario, for Batch 2's
compiler (`b2`) and this batch's (`b4`), on macOS. It was not measured on Linux.
A body edit writes 59.96 MB, none of it a repeat of what the file held:

| Artifact | MB | Why it changes |
|---|---|---|
| Reachability snapshot | 26.93 | one file for the whole program |
| Objects | 24.69 | the edited class, and the launcher object with the resource image |
| Layout shapes | 2.75 | one file with a digest of every class |
| Reachability manifest | 2.68 | the fingerprint of one entry |
| Module index and link stamp | 2.34 | |
| Build record and digests | 0.58 | |

What this batch changes:

- A file that would be written with what it holds only gets a new date. This
  saves the 2.7 MB manifest when a build with unchanged inputs makes a new
  output. It does not make a body edit smaller. (`cache-writes.json` shows the
  manifest as written in that scenario because it gives the input a new path,
  and so a new manifest.)
- The snapshot, layout files and manifest now count towards the size limit, and
  a build that stored any object looks at the limit. Before, edits grew the cache
  without `prune` seeing it until a build that missed 100 objects or wrote
  reachability summaries.

Making a body edit write less needs new formats, which are not implemented and
need approval:

1. Split the snapshot into parts, so that an edit rewrites the parts it changes.
2. Store the resource image in chunks apart from the launcher object. This also
   needs the image itself not to change with one class.
3. A link stamp and layout shapes that can be updated in place or by a delta.

## Batch 5: memory held while the linker runs

Two things kept the program's classes. The build was one function, so the
classes, analyses and codegen contexts lived through the link. And every
reachability session held itself through the rules it owns, so it and what it
loaded were never freed.

At the link of a body edit, the compiler's footprint was 1.2 GB before
(4.4 million heap objects, 15,000 parsed classes) and 313 MB after.

`link-memory-before.json` and `link-memory-after.json`, by `measure.py memory`
(3 rounds), which now records the physical footprint too. Resident size also
counts pages a process freed that the system has not taken back.

| Peak footprint of compiler and linker together, MB | Before | After |
|---|---|---|
| Cold build | 4,737 | 4,403 |
| Body edit | 2,697 | 1,721 |
| Added call already made | 2,790 | 1,735 |
| Newly reachable call | 2,991 | 1,848 |
| Added method | 2,984 | 1,866 |
| Removed method | 2,893 | 1,805 |

The sessions alone, without the split, took the body edit only to 2,667 MB and
the cold build to 4,250, which differs from 4,403 by how one cold peak does from
the next. Wall times did not change. The compiler's own peak, which comes before
the link, did not either, but for the cold build.

## Batch 7: vtable numbers (design only)

See [vtable-invalidation-design.md](../../vtable-invalidation-design.md).

## Batch 6: the overlap of code generation and the backend

Cold builds, medians of 3, configurations in turn (`pipeline-matrix.json`).
`SPACEBOUND_BACKEND_PIPELINE=0` turns the overlap off.

| Jobs | Overlap: s | MB | Without: s | MB |
|---|---|---|---|---|
| 6 | 32.64 | 4,730 | 28.96 | 5,041 |
| 10 | 28.18 | 4,858 | 24.53 | 4,982 |
| 18 | 22.48 | 4,257 | 20.32 | 4,890 |

At 18 jobs, other splits: 9 for code generation and 9 for the backend 21.76 s;
6 and 18 22.66 s.

Building without the overlap is faster at every width, with under 0.5 s between
runs. With it, code generation has a third of the jobs and takes 8.5 s and not
2.9 at 18 jobs, which the earlier start of the backend does not make up.
**The default is unchanged**: the overlap bounds the IR held at once, which
grows with the program, and this is one application on one machine with much
memory. Dropping it, or giving code generation more of the jobs, is worth
trying on a small machine and a larger program.

### Runtime units from the start (adopted)

The runtime units depend on no module but were compiled after all modules were
generated. Cold builds, medians of 3 (`early-runtime.json`):

| Jobs | Before s | After s |
|---|---|---|
| 6 | 33.23 | 31.94 |
| 10 | 28.63 | 27.42 |
| 18 | 22.83 | 21.52 |

The executable and objects are the same. A build that fails in code generation
may now wait for runtime units that are compiling. Any failure between the
start of the backend and its wait now stops the workers, which some left
waiting.

## The whole phase

The compiler at `90dc05d` against the final one, run one after the other on an
idle machine (`end-*.json`). Wall time in seconds, medians of 5; peak footprint
of compiler and linker together in MB, 3 rounds.

| `--dev` | Wall before | after | MB before | after | Modules regenerated |
|---|---|---|---|---|---|
| Cold (6 rounds for MB) | 22.63 | 21.03 | 4,176 | 4,192 | 15,104 |
| Unchanged | 0.05 | 0.05 | 9 | 9 | 0 |
| Same inputs, new output | 5.34 | 4.73 | 2,676 | 1,716 | 0 |
| Body edit | 4.97 | 4.61 | 2,701 | 1,720 | 1 |
| Added call already made | 5.21 | 4.85 | 2,811 | 1,725 | 1 |
| Newly reachable call | 7.64 | 7.31 | 3,015 | 1,848 | 4 |
| Added method | 7.65 | 7.32 | 3,020 | 1,858 | 8 |
| Removed method | 7.08 | 6.72 | 2,827 | 1,801 | 0 |

A body edit takes 18.55 CPU s against 19.70. Cache bytes written did not change
(650 MB cold, 60 MB for a body edit).

| `--release`, medians of 3 | Before | After |
|---|---|---|
| Cold s | 44.82 | 44.72 |
| Cold MB | 4,294 | 4,212 |
| Body edit s | 11.11 | 10.73 |
| Body edit MB | 2,574 | 1,598 |

A cold release build is no faster: the early runtime units were measured and
help `--dev`. Timings were not measured on Linux. On Linux arm64, `swift test`,
`check-shared-cache.py` and `check-incremental-reachability.py` were run.

### Checks at the end

Every gate of the `AGENTS.md` table passed, and `check-opt-levels.sh` failed only
in its `spring` suite: 5 failures, the same at every level, the same with the
compiler from before this phase, and listed in `known-gaps.md`.
`check-spring-reflection.sh` still crashes with the recorded stack overflow. On
Linux one watch test failed once while another build loaded the machine; the
whole suite then passed twice.
