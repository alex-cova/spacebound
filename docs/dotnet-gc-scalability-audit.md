# Spacebound and .NET: GC and scalability audit

Spacebound at `5eae956`. .NET is `dotnet/runtime` tag `v11.0.1`, commit `ee358105ac01d75539f3b08a5afd8230664af4ff`, read only. Measured on macOS 27.3, Apple M5 Max (18 cores, 64 GB), JDK 27.0.1, with HotSpot 27 as the Java reference. No production code changed.

**About the premise.** Spacebound's collector is not derived from the .NET one: I found no reference to .NET or CoreCLR in the runtime sources, `docs/garbage-collection.md` or the commit messages I searched. It is a mark-sweep collector with sticky-mark-bit generations, conservative stacks and optional moving. .NET is used here as a reference design. A "missing" mechanism was never there.

## Summary

Spring Boot POST throughput falls from about 38,000 requests/s at 10 connections to 17,000 at 256. The causes, in the order to fix them:

1. **Threads claim the allocation budget and do not use it.** At 256 connections, 94% of each 32 MB budget is claimed and never holds an object, so there are 3.7 times as many collections for the same work.
2. **A contended monitor blocks at once.** Tomcat's `SynchronizedStack` becomes a convoy at 128 connections and beyond.
3. **Blocking calls take the world lock** (already fixed behind `SPACEBOUND_GC_FAST_SAFE`, off by default).

With a spin before blocking, a budget raised through `SPACEBOUND_GC_PERCENT=800`, and `SPACEBOUND_GC_FAST_SAFE=1`, throughput no longer falls from 32 to 256 connections:

| POST requests/s | 10 | 32 | 128 | 256 |
|---|---|---|---|---|
| Now | 38,335 | 33,117 | 19,660 | 17,279 |
| All three | 48,696 | 65,818 | 68,192 | 67,658 |
| HotSpot 27 | 94,926 | 101,251 | 101,011 | 93,726 |

The spin is a throwaway edit, not a proposed patch, and the larger budget costs memory: peak RSS at 256 connections goes from 260 MB to 673 MB (HotSpot: 850 MB).

## Capability matrix

| # | Area | .NET | Spacebound | Verdict |
|---|---|---|---|---|
| 1 | Thread-local bump allocation | One context per thread, any size | One run per thread **per size class and kind** (64 × 5) | Partial |
| 2 | Refill | Per-heap lock; quantum shrinks as threads grow | One global lock; quantum 8–64 KB however many threads | Partial |
| 3 | Cooperative and preemptive states | Store a frame, load a flag | World lock; or two atomic updates of a shared counter behind a switch | Partial |
| 4 | Polls and suspension | Polls and return-address hijacking | Polls in loops; stack-limit test in methods | Implemented |
| 5 | Global active-thread counter | None: the suspender reads each thread | `sb_gc_running` | Different |
| 6 | ARM64 ordering | Process-wide barrier by the suspender | Sequentially consistent operations by each thread | Different |
| 7 | Shared allocator locks | `more_space_lock` per heap | `sb_gc_heap_mu` | Partial |
| 8 | Multiple heaps, balancing | Server GC, heap count adapts | One heap | Missing |
| 9 | Write barrier and cards | Filters by generation; parallel card marking | Marks any clean card; one thread scans | Partial |
| 10 | Parallel and background collection | Persistent GC threads; concurrent gen2 | Threads created inside each pause; no concurrent marking | Partial / Missing |
| 11 | Generational budgets | Per generation, tuned from survival | `max(32 MB, 50% of live)`, charged when claimed | Partial |
| 12 | Adaptive heap management | DATAS, on by default in the config | Returns free chunks after full collections | Missing |

## Method

All load is `ab -k` POSTing to `/orders` of `fixtures/boot`, client on the same machine, 30,000 warmup requests, then 60,000 measured. The build is `--release --reflection=app --missing-classes=runtime`.

- **Causes are tested, not only observed.** A bottleneck is *confirmed* when a profile shows its cost and changing it moves throughput.
- **Existing switches:** `SPACEBOUND_GC`, `SPACEBOUND_GC_PERCENT`, `SPACEBOUND_GC_THREADS`, `SPACEBOUND_GC_FAST_SAFE`, `SPACEBOUND_GC_LOG`, `--inline-alloc`, `SERVER_TOMCAT_THREADS_MAX`.
- **Throwaway runtime copies**, never committed: one with a 4,000-iteration spin in `spacebound_monitor_enter`, one with 1 KB quanta, two with counters.
- **Profiles:** `sample` on a binary that keeps local symbols; context switches from `top`. `xctrace` System Trace recorded but did not finish saving its 2.3 GB, so it is not used, and cache behaviour was **not measured**.
- Load average was 3 to 11 during the runs, much of it the benchmark. Medians of 5 alternating rounds unless said; ranges matter and are given where they change a conclusion.

These runs warm HotSpot less than the earlier benchmark (`scripts/bench-boot.py`), which measured it at 122,000–135,000.

## Evidence

### Collection off

| POST requests/s | 10 | 32 | 128 | 256 |
|---|---|---|---|---|
| Now | 38,302 | 34,170 | 19,544 | 17,148 |
| `SPACEBOUND_GC=0` | 56,724 | 56,980 | 48,632 | 54,032 |

(3 rounds.) A later 5-round set measured `SPACEBOUND_GC=0` at 35,495 [34,080–37,813] and 33,889 [33,220–54,267] for 128 and 256: **bimodal**, because the monitor convoy below does not depend on the collector.

### Pause time

`SPACEBOUND_GC_LOG=1`, one run each, 60,000 requests:

| Connections | Threads | Collections | In pauses | Elapsed | Share |
|---|---|---|---|---|---|
| 10 | 22 | 47 | 0.51 s | 1.58 s | 32% |
| 32 | 45 | 66 | 0.67 s | 1.76 s | 38% |
| 128 | 140 | 127 | 1.37 s | 3.24 s | 42% |
| 256 | 210 | 131 | 1.92 s | 3.27 s | 59% |

At 10 and 32, elapsed time less pauses is about what `SPACEBOUND_GC=0` takes. At 128 and 256 it is not: something else grows too.

### Unused claims

Counted at each collection (90,000 requests, medians):

| Connections | 1 | 10 | 32 | 128 | 256 |
|---|---|---|---|---|---|
| Thread caches | 20 | 21 | 43 | 139 | 210 |
| Claimed and unused, of 32 MB | 6.3 MB | 6.2 MB | 13.8 MB | 27.1 MB | 31.0 MB |
| Share | 20% | 19% | 43% | 84% | 94% |
| Collections | 71 | 71 | 97 | 202 | 262 |

### Blocked and running samples

Blocked-in-`__psynch_mutexwait` samples, by caller:

| Caller | 32 connections | 256 connections |
|---|---|---|
| Tomcat `SynchronizedStack.push`/`pop` monitor | — | 41% |
| `sb_gc_leave_safe`/`enter_safe` (socket reads and writes) | 32% | 16% |
| `ConcurrentHashMap.computeIfAbsent` monitor | 9% | — |
| `sb_gc_alloc_small` (heap lock) and `spacebound_gc_poll` | 11% | 15% |

Running samples at 10 connections: `_tlv_get_addr` 11%, `sb_gc_visit` 9%, socket write 7%, `sb_gc_mark_places` 4%.

About 10 million monitor entries for 90,000 requests. Blocked ones: 1,375 at 10 connections, 125,710 at 32, 161,032 at 256.

### Interventions

| POST requests/s (5 rounds) | 10 | 32 | 128 | 256 |
|---|---|---|---|---|
| Now | 38,335 | 33,117 | 19,660 | 17,279 |
| 1 KB quanta | 25,740 | 26,300 | 20,695 | 19,777 |
| Spin | 38,574 | 42,708 | 25,927 [20,234–36,072] | 24,791 [18,286–27,531] |
| `GC_PERCENT=800` | 45,081 | 44,823 | 31,972 | 32,773 |
| Spin + 800 | 45,603 | 61,657 | 54,941 [36,513–57,499] | 34,238 [31,881–52,243] |
| Spin + 800 + fast safe | 48,696 | 65,818 | 68,192 | 67,658 [48,643–68,119] |

| 256 connections, Tomcat threads capped (5 rounds) | 10 | 50 | 200 (default) |
|---|---|---|---|
| POST requests/s | 38,338 | 22,401 | 17,855 |

`--inline-alloc` changes nothing here: 38,302, 34,556 and 17,483 at 10, 32 and 256, against 38,291, 33,880 and 17,040.

## Differences that matter

Paths starting `gc/`, `vm/`, `runtime/arm64/` or `nativeaot/` are under `src/coreclr/` of `dotnet/runtime`.

### A. Allocation budget and claims — confirmed

- **Spacebound:** a thread claims a range of 8 KB doubling to 64 KB for each size class and kind it uses (`runtime/sb_gc.h:144-145`, `547-590`; 64 sizes at `218-224`, 5 kinds at `90-97`, cache at `225-232`). Claimed free bytes count against the budget at once (`:583`), the trigger is `:2304`, and a collection takes everything unused back (`:664-681`). The budget is `max(32 MB, live × 50%)` (`:2067-2076`).
- **.NET:** one bump context per thread for all sizes (`runtime/arm64/AllocFast.S`, `RhpNewFast`). The quantum is `min(CLR_SIZE, max(1024, budget / (2 × contexts)))` (`gc/collect.cpp:355-366`), so unused space stays near half a budget however many threads there are. The first budget comes from the cache size (`gc/init.cpp:1179-1266`) and is tuned from survival (`gc/dynamic_tuning.cpp:1815`).
- **Effect:** confirmed, the largest. Counters and both interventions above.
- **Smallest improvement:** let the budget grow with the number of running threads, for example `max(32 MB, threads × 1 MB)`. **This rule is untested**; `GC_PERCENT=800` is the tested stand-in. Shrinking quanta alone is **not** a fix: fixed 1 KB quanta cut 10-connection throughput by a third, through refills under `sb_gc_heap_mu` (`:653-660`).
- **Risks:** memory growth (2.5 times peak RSS with the stand-in), and longer but rarer pauses. No change to ordering, roots or ABI.
- **Larger follow-up:** one bump context per thread, or quanta by size class that adapt. That changes `spacebound_tls_block.alloc_runs` and the `spacebound_alloc_inline_v1` contract, so a new versioned symbol.

### B. Contended monitors block at once — confirmed

- **Spacebound:** `spacebound_monitor_enter` (`runtime/spacebound_runtime.c:10292-10325`) takes the node's mutex, and if the monitor is owned, enters a safe region and sleeps on a condition. No spin. Each entry that is not recursive first finds the node under a segment mutex (`:9909-9985`).
- **.NET:** a thin lock in the object header is one compare-and-swap (`src/coreclr/System.Private.CoreLib/src/System/Threading/ObjectHeader.CoreCLR.cs:129-182`), spins with growing `SpinWait` when owned (`:227-312`), and the inflated `Lock` spins adaptively (`src/libraries/System.Private.CoreLib/src/System/Threading/Lock.cs:381-470`).
- **Effect:** confirmed. Spin alone gives 29% at 32; at 128 and 256 it helps only sometimes until the other two causes are gone too.
- **Smallest improvement:** a short bounded spin on `owner` with `trylock`, before `users++`. The 4,000 iterations tested are not tuned.
- **Risks:** acquisition still goes through `n->mu`, so Java's happens-before is unchanged. The spin must not poll or allocate: the node is only guaranteed until then. It delays a safepoint by the spin's length, burns CPU when threads outnumber cores, and does not change fairness guarantees Java does not give. Runtime only.
- **Not the segment mutex:** it was contended about 6,000 times in 10 million lookups. The uncontended lock and unlock on every entry is a single-thread cost (`spacebound_monitor_for`, 2% of samples). Thin locks would remove it, but change the object header: an ABI bump and a redesign, not proposed now.

### C. Blocking-call transitions — confirmed

- **Spacebound:** `sb_gc_enter_safe` and `sb_gc_leave_safe` (`runtime/sb_gc.h:1781`, `1814`) take `sb_gc_world_mu`. With `SPACEBOUND_GC_FAST_SAFE=1` they emit `ldaddal` on the shared `sb_gc_running` and `ldar` of `sb_gc_collecting` (checked with `otool`).
- **.NET:** entering native code stores a transition frame with a plain store; returning clears it and loads a trap flag (`nativeaot/Runtime/arm64/PInvoke.S:20-54`). No atomic update and no barrier. The suspender pays for ordering with a process-wide barrier (`nativeaot/Runtime/threadstore.cpp:238-328`), which on macOS is `thread_get_register_pointer_values` on each thread (`src/native/minipal/memorybarrierprocesswide.c`, `minipal_memory_barrier_process_wide`).
- **Effect:** confirmed for the lock: +4% at 10, +25% at 32, little alone at 128 and 256, and necessary for the flat result there. For the shared atomic counter: **not shown**.
- **Smallest improvement:** make the existing switch the default, after Linux and long runs.
- **Risks:** as in `docs/gc-synchronization.md`. An asymmetric version would need the Darwin barrier above and `membarrier` on Linux, with a proof of its own. Not proposed.

### D. Marker threads are created in each pause — confirmed, small

- **Spacebound:** `sb_gc_drain_parallel` calls `pthread_create` and `pthread_join` for up to 7 threads per round (`runtime/sb_gc.h:1100-1150`).
- **.NET:** GC threads are created once and reused (`gc/init.cpp:257`), and steal marking work (`gc/mark_phase.cpp:1970`).
- **Effect:** one marker is faster than eight here. Drain 0.96 ms against 2.75 at 10 connections, 0.34 against 2.42 at 256; pause 9.5 against 11.3 ms and 7.9 against 9.7. Throughput with `SPACEBOUND_GC_THREADS=1` (3 rounds): 40,342, 35,548, 21,350, 19,240, 4 to 12% up.
- **Smallest improvement:** raise `sb_gc_parallel_min` so that young collections of this size stay on one thread; persistent workers later.
- **Risks:** a higher threshold can lengthen full collections of large heaps, which were not measured. Persistent workers add shutdown and `fork` handling.

### E. Synchronization .NET does not have on the same path

| Path | Spacebound | .NET | Measured cost |
|---|---|---|---|
| Allocation | No atomic on the fast path | Same | None |
| Refill | Global heap mutex, atomic add to `sb_gc_since` | Per-heap spin lock | In the samples at 256; not isolated |
| Blocking call | Mutex, or shared atomic counter | Plain store and load | C |
| Method entry | Thread-local lookup and stack-limit test (`Sources/Codegen/Codegen.swift:2245-2257`) | Stack overflow handling not checked in these sources | 11% of running samples at 10; constant with load |
| Monitor entry | Segment mutex, then node mutex | One compare-and-swap | B |
| Reference store | Test card, set if clean (`Codegen.swift:12318-12340`) | Same after a generation test (`runtime/arm64/WriteBarriers.S:125-145`) | See below |
| Publication | `fence release` after constructors with final fields (`Codegen.swift:6346-6368`), emitted as `dmb ish` | `stlr` on reference stores (`WriteBarriers.S:240-245`) | Not measured |

`--inline-alloc` adds no synchronization. `SPACEBOUND_GC_FAST_SAFE` trades a mutex for two sequentially consistent operations, which is still more than .NET does.

### F. Areas with no confirmed effect

| Area | Spacebound | .NET | Smallest step, and its risk |
|---|---|---|---|
| Refill lock | `runtime/sb_gc.h:653-660` | `more_space_lock` per heap, `gc/allocation.cpp:2866` | Claim more per lock, not less. Raises unused space, so only with A |
| Safepoint polls | `Sources/Codegen/Codegen.swift:3575-3595`; stop at `runtime/sb_gc.h:2006` | `nativeaot/Runtime/arm64/GcProbe.S:202`; `threadstore.cpp:238-328` | None: stopping takes at most 0.22 ms |
| Several heaps | One set of chunk lists, `runtime/sb_gc.h:240-244` | `gc/allocation.cpp:4021` (`balance_heaps`), `gc/dynamic_heap_count.cpp:777` | None yet. A redesign, with new ownership rules for every chunk |
| Card marking | `runtime/sb_gc.h:1196-1230`, one thread | `gc/mark_phase.cpp:3580`, with stealing (`gc/gc.cpp:4091`) | Split chunks among markers. A card scanned by two threads, or dropped, frees a live object. No ABI change |
| Background collection | None: all marking is inside the pause | `gc/background.cpp:1637` | None. Needs barriers that record overwritten or new references during marking, so compiled code and ABI change |
| Adaptive heap | `runtime/sb_gc.h:2067-2076`; memory returned after full collections | DATAS, `gc/gcconfig.h:145`, `gc/dynamic_heap_count.cpp` | Part of A: cap the budget by what memory allows |

## Not confirmed

| Hypothesis | What was seen | Experiment that would decide |
|---|---|---|
| **Card scanning dominates the pause** | 5–7 ms of 8–11. Each young collection finds 22,000–39,000 dirty 1 KB cards and visits 290,000–390,000 old objects (15–17 MB). Likely because new objects fill holes beside old ones, and any store dirties the card | Count dirty cards from stores into new objects; try parallel card scanning |
| Method-entry thread-local lookup | 11% of samples | Build with the limit in a register or with guard pages. Affects speed at all levels, not the fall |
| Waking every parked thread after a pause | Context switches rise from 353,000 to 785,000 at 256 with collection on; waiters queue on one mutex | Time from resume to each thread running |
| Remaining gap to HotSpot (66–68k against 94–101k) | CPU per request is then close: 6.75 s against 6.3 s for 60,000 at 256 | Off-CPU trace |

Rejected: **stop time and stack scanning growing with threads** (roots 1.1–1.5 ms and stop at most 0.22 ms from 20 to 210 threads).

Not examined: the accept backlog (`ab` connection resets at 256 were seen earlier), and the load generator as a limit.

## Plan

| Order | Change | Expected | Effort and risk |
|---|---|---|---|
| 1 | Budget that grows with running threads (A) | Most of the `GC_PERCENT=800` gain | Small; memory growth to be measured and capped |
| 2 | Bounded spin before blocking on a monitor (B) | Removes the convoy together with 1 and 3 | Small; tune on more than one workload |
| 3 | `SPACEBOUND_GC_FAST_SAFE` on by default (C) | Needed for the flat result | No new code; needs Linux and long runs first |
| 4 | Keep small young marks on one thread (D) | 4–12% | Small; measure large heaps |
| 5 | Measure card dirtiness, then parallel or narrower card scanning | Up to the 5–7 ms per pause | Medium; GC correctness, needs `SPACEBOUND_GC_VERIFY` coverage |
| 6 | Method-entry check without a thread-local call | Single-thread speed | Medium; compiled code and ABI |
| Later | One allocation context per thread; thin locks; concurrent marking; several heaps | — | Redesigns, each with an ABI or collector change |

Steps 1 to 4 are in the runtime only. Each should be measured again on its own: their effects are not additive.

**Available today without a new build:** `SPACEBOUND_GC_PERCENT=800`, `SPACEBOUND_GC_THREADS=1`, `SPACEBOUND_GC_FAST_SAFE=1` (experimental), and for Spring Boot, `server.tomcat.threads.max` near the core count.

## Not tested

Linux, x86_64, other JDKs, workloads other than this Spring Boot program, GET in the new runs, runs longer than seconds, large live heaps, machines with few cores. No test suite was run: nothing was changed.

## Reproducing

```sh
# a binary that keeps local symbols: --clang takes a wrapper that drops -Wl,-x
spacebound build --release --no-cache --missing-classes=runtime --reflection=app \
    -o boot <dir with spring.properties: spring.aot.enabled=true> fixtures/boot/target/beta.jar
SERVER_PORT=18199 [NAME=value] ./boot &
ab -q -k -l -s 60 -n 30000 -c <n> -p order.json -T application/json http://127.0.0.1:18199/orders   # warmup
ab -q -k -l -s 60 -n 60000 -c <n> -p order.json -T application/json http://127.0.0.1:18199/orders
sample <pid> 8                                      # during a load of 14 s
top -l 1 -pid <pid> -stats pid,csw,th               # before and after
```

The spin, placed in `spacebound_monitor_enter` before `pthread_mutex_lock(&n->mu)`: 4,000 times, if `owner` is null and `pthread_mutex_trylock` succeeds and `owner` is still null, acquire and return; else `__builtin_arm_yield()`. The counter copies add to `sb_gc_empty_caches` the bytes left in each cache's runs and ranges, and count calls in `spacebound_monitor_for`, `spacebound_monitor_enter` and `sb_gc_scan_cards`. The 1 KB copy sets `SB_GC_MIN_QUANTUM` and `SB_GC_MAX_QUANTUM` to 1024. Edit a copy of `spacebound_spacebound.bundle` beside a copy of the compiler.
