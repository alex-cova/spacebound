# Runtime optimization: what exists

An audit of the source at `a02ef79` for the ThinLTO, devirtualization and escape analysis roadmap. Much of what it proposes is already there.

## Present and missing

| Roadmap item | Status | Where |
|---|---|---|
| Class devirtualization | Present. A module records the facts it relied on | `OverrideIndex`, `onlyTarget` in [`Dispatch.swift`](../Sources/Codegen/Dispatch.swift); `Fact.overridden` |
| Interface devirtualization | Missing: `onlyTarget` rejects every interface | same |
| Escape analysis across methods | Present, except in `--dev` and with `--coverage` or `--lib` | [`StackObjects.swift`](../Sources/Codegen/StackObjects.swift) |
| Scalar replacement | LLVM does it once an object is in the frame and its callees are inlined | |
| Stack allocation | Present: 256 bytes per object, 1 KiB per frame; no arrays, strings, boxes or lambdas | `StackObjects.swift` |
| Method summaries | Computed, only for logging | [`Summary.swift`](../Sources/Optimizer/Summary.swift) |
| Cross-class inlining | Present at `-O2` for methods of at most 35 bytecode bytes that call nothing and name no symbol | [`Inlining.swift`](../Sources/Codegen/Inlining.swift), [`java-ir.md`](java-ir.md) |
| ThinLTO, PGO | Missing | [`sb_llvm.cpp`](../Sources/CLLVMBridge/sb_llvm.cpp) |

What constrains further inlining:

- Every method that calls something is `noinline`, because a stack trace is the return addresses of real frames ([`LineTables.swift`](../Sources/Codegen/LineTables.swift)). LTO does not change that.
- [`LineTableFiller`](../Sources/Driver/LineTableFiller.swift) patches each object after LLVM writes it. LTO inside the linker would skip that, so only LLVM's `lto::LTO` in this process is possible.
- Apple's linker has LLVM 21 for LTO; Spacebound writes LLVM 22.

The collector ([`garbage-collection.md`](garbage-collection.md)) marks and sweeps, with two generations, and scans stacks conservatively. Objects in a frame therefore need no root maps, but nothing in the heap may refer to them.

## Counting what is not optimized

`SPACEBOUND_OPT_COUNTERS=1` adds `optimization_counters` to `--stats-json`. It changes no code. It counts the modules that the build generates, so use it with `--no-cache`.

- `allocation_sites_in_heap`: sites by the first reason that keeps their objects in the heap. Boxes made by `valueOf` are allocated in the runtime and are not sites.
- `call_sites`: calls by how they reach their method.
- `dispatch_sites_by_receivers`: calls through a table by the number of classes with objects that can be the receiver. Lambdas, proxies and objects of the runtime have no class file and are not counted.

## Measurements

All on 2027-01-01: macOS 27.3 on an Apple M5 Max (18 cores), JDK and HotSpot 27.0.1, LLVM 22.1.8, compiler at `a02ef79`. The machine was not otherwise idle (load average 5 to 8), so small differences mean nothing.

### Run time against HotSpot

`scripts/bench-runtime.py`, `--release`, median of 7 runs.

| Program | Measure | Spacebound | HotSpot |
|---|---|---|---|
| Calls | static, other class (ns) | 0.23 | 0.27 |
| Calls | virtual, one receiver at the site (ns) | 0.69 | 0.26 |
| Calls | interface, one receiver at the site (ns) | 0.92 | 0.25 |
| Calls | virtual / interface, two receivers (ns) | 0.71 / 0.94 | 0.50 / 0.50 |
| AllocLoop | escaping 16 B / 24 B object (ns) | 4.17 / 4.75 | 2.31 / 2.30 |
| AllocLoop | local object (ns) | 0.33 | 0.32 |
| LiveSet | garbage allocation (ns) / peak RSS (MB) | 8.0 / 233 | 4.8 / 1210 |
| BenchBoxing | wall (s) / allocated (MB) | 0.206 / 917 | 0.032 / - |
| BenchRecords | wall (s) / allocated (MB) | 0.168 / 0 | 0.033 / - |
| BenchIterators | wall (s) / allocated (MB) | 0.174 / 0 | 0.066 / - |

- The wall times of the `Bench*` programs include the JVM's start, and HotSpot is still ahead.
- `BenchRecords` allocates nothing now. The 1.4 GB in [`java-ir.md`](java-ir.md) is out of date.
- In the escaping allocation loops, collection is 4% to 7% of the run (17 of 420 ms, 34 of 490 ms). The rest is the calls around each object.
- Both receivers of `Calls` exist in the whole program, so a guard for an interface with one implementing class would not apply to it.

### What the program does not optimize

| | LangCore | Spring Boot |
|---|---|---|
| Allocation sites in frames | 548 | 2,824 |
| Sites in the heap: arrays | 4,060 | 15,663 |
| thrown | 2,686 | 11,706 |
| escaping in a callee, direct or virtual | 893 | 7,757 |
| unsupported type | 1,492 | 4,676 |
| returned | 881 | 5,579 |
| stored in a field | 487 | 4,850 |
| finalizer (likely enum constants: `Enum` has an empty `finalize`) | 455 | 3,100 |
| stored in a static or array | 618 | 3,219 |
| more than 63 origins in a method | 615 | 1,827 |
| Direct and devirtualized calls | 30,118 | 199,618 |
| Table and interface calls | 8,339 | 73,753 |
| with one receiver class | 1,139 | 8,137 |
| of those, with a body that can be inlined | 141 | 1,228 |
| several classes, one method | 886 | 5,425 |
| of those, with a body that can be inlined | 338 | 2,523 |

These are counts of sites, not of how often they run. A release build of the Boot program takes 43 s, peaks at 5.2 GB and gives a binary of 112 MB.

## Guarded devirtualization: deferred

Not rejected. A guard is not limited to one receiver class: a call site can test for one or a few likely classes, or for one method in the receiver's table, call those directly, and keep today's dispatch as the fallback, which stays correct for every other receiver, including lambdas, proxies and classes the guess missed.

The counts below cannot say what that is worth. One receiver class with an inlinable body covers 1,228 of 73,753 table and interface sites in the Boot program (1.7%), but a count of sites says nothing about how often each one runs, and a guess among several classes is not counted at all.

Revisit it when profiles are available (PGO): they say which sites are hot and which receivers they see.

## ThinLTO: rejected for now

An experiment outside the product: the IR of a `--release` build (`--emit-ir`), compiled and linked again with LLVM 22 and `lld`, three ways. `plain` makes the same objects as today, `thin` uses ThinLTO for the Java modules, and `thin-rt` for the C runtime as well. The driver's link command and runtime objects were taken with a wrapper given to `--clang`.

| | plain | thin | thin-rt |
|---|---|---|---|
| Boot: link (s) / linker peak (GB) | 1.2 / 1.2 | 25.1 / 2.9 | 46.5 / 3.1 |
| Boot: binary (MB) | 111.8 | 114.2 | 113.3 |
| Boot: functions inlined at link time | 0 | 26,949 | 74,271 |
| LangCore: link (s) / run (ms) | 0.3 / 8.1 | 4.6 / 8.3 | 8.0 / 8.2 |
| `Calls`, interface with one receiver (ns) | 0.85 | 0.70 | 0.70 |
| `AllocLoop`, escaping 16 B / 24 B (ns) | 4.22 / 4.86 | 4.75 / 4.71 | 3.73 / 4.65 |

`Calls` static and virtual cases, `StringOps`, and the boxing, record and iterator programs changed by less than their noise or less than 10%. LangCore's run is mostly start, so it shows little either way.

Decision: no `--lto=thin` prototype. The measured gains are small, the link of the Boot program takes 20 times as long, and a product would also have to rebuild the line tables.

Not measured: the run time of the Boot program. The relinked binaries have no line tables, which `LineTableFiller` writes into each object, so a caller-sensitive method finds no caller and the program does not start. `spacebound_alloc` was not inlined in `thin-rt`, so the table says nothing about an inline allocation path.

Worth another look if methods that call something can be inlined: today their `noinline` limits what LTO can do.
