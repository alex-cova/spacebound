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
