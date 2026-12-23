# 05 — Performance baseline

Measured on this host only (Apple M5 Max, 18 CPUs, 64 GiB). No superiority claim beyond these numbers. GraalVM `native-image` is not installed: comparison **UNKNOWN**.

Evidence: `evidence/05-performance/`, compiler build timings in `evidence/01-build/`.

## Compiler build of Spacebound itself

| Step | Wall |
|---|---|
| Cold `swift build` after `swift package clean` | 8.52 s |
| Warm debug | 0.84 s |
| Cold `swift build -c release` | 27.05 s |
| Warm release | 0.82 s |

## `spacebound build` (release binary)

| Workload | Wall (`time -l`) | Peak RSS | stats `seconds.total` |
|---|---|---|---|
| phase4 `Ops` `--no-default-jdk` `-j1` cold cache | 0.70 s | 54.4 MB | 0.693 s |
| same, warm cache | 0.36 s | 42.2 MB | 0.355 s |
| phase4 default jobs, no cache | 0.56 s | 54.3 MB | — |
| `features.jar` `--no-default-jdk` | 0.83 s | 54.3 MB | 0.826 s |
| `features.jar` default admit JDK 21 | failed exit 1 | 61.6 MB | — |
| Hello default admit JDK 21 | 0.68 s | 62.0 MB | 0.672 s |

Phase4 cold stats: load 0.269 s, codegen 0.141 s, clang 0.213 s, link 0.070 s. Warm cache: clang 0.010 s, link still ~0.073 s. Load stays ~0.27 s.

`-j1` vs default jobs on this tiny phase4 input: 0.70 s vs 0.56 s.

`methods_analyzed` was 0 in every stats file inspected.

## Runtime startup / wall (process lifetime)

20 Hello runs, stdout discarded:

| | median | min | max |
|---|---|---|---|
| native Hello | 1.99 ms | 1.81 ms | 2.54 ms |
| `java -cp … Hello` JDK 21 | 21.92 ms | 20.67 ms | 24.90 ms |

10 features runs:

| | median | notes |
|---|---|---|
| native `feature.Main` | 3.52 ms | first sample 199 ms outlier |
| `java -jar features.jar` | 94.58 ms | |

These are startup-dominated microbenchmarks, not application throughput.

## Size and RSS

| Binary | Size | Peak RSS (`time -l`) |
|---|---|---|
| Hello native | 146,632 B | 1,769,472 |
| Hello JVM | — | 41,435,136 |
| features native | 445,376 B | 2,162,688 |
| features JVM | jar 59,301 B | 55,181,312 |
| phase4 Ops native | 164,320 B | — |

Native RSS is lower on these tiny programs. AllocDrop showed the opposite once allocation volume grows and nothing is freed (native ~554 MB vs JVM ~110 MB).

## Methodology limits

- Single host, single day.
- No CPU pinning.
- features native first-run outlier included in mean, not median.
- Default-admit larger programs often fail to link, so no admitted-collections runtime baseline.
