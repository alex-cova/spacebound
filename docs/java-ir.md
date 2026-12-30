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

A build at `-O2` (so `--release` too) compiles methods through `Sources/Optimizer`; `--java-ir` turns that on at `-O0` as well, and `--no-java-ir` turns it off. The choice is part of the build fingerprint and of each module's cache key. The IR has SSA values and phis, branches and switches, and a `JavaOperation` for calls, field and array access, allocation, type checks, monitors, throws, division, floating point and constant pool objects. Each operation says whether its receiver still needs a null check, whether a class may need initializing, and which handlers its exceptions reach.

`Sources/Codegen/JavaIRLowering.swift` turns it into LLVM. Every `JavaOperation` goes through the direct emitter, so hooks, checks, exceptions and stack traces are the same on both paths. The class init flag records what the operation may do; the emitter decides.

A method stays with the direct emitter if it makes a `new String` (the constructor rewrites the emitter's locals), or if the emitter replaces parts of it (some JDK class initializers and reference queue methods). A method whose lowering fails goes to the direct emitter too, from the start, and `java_ir_fallbacks` in `--stats-json` counts those. `methods_via_java_ir` counts the methods of the modules that a build generated through the IR, and `SPACEBOUND_JAVA_IR_LOG=1` prints why each other method was left out.

`scripts/check-java-ir.sh` compares `fixtures/javair` with the JVM at `-O0` and `-O2`, checks that methods went through the IR, and that `-O2` uses it without a flag and not with `--no-java-ir`. `scripts/ci.sh` runs it.

## Cleanup

Before lowering, `optimize` folds integer constants, turns decided branches and switches into jumps, and drops the blocks, phis and arithmetic that nothing then needs. Floating point isn't folded.

The lowering leaves out a null check or class initialization that was already done on every path to it. It counts only what the emitter proved: a null check that it wrote, an `ifnull` or `ifnonnull` branch, and the class guards of `getstatic`, `putstatic`, `invokestatic` and `new`. A call into a runtime hook proves nothing by itself.

## Loop polls

A thread stops for a collection at a poll (a volatile load of `spacebound_gc_stop`) or at the entry check of a method that calls something (the collection raises the stack limit that it compares with). The direct emitter polls at every backward branch. The IR lowering polls less (`LoopPolls` in `JavaIRLowering.swift`, loops from `Sources/Optimizer/Loops.swift`):

- Natural loops come from the dominators: an edge to a block that dominates its source goes back to a loop header.
- An innermost loop with one latch whose header tests a phi `i < bound` (in either spelling, ints or longs), with `i` stepping up by a positive constant from the latch and `bound` invariant, with no call, allocation, monitor, throw or runtime query in it and no handler in it, is strip-mined like HotSpot's `LoopStripMiningIter`. On entry, and after each strip, the limit becomes `min(bound, i + 1000 * step)`, computed without overflow; the inner loop runs to it with no poll, and the header polls once when it reaches the limit and the bound is further. A step above 1 needs a constant bound that `i` can't step past, so a counter that wraps around (as the JVM does) is left alone; so is `i <= n`. A loop to the length of an array (`i < a.length`) keeps its poll: LLVM folds that test and the index check of `a[i]` into one, and a strip limit adds a test back, which measured 9-19% slower (`bench/rt009.sh`).
- A loop latch poll is dropped when every cycle through it runs a block that calls, without a handler before the call, a method that the inlining pass found to start with an entry check (`CodegenContext.entryChecked`: methods of at most 35 bytes of bytecode that call something). That needs `-O2`. The module then depends on that method in its cache key, as on an inlined body.

`SPACEBOUND_JAVA_IR_LOG=1` prints `polls: N strip-mined, M dropped` for each method where either happened. `SPACEBOUND_STRIP_LENGTH` sets the strip length for measurements and tests; it is not part of any cache key, so use it with `--no-cache`. `fixtures/javair/src/LoopEdges.java` and `SpinStop.java` in `check-java-ir.sh` cover the edge cases and collections while threads spin in such loops.

## Summaries

`summarize` says for each method the IR covers which parameters may escape, be returned or be locked, and whether it may throw, write to the heap, allocate or run code that isn't known. It works on the call graph until nothing changes, so recursion settles.

A call counts as known only where the direct emitter makes a plain call of one compiled method: the emitter records those, so its runtime hooks need no second list. Virtual calls with more than one target, interface calls, hooks, `invokedynamic`, libraries, methods left to the direct emitter and anything that may run a class initializer are unknown. `Object.<init>` does nothing.

Escaping is shallow: it is about the object passed, not what it refers to. Volatile reads are not counted as effects.

Nothing is optimized with summaries yet. A build makes them only with `SPACEBOUND_JAVA_IR_LOG=1`, which prints one line per method and puts them in `java_ir_summaries` of `--stats-json`. Each method is lowered once more to hear the emitter, which took 0.8 s for 659 methods in a debug build of the compiler. `scripts/check-java-ir.sh` compares the summaries of `fixtures/javair/src/Summaries.java` with `fixtures/javair/summaries.txt`.

## With `--java-ir`

The same benchmarks, after the cleanup. Run times and binary sizes are as they were after Step 1: the cleanup makes no measurable difference on these.

```
program	level	build_s	binary_bytes	run_s	allocated_kb
BenchBoxing	0	1.09	268728	1.206	939264
BenchBoxing	2	4.32	235528	0.241	939304
BenchBuilders	0	1.08	268728	0.528	234997
BenchBuilders	2	4.31	235528	0.208	235000
BenchCalls	0	1.15	268744	1.030	8
BenchCalls	2	4.29	235544	0.412	8
BenchIterators	0	1.21	500456	1.489	62594
BenchIterators	2	4.33	450696	0.762	62594
BenchRecords	0	1.15	268808	1.834	1408896
BenchRecords	2	4.29	235592	0.776	1408870
```

## Cross-class inlining

At `-O2` with the IR, a small method is also given to the modules of other classes that call it directly, as an `available_externally` body that LLVM inlines. LLVM already inlines within a class. The calls are those that the emitter makes to one compiled method: static, private and never overridden.

A method qualifies if its bytecode is at most 35 bytes long and its compiled code calls nothing and names no symbol. Such a method is in no stack trace: it can't throw, has no stack check, asks nothing about its caller and takes no monitor. Checks on the receiver and class initialization stay at the call. This leaves out every method with a check that can fail, an allocation, a call, a static field or a literal; inlining those needs line information for inlined frames. It needs no `--lib`.

The inlining works on the LLVM code, not on the IR, so the IR doesn't see into an inlined method.

A module records the body, or the lack of one, of every method of another class that it calls, so editing an inlined method rebuilds its callers. The body-edit check of `check-phase8.sh` therefore expects the edited class and, at `-O2`, the two classes that inlined its method to be generated again. When the edit is undone, the objects all come from the cache, but those two modules are generated again first: the module index keeps one record per module source and signature, and the body edit replaced theirs with one that depends on the edited body. `cross_class_inlines` in `--stats-json` counts the bodies that modules were given.

```
program	level	build_s	binary_bytes	run_s	allocated_kb
BenchBoxing	2	4.27	235528	0.239	939276
BenchBuilders	2	4.28	235528	0.206	235000
BenchCalls	2	4.30	235544	0.075	8
BenchIterators	2	4.39	450696	0.763	62594
BenchRecords	2	4.21	235592	0.411	1408870
```

BenchCalls goes from 0.41 s to 0.075 s and BenchRecords from 0.78 s to 0.41 s. The others don't change.
