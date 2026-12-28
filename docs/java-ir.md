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

`--java-ir` compiles methods through `Sources/Optimizer`. The IR has SSA values and phis, branches and switches, and a `JavaOperation` for calls, field and array access, allocation, type checks, monitors, throws, division, floating point and constant pool objects. Each operation says whether its receiver still needs a null check, whether a class may need initializing, and which handlers its exceptions reach.

`Sources/Codegen/JavaIRLowering.swift` turns it into LLVM. Every `JavaOperation` goes through the direct emitter, so hooks, checks, exceptions and stack traces are the same on both paths. Only the null check flag changes what is emitted; the class init flag records what the operation may do, and the emitter still decides.

A method stays with the direct emitter if it makes a `new String` (the constructor rewrites the emitter's locals), or if the emitter replaces parts of it (some JDK class initializers and reference queue methods). `methods_via_java_ir` in `--stats-json` counts the methods of the modules that a build generated, and `SPACEBOUND_JAVA_IR_LOG=1` prints why each other method was left out.

`scripts/check-java-ir.sh` compares `fixtures/javair` with the JVM at `-O0` and `-O2`.

## With `--java-ir`

The same benchmarks. Step 1 optimizes nothing, so no gain is expected.

```
program	level	build_s	binary_bytes	run_s	allocated_kb
BenchBoxing	0	1.18	268728	1.193	939264
BenchBoxing	2	4.26	235528	0.241	939304
BenchBuilders	0	1.12	268728	0.522	234997
BenchBuilders	2	4.27	235528	0.206	235000
BenchCalls	0	1.09	268744	1.018	8
BenchCalls	2	4.40	235544	0.414	8
BenchIterators	0	1.14	500456	1.497	62594
BenchIterators	2	4.45	450696	0.764	62594
BenchRecords	0	1.11	268808	1.851	1408896
BenchRecords	2	4.57	235592	0.795	1408871
```
