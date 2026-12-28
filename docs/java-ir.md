# Java-aware optimization IR

## Baseline (before the IR)

`python3 scripts/bench-optimizer.py --jdk <JDK 21>` with a release compiler, on macOS arm64. Run time is the median of 7 runs; build time is one `--no-cache` build.

```
program	level	build_s	binary_bytes	run_s	allocated_kb
BenchBoxing	0	1.13	268728	1.179	939264
BenchBoxing	2	4.22	235528	0.237	939304
BenchBuilders	0	1.11	268728	0.514	234997
BenchBuilders	2	4.21	235528	0.206	235000
BenchCalls	0	1.13	268744	1.332	8
BenchCalls	2	4.22	235544	0.409	8
BenchIterators	0	1.18	500456	1.463	62594
BenchIterators	2	4.20	450696	0.760	62594
BenchRecords	0	1.05	268808	1.786	1408904
BenchRecords	2	4.23	235592	0.765	1408871
```

## What the IR covers

`--java-ir` compiles a method through `Sources/Optimizer` when it is a leaf: no calls, field or array access, allocation, division, floating point, loops, exception handlers or `synchronized`. Everything else goes to the direct emitter. Such a method needs no stack check, collector poll or trace tables, so the flag doesn't change what a program does. `methods_via_java_ir` in `--stats-json` counts the methods of the modules that a build generated.

The benchmarks above spend their time in loops and calls, so the baseline is not yet something this can change.

`scripts/check-java-ir.sh` compares `fixtures/javair` with the JVM at `-O0` and `-O2`.
