# 05 — Parallelism and scalability audit

Host: Apple M5 Max, 18 cores reported by `hw.ncpu` (6 performance-level-0 and 12 performance-level-1 cores per `hw.perflevel*.physicalcpu`), 64 GiB. Workload `classes` with `--no-cache`, default profile. Raw rows: `benchmarks/results/runs.jsonl` (`extra: ["-j", …]`).

## 1. Scaling

| `-j` | 1,000 classes wall | CPU (user + sys) | 10,000 classes wall | CPU (user / sys) | Speedup (10k) |
|---:|---:|---:|---:|---|---:|
| 1 | 10.91 s | 12.6 s | 86.70 s | 104.7 s (77.6 / 27.1) | 1.00 |
| 2 | 6.34 s | 12.9 s | 49.84 s | 111.6 s (81.4 / 30.2) | 1.74 |
| 4 | 3.89 s | 13.9 s | 30.46 s | 119.9 s (85.9 / 34.1) | 2.85 |
| 8 | 2.74 s | 16.3 s | 19.99 s | 138.6 s (93.9 / 44.7) | 4.34 |
| 12 | — | — | 17.81 s | 152.1 s (98.5 / 53.6) | 4.87 |
| 18 (default) | 2.22 s | 19.8 s | 16.42 s | 167.7 s (102.0 / 65.7) | 5.28 |

- Speedup at 18 jobs is 5.3×. The Karp–Flatt serial fraction stays between 12% and 15% at 2–18 jobs.
- The phases that are serial by design (toolchain probe, load and parse, reachability, layout, link) take about 3.5 s of the 86.7 s single-job build (4%). The rest of the inefficiency is the parallel work getting more expensive as it widens: total CPU rises 60% from `-j 1` to `-j 18`, system time 2.4× (27 → 66 s). Most system time is process creation and teardown for one `cc1` per module (10,286 at 10k classes) plus page faults of those processes; 12 of the 18 workers also run on the slower core cluster, which inflates user time.
- Wall-clock gains flatten above 8 jobs (20.0 → 16.4 s for 10 more jobs).

## 2. What runs in parallel

| Stage | Parallel | Notes |
|---|---|---|
| toolchain probe, fingerprints, class-directory parsing, JDK admission | no | 0.4–1.3 s at 10k classes |
| reachability (with lazy JAR loading and parsing under one lock) | no | 1.5–2.2 s at 10k; 13 s on Spring Boot |
| verification (`analyzeMethod`) | yes, `parallelMap` | 0.6 s wall |
| stack-allocation uses | yes; fixed point serial | 0.26 s |
| module-index setup | no | 0.5–0.6 s |
| module generation | yes, `parallelMap` over modules | 4.4 s at 18 jobs, 26.8 s at 1 job |
| Clang | yes, `jobs` persistent workers, one driver per batch of 16–64 modules, one `cc1` process per module | 11.1 s span at 18 jobs, overlapping module generation by 4.3 s |
| line-table fill + cache store | yes, ≤ 2 finalize threads | |
| link | one ld64 process (internally multithreaded) | 0.37–0.5 s |

## 3. Serial bottlenecks and contention

- **Reachability is the largest serial stage** on framework programs: 13.06 s of the 34.9 s Spring Boot cold build and 9.3 s of a 17.8 s one-method edit ([08](08_INCREMENTAL_COMPILATION_AUDIT.md)). It cannot be split as written because one `ReachabilitySession` owns all mutable state (`Reachability.swift:139`) and lazy class loading happens inside it.
- **One lock for all lazy class reads.** `LazyClassCatalog.load` holds its `NSLock` around the JAR read (`LazyClassCatalog.swift:63`); `JarReader` is documented as not thread-safe. Parsing happens outside the lock, but since reachability is serial this lock does not limit anything today; it would if loading were parallelized.
- **One condition variable for the backend.** `BackendExecutor` uses one `NSCondition` for queues, statistics and wake-ups (`BackendExecutor.swift:70`). With 18 workers and ≈ 200 batches this is not a measured bottleneck (`_pthread_mutex_firstfit_lock_slow`: 4 samples).
- **Oversubscription during the pipeline.** Module generation runs `jobs` Swift threads while the backend runs up to `jobs` Clang processes, plus 2 finalize threads, on the same cores (`Build.swift:1546` and `1569`). The pipeline is enabled at ≥ 1,024 modules.
- **No false sharing or lock-contention hot spot** appeared in the profile; `__psynch_mutexwait` (2,423 samples) is mostly finalize and worker threads waiting.
- **Unbounded `-j`.** `BackendExecutor.start` creates `width` threads with 16 MiB stacks regardless of the amount of work (`BackendExecutor.swift:118–136`); `-j 5000` was accepted (`evidence/security-diagnostics/cases/raw/jobs-limit.log`). See SEC-007 in [11](11_SECURITY_AND_ROBUSTNESS.md).

## 4. Determinism under parallelism

Module order is sorted (`moduleNames` sorted, `parallelMap` returns results in input order, `Build.swift:1556`), backend failures are reported in submission order, and objects are linked in module order. Two concurrent builds sharing one cache produced identical program output in three rounds (`evidence/security-diagnostics/cases/raw/concurrency.log`). Executables are not bit-identical across builds, which is an ld64/code-signature matter rather than a parallelism one (SEC-013).

## 5. Memory per worker

Peak tree RSS rises with parallelism because each `cc1` holds its module: up to 36 Clang processes and 720 MB of Clang RSS at `-j 18` on the 10,000-class build, on top of a 1.0 GB compiler process ([04](04_SWIFT_PERFORMANCE_AUDIT.md)). At 50,000 classes the compiler process alone reached 5.2–5.8 GB.

## 6. Recommended concurrency architecture

1. **Keep threads and the work-index `parallelMap`.** They are simple and adequate. Swift concurrency would add task overhead and no throughput.
2. **Bound `-j`** to a small multiple of the core count, and size the backend pool from the number of batches actually produced.
3. **Separate budgets for Swift codegen and Clang** during the pipeline (for example `codegen = cores/3`, `clang = cores`), measured; or give Clang priority by starting generation of the largest modules first.
4. **Reduce process count before adding threads.** At 18 jobs a third of all CPU is system time. Fewer `cc1` processes (larger merged modules for cold builds, or a long-lived compile server) is worth more than more workers ([03](03_COMPILATION_SPEED_AUDIT.md), PERF-001).
5. **Parallelize reachability last.** A sharded worklist over immutable class data is possible but complex; incremental reachability (keeping the previous closure) removes more serial time on edits than parallel discovery would on cold builds.

## 7. Realistic limits

With the serial phases at ≈ 3.5 s for 10,000 classes and the parallel work at ≈ 100 CPU-seconds, Amdahl's bound on this host is about 3.5 + 100/12 ≈ 12 s when the slower cores are counted as half a core each; the measured 16.4 s is within 40% of that. Further wall-clock gains on cold builds have to come from less work (smaller IR, fewer processes), not more parallelism.
