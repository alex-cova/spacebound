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

## Inline allocation (`--inline-alloc`, experimental, off by default)

### Where the time went

Samples of `AllocLoop` on macOS arm64, as shares of the samples that are not waits:

| | escape16 before | escape16 after | escape24 before | escape24 after |
|---|---|---|---|---|
| `spacebound_alloc` | 40% | 1% | 29% | 0% |
| `_tlv_get_addr` (finding the thread's cache) | 17% | 1% | 12% | 1% |
| the loop, with the inline path | 16% | 62% | 12% | 29% |
| array store check | 17% | 24% | 11% | 21% |
| constructor | inlined | inlined | 15% | 21% |
| collector | 10% | 13% | 21% | 27% |

Each allocation made a call, then a second one through the TLS descriptor of `sb_gc_own_cache`, read the heap limit, looked the size class up in a table and read the alarm flag of the collector.

### What the option does

For a `new` of at most 256 bytes, compiled code bumps the thread's run of that size class and stores the class pointer. It reaches the runs through `spacebound_tls_block`, which methods already address. The runtime stays the slow path: a used-up run, which is where collections and `OutOfMemoryError` come from, and every allocation under `SPACEBOUND_MAX_HEAP` or `SPACEBOUND_GC_STRESS` or on a thread the collector doesn't know. Zeroing, alignment, cell sizes, the publication fence and the collector are unchanged. Compatibility, checked in both directions:

- **Older compiled code with this runtime** (a `--lib` or a pack built before): the TLS block grew at its end and no function changed, so it still fits. `runtimeABIVersion` stays 27, and such libraries need no rebuild.
- **Code with the option and an older runtime** (`PACKAGE_RESOURCE_BUNDLE_PATH` can name one): appending a field is not enough here. Such a program linked and read beyond its TLS block. The slow path is now `spacebound_alloc_inline_v1`, which only a runtime with this layout defines, so the link fails. A change of the layout needs a new name.
- **Caches:** the option is part of the codegen and build record keys, and a runtime object is keyed on its source and everything it includes.

Not covered: arrays, boxes, strings, lambdas, runtime allocations, classes with finalizers, Thread subclasses, and `new` inside a method holding a builder's lock. It has no effect at `-O0` or with `--dev`.

### Results

`scripts/bench-runtime.py` and `scripts/bench-boot.py`, JDK 27.0.1 on an Apple M5 Max, macOS 27.3, medians of runs alternating between the variants. "Baseline" is the compiler before this change.

| | Baseline | Option off | Option on | HotSpot |
|---|---|---|---|---|
| AllocLoop escape16, ns per allocation | 4.26 | 4.07 | 2.90 | 2.29 |
| AllocLoop escape24, ns per allocation | 4.79 | 4.77 | 3.41 | 2.25 |
| LiveSet, ns per garbage allocation | 8.01 | 8.00 | 6.58 | 4.73 |
| Spring Boot startup, ms | 81 | 82 | 81 | 684 |
| Spring Boot GET, requests/s | 49,864 | 50,321 | 50,300 | 94,294 |
| Spring Boot POST, requests/s | 37,906 | 38,074 | 38,216 | 90,501 |
| Spring Boot POST, server CPU s per 60,000 | 7.35 | 7.33 | 7.24 | 1.81 |
| Spring Boot binary, bytes | 111,913,112 | 111,913,104 | 113,234,288 | |
| Spring Boot release build, s (one build) | 41.0 | 41.9 | 44.0 | |

The other programs of `bench-runtime.py` did not change, boxing among them. Collections and allocated bytes are the same with and without the option.

### Recommendation

Keep it as an option and don't turn it on by default. It takes about 30% off small allocations in loops, but the Spring Boot program shows no difference beyond noise, and its binary grows by 1.2%. Reconsider after boxing and array work, or limit it to loops once there are profiles. The next costs in these loops are the array store check and the constructor.

## Where the Spring Boot program spends its time

`sample` for 8 s under `POST /orders` with 10 connections, `--release` without `--inline-alloc`, symbols kept, JDK 27.0.1, macOS arm64. Shares of the samples of running threads, counting only functions with 5 or more:

| | |
|---|---|
| compiled Java | 22% |
| collector and zeroing | 21% |
| locks and monitors, not counting waits | 13% |
| `_tlv_get_addr` (thread-local lookups) | 11% |
| socket writes | 8% |
| other runtime C, allocation, strings and reflection, the rest | 26% |

Besides those 8,319 samples there were 4,638 of threads blocked on a mutex. Most of them took it in `sb_gc_enter_safe` or `sb_gc_leave_safe`, around `read`, `write`, `kqueue` and park, and about a tenth in `spacebound_gc_poll`, stopping for a collection. Both functions lock the one `sb_gc_world_mu` and broadcast its condition variable, for every blocking call of every thread.

This says where the native program waits and works, not why it uses more CPU than HotSpot, and no change to the lock has been measured.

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
