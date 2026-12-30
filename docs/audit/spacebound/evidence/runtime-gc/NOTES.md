# Runtime and garbage collector audit notes

Spacebound commit `c728d850` (branch `main`). Raw evidence was recorded on 2026-12-29 between 10:15 and 10:27 CST by the previous worker. This report was written after the host reset from that evidence and from source reading. Nothing was rebuilt or re-run.

Paths below are relative to the repository root unless they start with `bench/`, which means `docs/audit/spacebound/evidence/runtime-gc/bench/`.

**Line numbers refer to `c728d850`.** While this report was being written, the working tree moved to `bcea0c0` (a rebase onto `origin/main` at 11:20-11:21, not done by this audit). Citations were checked against `git show c728d850:<file>`. What the newer commits change for these findings is in §1, "Later commits".

## 1. Scope, method, evidence status

### Scope

- The C runtime that every generated program links: `runtime/spacebound_runtime.c` (34,528 lines), `runtime/spacebound_runtime.h`, `runtime/sb_gc.h` (collector), `runtime/sb_text.h` (string positions), `runtime/sb_library.h` (Swift library mode), `runtime/sb_reflect_call.h` (reflective calls).
- The parts of the compiler that call the runtime or decide its cost: object layout and dispatch (`Sources/Codegen/Layout.swift`, `VtableNumbers.swift`, `Dispatch.swift`), escape analysis (`StackObjects.swift`), allocation, card marks, safepoint polls, pending-exception checks and class-initialization guards (`Codegen.swift`, `JavaIRLowering.swift`), stack traces (`LineTables.swift`, `Sources/Driver/LineTableFiller.swift`), the launcher and build flags (`Sources/Driver/Build.swift`, `OptimizationLevel.swift`, `ObjectCompiler.swift`).
- `runtime/sb_tls.h` is the TLS (Transport Layer Security) client, not thread-local storage. It is out of scope except as an example of lazy initialization (it is opened at the first connection, `runtime/sb_tls.h:1-4`).

### Method

1. Source reading at `c728d850`. Claims cite file:line.
2. Measurements from the previous worker: sources and harness in `bench/` (`build-all.sh`, `run-all.sh`, `rep.py`, `runner.c`, `summarize.py`), raw outputs in `bench/raw/`. I aggregated them by reading the files, with `python3 bench/summarize.py bench/raw`, and with `awk` sums over the HotSpot G1 log lines (summarize.py misses G1 young pauses, see GC-006).
3. Programs were built by `bench/build-all.sh` twice: default profile (`-O0`, stack allocation on) and `--release` (`-O2`). The JVM reference is Oracle JDK 21.0.11 HotSpot with default flags (G1, heap sized from 64 GiB of RAM; in these runs G1 collected the young generation every 350-800 MB of allocation) unless stated.

### Environment

`bench/raw/machine.txt` and `../environment/ENVIRONMENT.md`: Apple M5 Max, 18 CPUs (6 perf-level-0 + 12 perf-level-1), 64 GiB, macOS 27.3 (26C62), Apple clang 21.0.0, Spacebound built with `swift build -c release` (sha256 `591ebe9f…`).

### Evidence status

| Item | Status |
|---|---|
| startup, alloc, liveset, calls, exceptions, threadalloc, threadoverhead, headersize, monitors, strings, stackdepth | Raw outputs present. All 465 `rep.py` runs exited 0, all 420 `runner` runs reported status 0, and every checksum is identical across `-O0`, `-O2` and the JVM. |
| `bench/tlv_bench.c` (cost of a thread-local vs global pending flag) | `raw/tlv_bench.txt` is empty: it never produced output. Not measured. Its design also understates the cost (RT-010). |
| `bench/Guards.java` (class-init guard cost) | Written, never built or run (not in `build-all.sh`). Not measured. |
| LiveSet `static` mode; LiveSet with `SPACEBOUND_GC_MOVE=0` | Never run. |
| Captured LLVM IR, binaries, `--stats-json` files (stack-allocation counts, class counts) | Lived in `/tmp/sb-audit/runtime`, gone after the reset. No IR was available for this report. |
| `raw/headersize-java-serial.txt` | Invalid (negative bytes per object: `Runtime.totalMemory()-freeMemory()` is not usable on HotSpot). Replaced by `raw/headersize-java-jmap-histo.txt` (`HeaderHold` + `jmap -histo:live`; the exact command was not recorded). |

### Later commits (`c728d850..bcea0c0`)

`git diff --stat` shows no change to `runtime/sb_gc.h`, `sb_text.h`, `StackObjects.swift`, `Layout.swift`, `Dispatch.swift`, `VtableNumbers.swift`, `LineTables.swift`, `Inlining.swift`, `JavaIRLowering.swift`, `OptimizationLevel.swift`, `docs/garbage-collection.md`. In `spacebound_runtime.c` the changed regions (old line numbers 28-57, 262, 692, 1738-1746, 2371-2396, 3381-3395, 5902-6325, 6524, 7447-7458, 8006-8260, 9083-9094, 12212, 16092-16278, 17570-17906, 19655-19711, 33687) do not touch the monitor table, identity hash, thread start, box caches, allocation, string indexing or the collector hooks. Two small exceptions: `sb_gc_release` gains a case for proxies with native callbacks, and the array-store check builds its error message without a fixed buffer (its fast path is unchanged). Commit `d91c7f3` ("long class names") replaces the 512-byte name buffers, which fixes RT-012 at `bcea0c0`. All other findings still apply to the changed tree as far as this check goes; it was not re-audited.

### Load caveat (applies to every timing in this report)

Other audit jobs ran on the host at the same time. `raw/load.txt` records the load average at the start of each section:

| Section, start time | Load average (1 / 5 / 15 min) |
|---|---|
| machine, startup 10:15:58 | 20.5 / 31.0 / 20.0 |
| alloc 10:16:02 | 19.1 / 30.5 / 19.9 |
| liveset 10:19:23 | 16.1 / 22.5 / 18.6 |
| calls 10:20:21 | 33.4 / 25.9 / 20.1 |
| exceptions 10:20:58 | 28.5 / 25.3 / 20.1 |
| threadalloc 10:21:37 | 34.9 / 27.7 / 21.2 |
| threadoverhead 10:22:17 | 48.2 / 31.5 / 22.9 |
| headersize, monitors 10:23:11-10:23:14 | 64.9 / 39.0 / 26.2 |
| strings 10:24:55 | 26.4 / 32.4 / 25.1 |
| stackdepth, end 10:25:20 | 27.4 / 32.3 / 25.2 |

On 18 CPUs a load of 16-65 means the benchmarks competed for cores and could run on either core type. How to read the numbers:

- Absolute times are inflated by an unknown amount. The min of a series is the best estimate of the uncontended cost; the median includes contention.
- Ratios between configurations measured in the same section (`-O0` vs `-O2`, Spacebound vs JVM) are more trustworthy than absolute values. They were run one after the other, not interleaved, so a load change between them still biases a ratio.
- Load does not affect: object sizes, identity-hash bits, stack depths, peak RSS, GC counts, live sizes, objects moved, instructions retired (from `/usr/bin/time -l`) and checksums.
- LiveSet runs 3-5 at `-O2` took 4.0-6.9 s of wall time for 1.6-1.7 s of user time: the process waited for a CPU. For LiveSet I compare user time and instructions retired, and use runs 1-2 for wall-time ratios.

## 2. How the runtime works

### 2.1 Generated-code conventions that set runtime costs

- **One LLVM module per class, no LTO.** `Sources/Driver/Build.swift:1323` ("one LLVM module per class"). Modules are compiled separately with `-O0` or `-O2 -ffunction-sections` (`Sources/Driver/OptimizationLevel.swift:46`). The C runtime is a separate object compiled at the same level as the program (`Build.swift:1495-1498`, `1729-1737`; `ObjectCompiler.swift:37-41, 86`; `OptimizationLevel.swift:58-67`). Runtime functions are therefore never inlined into Java code.
- **Every method that calls anything is `noinline`**, with `"frame-pointer"="all"`, `"disable-tail-calls"` and `"nooutline"`, so each Java frame is a real frame for stack traces (`Sources/Codegen/LineTables.swift:28-33`, `Codegen.swift:3107-3110`). Call-free methods can be inlined by LLVM inside their class. Across classes, small call-free methods (bytecode under 35 bytes that names no symbol) are offered as `available_externally` copies, but only with the experimental `--java-ir` flag at `-O2` (`Inlining.swift:5-15, 42-71`; `Build.swift:1512-1516`; `Sources/spacebound/Spacebound.swift:113-114`).
- **JVM slots are `alloca i64`.** Every local and operand-stack slot is an `alloca i64` in the entry block; ints are sign-extended, floats zero-extended as bits, references go through `ptrtoint`/`inttoptr` (`Codegen.swift:2806-2836`, `3140-3152`). Later allocas are hoisted into the entry block, so loops do not grow the stack (`Codegen.swift:2682-2684, 2952-2955`). At `-O2` mem2reg promotes the slots; at `-O0` they stay in memory (StackDepth: 112 bytes per frame at `-O0`, 32 at `-O2`, §3.11).
- **Method entry check.** Methods with at least one call compare the frame address with the thread-local `spacebound_stack_limit` and call `spacebound_enter_slow` (declared `cold`) when below, followed by a pending check (`Codegen.swift:983, 3091-3122`). The limit is the real stack end plus a 64 KiB margin (`runtime/spacebound_runtime.c:1149-1158`). To stop threads, a collection sets every thread's limit to `UINTPTR_MAX`, so the same compare is the method-entry safepoint poll (`runtime/sb_gc.h:1209-1219`; `spacebound_runtime.c:1162-1177`). Leaf methods have no check.
- **Back-edge poll.** Every backward branch emits `load atomic volatile i32 @spacebound_gc_stop monotonic` and a branch to `spacebound_gc_poll` (`Codegen.swift:2897-2899, 4377-4392`; `JavaIRLowering.swift:128`).
- **Pending exceptions.** After each call that can throw (and division, array access, checkcast, athrow), generated code loads the thread-local `spacebound_pending` and branches to a handler search or to `Unwind` (`Codegen.swift:1609-1610, 3024-3079`; `spacebound_runtime.h:11-13`). There is no setjmp/longjmp and no LLVM EH; all functions are `nounwind` and the C code has no unwind tables (`OptimizationLevel.swift:59-63`). Catch clauses match by class name through `spacebound_catch_matches` (`spacebound_runtime.c:1792-1800`).
- **Class-initialization guards.** Before `getstatic`, `putstatic`, `invokestatic` and `new` of a class whose chain has a `<clinit>`: `call void @sb_<class>_clinit_guard()` plus a pending check (`Codegen.swift:5286-5299, 4788, 4813, 5849-5851, 7166`). The guard is an acquire load of a per-class state byte with `spacebound_clinit_begin` as slow path (`Codegen.swift:2287-2349`). `staticCallInitializes` is always true (`Sources/Analysis/Reachability.swift:2426-2432`), and repeated guards are removed only on the experimental Java IR path (`JavaIRLowering.swift:110-113`).
- **String literals.** Per-site global, acquire load, slow path `spacebound_literal` (`Codegen.swift:2992-3010`; `spacebound_runtime.c:3881-3909`).
- **Allocation.** `call ptr @spacebound_alloc(i64 size)` followed by a plain store of the class pointer (`Codegen.swift:7176-7178`). The declaration carries no `noalias` or allocator attributes (`Codegen.swift:1585`), and no pending check follows (allocation never throws; it exits on OOM). Stack objects are `alloca [N x i8]`, `memset`, class-pointer store (`Codegen.swift:7171-7175`).
- **Reference stores.** Every reference `putfield` and `aastore` is followed by a card mark: shift, mask, relaxed load of the card byte, store of 1 if clean (`Codegen.swift:4920, 6815, 13080-13096`). Every `aastore` first calls `spacebound_check_astore` out of line, then a pending check (`Codegen.swift:6809-6815`; `spacebound_runtime.c:6142-6169`).

### 2.2 Object model

- **Header**: one 8-byte class pointer (`spacebound_runtime.h:32-35`). No lock word, no hash field, no GC bits; allocation, mark, pin and "stay" bits live in side bitmaps in each chunk header (`sb_gc.h:91-109`).
- **Minimum object size**: 16 bytes, the smallest cell (`sb_gc.h:75, 204-209`). `new Object()` asks for 8 bytes and gets a 16-byte cell.
- **Fields** (`Layout.swift:1792-1847`): 8-byte header, superclass fields first, declaration order within a class, natural alignment, size rounded up to 8. No reordering by size. References are 8 bytes (no compressed references). `Enum.name`/`ordinal` sit at fixed offsets 8/16 because the runtime reads them (`Layout.swift:1808-1815`). The reference offsets of each class are emitted as `gc_refs` for typed scanning (`Layout.swift:1850-1869`).
- **Arrays**: 16-byte header `{class pointer, int32 length, int32 reserved}`, elements at +16 (`spacebound_runtime.c:5344-5350`). One synthesized class per element type and dimension, found through a 4,096-entry cache keyed by the element class address (`spacebound_runtime.c:5745-5830`). Primitive arrays are allocated in the ATOMIC kind and never scanned.
- **Strings** (`spacebound_runtime.c:1888-1898`, `3582-3590`): one ATOMIC object `{cls; int len (bytes); int units (UTF-16 length, -1 until computed); _Atomic int32 hash; char data[]}` holding generalized UTF-8 (an unpaired surrogate is a 3-byte sequence) and a NUL. A 5-character ASCII string takes 32 bytes, against 48 on HotSpot (String 24 + byte[] 24). `length()` computes `units` once (ASCII is checked 8 bytes at a time) and caches it (`spacebound_runtime.c:3727-3732`). `charAt(i)` reads the byte directly when `units == len` (all ASCII); otherwise `text_place` walks from the nearest known position in a per-thread cache of the last 8 indexed texts, which keeps a mark every 64 units and the last position (`spacebound_runtime.c:3737-3742`; `runtime/sb_text.h:1-9, 22-27, 80-136`). The cache is invalidated at every collection because strings can move (`sb_text.h:27-31`; `spacebound_runtime.c:33497`). Both are out-of-line runtime calls from generated code (`Codegen.swift:8069, 8075`). `hashCode` is cached in the atomic field.
- **Boxing**: a box is 16 bytes, class pointer plus an 8-byte payload (`spacebound_runtime.c:9130-9142`). `valueOf` caches -128..127 lazily in process-lifetime ("immortal", `calloc`) boxes outside the heap (`spacebound_runtime.c:9144-9154`, similar caches at 9179-9241).
- **Class metadata is the `java.lang.Class` object**: `spacebound_class_t {cls = &spacebound_Class_class; name; super; vtable; vtable_len; gc_refs}` (`spacebound_runtime.h:15-30`; `spacebound_runtime.c:170`). It is static data in the binary, never in the heap, registered by name at startup (§2.8).
- **Vtables and interface dispatch**: one slot number per (name, descriptor). With the default JDK or libraries, signatures that no class has together share a number (selector coloring), so tables stay short and an interface call is one indexed load, as a virtual call is (`VtableNumbers.swift:31-120`; `Build.swift:1405-1411`). Without a JDK catalog (`--no-default-jdk`, no libraries) the global list is used and every vtable has one entry per distinct signature in the program (`VtableNumbers.swift:186-201`; `Layout.swift:1888-1959`). Unimplemented entries point at `spacebound_trap_abstract`. Calls that whole-program analysis proves monomorphic are direct (`Dispatch.swift:1-57, 96-106`). Calls on types whose objects may be dynamic proxies or runtime-made objects (interfaces, JDK classes the runtime implements) go through an `sb_vc_<method>` stub in the owner's module: load the class, compare `super` with `DynamicProxy`, test `vtable == NULL` (runtime object: call its builtin function), load the entry, `musttail` call (`Dispatch.swift:146-226`).
- **Type checks**: a per-site monomorphic cache (`@<label>.seen`, compared inline with the object's class pointer), then `spacebound_is_a`, which consults a per-thread 512-entry cache keyed by (class, site) under a global generation, then walks superclasses and registered interface-name lists with `strcmp` (`Codegen.swift:6855-6950`; `spacebound_runtime.c:414-445, 745-781, 5973-6040`).
- **Identity hash**: the address masked to 31 bits; `sb_gc_stay` marks the object as never moving again (`spacebound_runtime.c:2486-2492`; `sb_gc.h:655-665`). `Object.hashCode` is content-based for strings, boxes, reflection members, locales and proxies, and identity otherwise (`spacebound_runtime.c:2460-2484`).

### 2.3 Allocation

- **Chunks**: 256 KiB, aligned, with an 8 KiB header holding the bitmaps; cells of one size class and one kind; mapped 8 at a time (`sb_gc.h:71-80, 91-109, 328-371`). A two-level page map (32,768-entry top level, 256 KiB) covers the 48-bit address space (`sb_gc.h:78-80, 200, 291-309`).
- **Kinds** (`sb_gc.h:82-89`; `spacebound_runtime.c:789-830`): OBJECT (typed scan, cards), ATOMIC (never scanned: strings, primitive arrays, boxes), NATIVE (release hook: threads, sockets, regex matchers), REFS (reference buffers, every word precise), STRUCT (runtime structs written without cards, rescanned at every collection: reflection objects, proxies, annotations, VarHandles, Patterns, locales).
- **Size classes**: 60 classes; 16-256 bytes in 16-byte steps, then coarser steps up to 32 KiB (`sb_gc.h:204-209`), looked up through a table at 16-byte granularity (`sb_gc.h:374-388`).
- **Fast path** (`sb_gc.h:1592-1604`): thread-local cache pointer, size-class lookup, compare `run->next` with `run->end`, bump. No lock, no atomic. It is inline in `spacebound_alloc` (`spacebound_runtime.c:789-800`), which generated code calls out of line.
- **Runs**: a run is a stretch of free cells inside one 64-bit word of the `used` bitmap and at most 8 KiB, so at most 64 allocations come from one run. A run is zeroed when made unless its cells were never used (`sb_gc.h:460-494`). Making a run is the slow path (`sb_gc_alloc_slow`, `noinline`): collector poll, trigger check, next run from the thread's range, else a new range under the heap lock. The lock is skipped while only one thread is registered (`sb_gc.h:496-521, 1549-1590`).
- **Ranges** (the TLAB equivalent): 8 KiB per (kind, size class), doubling to 64 KiB, counted as allocated when claimed (`sb_gc.h:129-130, 405-457`). Each collection takes back unused cells (`sb_gc.h:524-539`). Caches of finished threads are reused (`sb_gc.h:1310-1355`).
- **Large objects** (over 32 KiB): their own mapping, rounded to 16 KiB, made under the heap lock, never moved, unmapped when dead (`sb_gc.h:541-563, 1153-1160, 1578-1584`).
- **Zeroing**: memory is always zero when handed out (fresh mapping or `memset` of the run).

### 2.4 Garbage collector

- **Trigger**: a collection starts when 32 MiB have been claimed since the last one. The threshold is a constant: `sb_gc_threshold` is never assigned after its initializer (`sb_gc.h:244-245, 1558-1560`).
- **Stop the world, single-threaded**: the collecting thread raises `spacebound_gc_stop`, lowers every thread's stack limit, waits until every registered thread is parked at a poll or inside a safe region (blocking calls), then marks and sweeps alone (`sb_gc.h:1209-1219, 1233-1281, 1370-1383, 1436-1505`).
- **Generations through sticky marks**: survivors keep their mark bit and count as old; young marking stops at marked objects; a full collection clears all marks first (`sb_gc.h:26-36, 1385-1389, 1456-1460`). Anything reachable at a young collection is promoted at once (no aging). A full collection runs when live (plus external malloc memory) exceeds the live size of the last full collection plus max(that size, 32 MiB), and on `System.gc()` (`sb_gc.h:1486-1490, 1507-1515`).
- **Young roots** besides stacks, registers and process roots: old objects in dirty cards of OBJECT chunks, every live REFS/STRUCT/NATIVE object, and objects that a stack or register pointed to since they were new ("held") (`sb_gc.h:725-756, 843-866`).
- **Cards**: one byte per 1 KiB, 2^21 cards (the 2 MiB `spacebound_gc_cards` array), indexed by address bits 10-30, so addresses 2 GiB apart share a card. Sharing costs scanning time, never a missed reference (`sb_gc.h:170-196`; `Codegen.swift:129-130`). Cards are cleared per OBJECT chunk at every sweep (`sb_gc.h:1089-1100, 1149-1151`).
- **Moving (compaction by evacuation)**: after marking, chunks whose live objects can all move and fill at most a quarter of the cells are emptied into free cells of other chunks of the same class; the old cell's first word becomes a forwarding pointer; then roots, cards and marked objects are visited again to correct references. It runs only if at least 8 chunks and an eighth of the busy chunks become free. Young collections only empty chunks without old objects (`sb_gc.h:878-893, 961-1068`). Free chunks beyond 2 × 32 MiB + live/4 are returned to the system at full collections (`sb_gc.h:1102-1123, 1170-1172`).
- **Conservative stack scanning**: every word from the saved stack top to the stack base, plus callee-saved registers (arm64 x19-x29, d8-d15) saved at the stop. Interior pointers count. A word within 64 bytes of a cell pins (does not mark) that cell (`sb_gc.h:725-756, 1183-1206, 1357-1366`).
- **Pinning** (object stays put in this collection, or for good): targets of stack/register words and of conservatively scanned words; hashed objects (for good); monitor and exception-record keys; NATIVE, REFS, STRUCT and large objects never move (`sb_gc.h:38-48, 641-680`; `spacebound_runtime.c:33556-33567`).
- **Typed scanning**: by `gc_refs`; classes with an unloaded superclass and runtime structs have no map and are scanned word by word conservatively, which pins what they point to (`spacebound_runtime.c:33439-33483`).
- **Weak and phantom references**: the referent is skipped while marking and cleared afterwards; a cleared reference with a queue is handed to the queue lazily (`spacebound_runtime.c:33607-33636`). A "Reference Handler" Java thread is started lazily the first time a thread waits for a reference (`runtime/java/java/lang/ref/ReferenceMethods.java:9-26`). Soft references are strong (`Layout.swift:1871-1886`).
- **Finalization**: none. `Object.finalize` never runs. Native release hooks exist only for threads, sockets and matchers (`spacebound_runtime.c:33686-33700`).
- **Out of memory**: `spacebound: out of memory` and `exit(1)` (`spacebound_runtime.c:789-795`; also during a collection: `sb_gc.h:593, 1044, 1417`). Heap exhaustion never throws `OutOfMemoryError`, and there is no heap-limit setting.
- **Runtime tables walked at every collection, young or full**: static roots, immortals, enum bindings, 16,384 reflect-memo buckets, kept strings, system properties, the whole monitor table (three times: mark, pin, clear), every exception record, the intern table (`spacebound_runtime.c:33496-33684`).
- **Settings**: `SPACEBOUND_GC=0|LOG=1|STRESS=N|MOVE=0|VERIFY=1` (`sb_gc.h:1606-1627`).

### 2.5 Exceptions and stack traces

- A throw (`capture`, `spacebound_runtime.c:1203-1227`) stores the object, class and message in thread-locals, walks the frame-pointer chain, keeps each return address that belongs to a compiled method (binary search in the linker section `__sb_methods`, sorted once at the first trace), stores the trace in an address-keyed exception record (malloc) and sets the flag. Rethrowing an object that already has a trace copies the stored trace (`spacebound_runtime.c:1210-1221`). Lines are decoded only when a trace is printed (`spacebound_runtime.c:882-1022`), from per-module LEB128 rows that the driver fills from Clang's DWARF line table after compiling (`LineTables.swift:3-19`; `Sources/Driver/LineTableFiller.swift:3-39`).
- Messages, causes and suppressed exceptions live in that side record, not in the object. Records are weak (dropped with the object) and their objects are pinned (`spacebound_runtime.c:1300-1315, 33556-33683`).
- `writableStackTrace=false` exceptions skip the walk: Exceptions `stackless` costs the same at depth 10 and 50 (§3.5).

### 2.6 Threads, safepoints, monitors

- `Thread.start` registers the thread with the collector as stopped and calls `pthread_create` with default attributes; the `stackSize` argument of `Thread` constructors is discarded (`spacebound_runtime.c:10789-10799, 10893-10921`). The new thread measures its own stack and joins the collector (`spacebound_runtime.c:10594-10612`; `sb_gc.h:1284-1355`).
- Blocking calls are wrapped in `sb_gc_enter_safe`/`sb_gc_leave_safe` (`sb_gc.h:1255-1281`).
- **Monitors** (`spacebound_runtime.c:10926-10996, 11255-11317`): a chained hash table keyed by object address, guarded by one process-wide mutex `spacebound_monitors_mu`. A node holds the object, a pthread mutex, a condition variable, owner, depth, users and a waiter queue. `monitorenter`: table lookup under the global mutex, recursion check, node mutex. `monitorexit`: table lookup under the global mutex again, node mutex. A node lives as long as its object and pins it. Synchronized methods take the monitor in the prologue (`Codegen.swift:2845-2853`).

### 2.7 Java Memory Model mapping

| Java construct | Spacebound | JMM assessment |
|---|---|---|
| Plain field and array access | Plain LLVM `load`/`store` (`Codegen.swift:169-190`) | LLVM defines a racy non-atomic load as `undef`; Java requires a value that some write produced. LLVM's `unordered` ordering exists for this. Low practical risk (RT-006). |
| `volatile` read/write | `load/store atomic … seq_cst` (`Codegen.swift:166-190`) | Correct (JLS 17.4). |
| CAS, getAndAdd (Unsafe, VarHandle, atomics) | `cmpxchg`/`atomicrmw … seq_cst` (`Codegen.swift:13098-13123`) | Correct. |
| `Unsafe.fullFence` | `fence seq_cst` (`Codegen.swift:13024-13026`) | Correct. |
| `synchronized` | pthread mutex lock/unlock in the runtime | Acquire/release correct. |
| `final` fields, publication of a new object | No fence after the constructor or after the class-pointer store (`Codegen.swift:7176-7178`) | Missing the StoreStore ordering that JLS 17.5 needs on arm64 (RT-006). |
| Class initialization | Acquire load of the state byte; release in `spacebound_clinit_end` (`Codegen.swift:2313-2316`) | Correct. |
| String literals | Acquire load of the slot; release store by the runtime (`Codegen.swift:2992-3010`; `spacebound_runtime.c:3881-3909`) | Correct. |
| Small-box caches | Plain lazy initialization (`spacebound_runtime.c:9144-9154`) | Racy publication (RT-007). |
| `Thread.start`/`join` | `pthread_create`/`pthread_join` | Correct happens-before. |

### 2.8 Startup work before `main`

1. Before `main()`: one `llvm.global_ctors` function per class module (`Codegen.swift:2127-2278`). It registers static reference fields as GC roots, the class by name (malloc and a mutex), reflection tables, interfaces (each registration bumps the type-check generation, `spacebound_runtime.c:428-430, 745`), instance size, enum bindings, interned `String` constants of static finals (`spacebound_new_string`, global intern mutex), and allocates lambda singletons. Nothing is collected yet (`spacebound_runtime.c:10447-10448`).
2. `main()` (generated in `Build.swift:2232-2280`): `spacebound_gc_start` (SIGPIPE handler, stack measurement, environment settings, main thread registration, `spacebound_runtime.c:10455-10460`; `sb_gc.h:1610-1627`), Java release info, generics/charsets/members/calls/outlines/resources registration as needed, virtual-slot numbers for runtime callbacks, the main class guard (runs `<clinit>` chains), then `main`.
3. Lazy parts: the method table for traces (`pthread_once`, `spacebound_runtime.c:924-955`), the TLS library, the Reference Handler thread, string-position indexes, array classes.

### 2.9 Fixed-size runtime tables (lead auditor's question)

The large BSS/common arrays are hash-bucket heads or caches, not capacity limits:

| Table | Size | Use | Bounds program size? |
|---|---|---|---|
| `spacebound_gc_cards` (`sb_gc.h:175-176`) | 2 MiB | card bytes, address bits 10-30 | No. Aliasing every 2 GiB costs scanning time only. |
| `sb_gc_map` (`sb_gc.h:200`) | 256 KiB | top level of the page map; leaves are `calloc`ed | No. Covers 48-bit addresses; an address above that fails the mapping and ends in "out of memory" (`sb_gc.h:291-309`). |
| `reflect_memos` (`spacebound_runtime.c:7951-7953`) | 128 KiB | chained buckets | No. All 16,384 buckets are walked at every collection (cheap). |
| 9 × `CLASS_BUCKETS` tables (`spacebound_runtime.c:143-144, 710, 5753, 9991, 10072, 10211, 15417-15418, 16363`) | 64 KiB each | chained buckets (registry, interfaces, array classes, enums, instance sizes, reflection, direct interfaces) | No. Chains lengthen with class count (40,000 classes ≈ 5 per bucket). |
| array-class cache `known[4096]` (`spacebound_runtime.c:5821`) | 32 KiB | cache, overwritten | No. |
| `type_checks[512]` (`spacebound_runtime.c:422-424`) | 12 KiB per thread (TLS) | cache, overwritten | No. |

Real fixed-capacity limits found: 512-byte class-name buffers in type checks (RT-012, removed after `c728d850` by `d91c7f3`), and 8 thread-local roots per thread (`sb_gc.h:136, 1301-1307`; 4 used, `spacebound_runtime.c:10441-10444`).

### 2.10 `docs/garbage-collection.md` checked against the code

| Claim (line) | Code | Verdict |
|---|---|---|
| Per-thread cells, 8 KB growing to 64 KB, ranges taken under a lock (9) | `sb_gc.h:129-130, 405-457, 496-521` | Confirmed. The lock is skipped while one thread is registered (`sb_gc.h:511`). |
| Objects above 32 KB get their own memory (9) | `sb_gc.h:74, 541-563` | Confirmed. |
| Stack objects: at most 256 bytes; strings, boxes, lambdas and arrays go to the heap (10) | `StackObjects.swift:57-58, 388-391, 524` | Confirmed. Also: at most 1 KiB of objects per frame, at most 63 tracked origins per method (`StackObjects.swift:203-213`), `Class` excluded, the receiver of a synchronized method escapes (`StackObjects.swift:216`). |
| Stop-the-world mark-sweep after 32 MB (11) | `sb_gc.h:244-245, 1558-1560` | Confirmed; the 32 MB never adapts. |
| Two generations by sticky marks; full collection when old doubles (at least +32 MB) or `System.gc()` (12) | `sb_gc.h:1456-1490, 1507-1515` | Confirmed. |
| A young collection's "cost follows the new objects that survive" (12) | `sb_gc.h:843-866, 1465-1469, 1125-1151`; `spacebound_runtime.c:33496-33684` | Not accurate. It also pays for dirty cards, every chunk, every live REFS/STRUCT/NATIVE object and whole runtime tables, and twice when it moves. LiveSet young pauses are 7 ms with about 0.5 MB of survivors (GC-001 to GC-003). |
| 1 KB cards set by compiled code and `sb_gc_touch` (13) | `sb_gc.h:170-196`; `Codegen.swift:13080-13096` | Confirmed. |
| Moving only when at least 8 chunks (2 MB) and an eighth of the chunks become free (14) | `sb_gc.h:1007` | Confirmed. |
| Stack, register and runtime-struct words pin; monitor and exception keys pin; hashed objects stay for good (15) | `sb_gc.h:641-680, 725-756`; `spacebound_runtime.c:2486-2492, 33556-33567` | Confirmed. Undocumented: a word within 64 bytes of an object pins it too (`sb_gc.h:135, 736-741`). |
| Conservative stacks and registers, interior pointers (16) | `sb_gc.h:1183-1206, 1357-1366` | Confirmed. |
| Typed scanning; a class without a map is scanned word by word (17) | `spacebound_runtime.c:33439-33483` | Confirmed. |
| Weak/phantom cleared after marking; soft references strong (18) | `spacebound_runtime.c:33607-33636`; `Layout.swift:1871-1886` | Confirmed. |
| "there is no reference handler thread" (18) | `runtime/java/java/lang/ref/ReferenceMethods.java:9-26` | Outdated: one starts lazily. |
| String literals live outside the heap (19) | `spacebound_runtime.c:3881-3909` | Confirmed (malloc'd intern memory). |
| Threads "check a flag on method entry", at back edges, and at least every 64 allocations (20) | `Codegen.swift:2897-2899, 3107-3122`; `sb_gc.h:1549-1551` | Confirmed in effect. Method entry compares the stack limit, not the flag, and only in methods that call something. |
| No heap limit; OOM ends the process; no finalizers or Cleaner (23) | `spacebound_runtime.c:789-795` | Confirmed for OOM. Cleaner not verified: `ReferenceMethods.java:43-50` runs `jdk.internal.ref.Cleaner` instances. |
| "An unreachable open file or socket is closed when it is freed" (23) | `spacebound_runtime.c:33686-33700` | Sockets confirmed. No release hook for files found in this reading; not verified either way. |
| Settings table (31-35) | `sb_gc.h:1606-1627` | Confirmed. |
| (Comment) `sb_gc.h:1-2`: "a stop-the-world, non-moving mark-and-sweep heap" | `sb_gc.h:38-48, 961-1068` | Wrong: the collector moves objects. |

## 3. Measurements

**Every timing in this section carries the load caveat of §1** (load average 16-65 on 18 CPUs). Medians are over the stated runs; ranges are min-max. "Robust" marks values that load cannot change. Timings marked "re-measure" should be repeated on a quiet host before they are quoted as absolute costs.

### 3.1 Startup (`raw/startup-*.txt`; `bench/runner.c`; load 20.5)

| Program | Mode | Runs | Wall ms median (min-max) | Peak RSS KiB median (min-max) |
|---|---|---|---|---|
| Hello | -O0 | 50 | 2.181 (1.266-4.361) | 2,688 (2,640-2,720) |
| Hello | -O2 | 50 | 2.178 (1.795-2.671) | 2,640 (2,592-2,704) |
| Hello | -O0 `--no-default-jdk` | 50 | 2.023 (1.600-2.488) | 2,432 (2,384-2,448) |
| Hello | JVM `-Xshare:auto` | 30 | 19.351 (18.323-21.146) | 39,592 (38,976-39,936) |
| StartupMix (collections, streams, lambdas, format, exception) | -O0 | 50 | 5.544 (5.052-6.586) | 12,848 (12,784-12,896) |
| StartupMix | -O2 | 50 | 5.237 (4.800-6.518) | 12,352 (12,272-12,400) |
| StartupMix | JVM | 30 | 47.113 (45.123-49.297) | 45,024 (44,736-45,344) |

Native startup is about 9× faster than HotSpot and uses 15× (Hello) and 3.6× (StartupMix) less memory. RSS is robust; wall times: re-measure.

### 3.2 Allocation (`raw/alloc.txt`, 100,000,000 iterations; load 19.1)

ns per iteration (allocate, construct, store into a 1,024-slot ring):

| Case | -O2 (20 runs) | -O0 (20 runs) | JVM (10 runs) | -O2 / JVM |
|---|---|---|---|---|
| escape16: `new Point(int,int)` (16-byte cell) | 4.261 (4.201-4.408) | 18.31 (17.85-20.27) | 4.396 (3.955-7.452) | 0.97 |
| escape24: `new Node(CONST, ring)` (32-byte cell; static read + guard per iteration) | 5.635 (5.487-5.772) | 18.17 (17.83-20.09) | 4.45 (4.074-6.641) | 1.27 |
| escape24c: same, static read hoisted | 5.006 (4.906-6.033) | 21.46 (17.9-41.16) | 4.019 (3.711-8.597) | 1.25 |
| local: `new Point` used only in the loop body | 1.202 (1.171-1.283) | 8.516 (7.76-17.15) | 0.383 (0.363-0.46) | 3.1 |

GC logs of single runs (`raw/gclog-alloc-*`, summarize.py; JVM by awk):

| Case | Mode | Collections | Pause median / p95 / max ms | Total pause ms | Live after last |
|---|---|---|---|---|---|
| escape16 | -O2 | 47 young | 0.13 / 0.17 / 1.55 | 7.6 | 762 KB |
| escape16 | -O0 | 47 young | 0.37 / 0.89 / 2.05 | 20.6 | 762 KB |
| escape24 | -O2 | 95 young | 0.24 / 0.36 / 0.44 | 22.2 | 3,050 KB |
| escape24 | -O0 | 95 young | 0.56 / 0.92 / 1.00 | 55.0 | 3,050 KB |
| local | -O0 and -O2 | **0** (robust) | - | - | - |
| escape16 | JVM G1 | 4 young | max 0.71 | 2.27 | 1 MB |

The `local` case allocated nominally 1.6 GB and never collected: escape analysis put every object in the frame at both levels. Live size grows by one ring per young collection (16 KB or 32 KB): ring objects alive at a collection are promoted and stay until a full collection. Times: re-measure.

### 3.3 Large live set (`raw/liveset-*`; 1,000,000-entry `HashMap<Integer,Value>` kept live, then 100,000,000 short-lived 32-byte `Value`s, one `map.put` per 64; load 16.1)

| Mode | Run | Churn ns/alloc | Real s | User s | Instructions (robust) | Peak RSS MB (robust) | Collections | Young pause median ms | Total pause ms |
|---|---|---|---|---|---|---|---|---|---|
| -O2 | 1 | 13.40 | 1.46 | 1.33 | 33.97 G | 224.2 | 98 young + 2 full | 7.29 | 804 |
| -O2 | 2 | 13.68 | 1.65 | 1.34 | 33.96 G | 224.3 | same | 7.19 | 897 |
| -O2 | 3-5 | 56.6 / 61.3 / 36.6 | 6.08 / 6.93 / 3.96 | 1.63 / 1.68 / 1.64 | 33.98-34.06 G | 223.3-224.6 | same | 14.2 / 18.8 / 9.6 | 3,187 / 4,285 / 2,356 |
| -O0 | 1-5 | 60.5 / 62.4 / 50.7 / 52.2 / 110.4 | 5.34-11.36 | 4.82-5.70 | 82.22-82.36 G | 223.7-224.9 | 98 young + 2 full | 24.2 / 24.5 / 23.7 / 23.6 / 34.0 | 2,666-5,623 |
| -O2, `SPACEBOUND_GC=0` | 1 | 7.09 | 0.80 | 0.57 | 17.96 G | 3,306.8 | 0 | - | - |
| JVM G1 | 1-3 | 6.61 / 5.77 / 6.56 | 0.71-0.78 | 1.07-1.15 | 13.66-14.57 G | 1,092-1,327 | 9 young + 1 full (`System.gc()`) | young total 30.7 / 34.2 / 34.6; full 23.7 / 32.3 / 23.5 | 54-67 |

Other robust values: Spacebound moved 1,438,015 objects (-O2) and 1,425,315 (-O0), 9,920-17,778 per collection; live grows by about 538 KB per young collection (promoted map values that are replaced later); max live 157.7-158.0 MB; live after the final `System.gc()` 107.6 MB against 85.8 MB on HotSpot. Building the map took 69-241 ms (-O2) and 178-222 ms (-O0) against 31-32 ms on HotSpot.

Derived: at -O2 the collector took 55% of wall time in runs 1-2 (804/1,460 ms, 897/1,650 ms), 0.76 s of the 1.33 s of CPU, and 16.0 G of 34.0 G instructions (about 160 M instructions per collection). The young pause is 3.3× longer at -O0 (23.6 vs 7.2 ms in the least-loaded runs); pauses execute only runtime code, so this ratio is the runtime's own -O0 penalty (RT-002).

### 3.4 Calls (`raw/calls.txt`, 50,000,000 calls per case, dependent chain; load 33.4)

ns per call:

| Case | -O2 (20 runs) | -O0 (10 runs) | JVM (10 runs) | -O2 / JVM |
|---|---|---|---|---|
| static, other class (`Targets.inc`) | 1.191 (1.165-1.324) | 6.362 (5.799-6.637) | 0.3045 (0.284-0.401) | 3.9 |
| static, same class (`incLocal`) | 0.2535 (0.233-0.357) | 6.238 (5.609-6.619) | 0.273 (0.261-0.308) | 0.93 |
| virtual, monomorphic site (2 implementations exist) | 1.187 (1.169-1.286) | 8.05 (7.173-8.446) | 0.295 (0.266-0.782) | 4.0 |
| virtual, bimorphic site | 1.263 (1.192-1.353) | 9.627 (8.84-9.96) | 0.828 (0.583-1.515) | 1.5 |
| interface, monomorphic site (`sb_vc_` stub) | 1.274 (1.171-1.382) | 7.644 (7.272-21.38) | 0.2765 (0.268-0.334) | 4.6 |
| interface, bimorphic site | 1.668 (1.463-1.829) | 7.758 (7.403-34.72) | 0.882 (0.589-1.809) | 1.9 |
| loop only (includes the back-edge poll) | 0.238 (0.233-0.269) | 2.498 (2.292-3.566) | 0.2655 (0.258-0.677) | 0.90 |

The same-class call is inlined by LLVM (same as the empty loop); the other-class call is not (no `--java-ir`). Re-measure.

### 3.5 Exceptions (`raw/exceptions.txt`, 100,000 iterations of a recursion of depth d that throws at the bottom; load 28.5)

ns per iteration:

| Case | -O2 (20 runs) | -O0 (10 runs) | JVM (10 runs) |
|---|---|---|---|
| nothrow d10 | 40.75 (32.9-55.4) | 56.4 (46.4-63.7) | 18.75 (17.3-20.8) |
| new (traced) d10 | 731 (521-2,805) | 1,168 (1,023-3,939) | 907.8 (859.4-963.7) |
| stackless d10 | 564.1 (310.8-2,391) | 813 (564.2-4,681) | 558.5 (533.2-569) |
| preallocated d10 | 84.75 (69.4-1,245) | 134.1 (107.9-642.4) | 552.3 (534.1-605.5) |
| nothrow d50 | 376.2 (304.7-2,507) | 421.9 (394.7-1,751) | 20.7 (19.4-21.9) |
| new (traced) d50 | 2,130 (1,453-10,430) | 3,173 (2,728-11,050) | 3,329 (3,236-3,626) |
| stackless d50 | 538.9 (416.5-2,535) | 710.5 (612.5-3,624) | 2,345 (2,262-2,502) |
| preallocated d50 | 404.7 (347-2,376) | 515.5 (442.5-3,394) | 2,354 (2,296-2,460) |

Throwing and catching is as fast as or faster than HotSpot (unwinding is a chain of ordinary returns). Plain recursion is slow: 3.7 ns per level at d10 and 7.4 ns at d50, against 1.7 and 0.4 ns on HotSpot, which inlines recursion. The jump from d10 to d50 may come from return-address-stack overflow; not analyzed. Wide max values: re-measure.

### 3.6 Thread allocation scaling (`raw/threadalloc.txt`, 25,000,000 16-byte allocations per thread; load 34.9)

Wall ms (ideal scaling keeps it flat):

| Threads | -O2 (10 runs) | -O0 (5 runs) | JVM (5 runs) |
|---|---|---|---|
| 1 | 137.6 (121.2-161.9) | 522.9 (488.4-651.4) | 141.1 (135.2-700.2) |
| 2 | 145.8 (138.8-171.5) | 624.1 (523.9-1,215) | 979.2 (879.5-1,416), unreliable |
| 4 | 154.3 (150.4-169.3) | 658.2 (605.9-1,085) | 1,026 (215.1-1,169), unreliable |
| 8 | 214.1 (199.7-248.2) | 827.8 (766.6-2,094) | 236.2 (214.3-349.5) |

The JVM runs at 2 and 4 threads are bimodal (about 0.2 s or about 1 s), most likely JIT compilation delayed by load; do not use them. GC logs (-O2, one run each): 1 thread, 11 young collections, 4.6 ms of 160.6 ms; 8 threads, 96 young collections, 38.0 ms of 241.5 ms (15.7% of wall time with all threads stopped). Re-measure.

### 3.7 Thread overhead (`raw/threadoverhead*`; N parked threads held 300 ms; load 48.2)

| N | -O2 µs per thread start | JVM µs per thread start | -O2 peak RSS KiB | JVM peak RSS KiB |
|---|---|---|---|---|
| 0 | - | - | 13,264 | 49,600 |
| 100 | 25.37 (22.95-31.79) | 171.4 (109.7-611.6) | 16,160 | 53,056 |
| 1,000 | 14.72 (10.13-35.76) | 43.48 (29.8-965) | 48,928 | 107,352 |

Memory per thread (robust): 29.0 KiB (N=100) and 35.7 KiB (N=1,000) for Spacebound, 34.6 and 57.8 KiB for HotSpot. Start times: re-measure.

### 3.8 Object sizes and identity hash (`raw/headersize-*.txt`, robust)

Bytes per object (Spacebound: change of used heap across `System.gc()` with 1,000,000 objects; identical at -O0 and -O2. HotSpot: `jmap -histo:live` bytes per instance, compressed references and class pointers):

| Shape | Spacebound | HotSpot |
|---|---|---|
| `new Object()` | 16 | 16 |
| `{int}` | 16 | 16 |
| `{long}` | 16 | 24 |
| `{Object}` | 16 | 16 |
| `{Object, Object}` | 32 | 24 |
| `{int; Object×3}` (HashMap.Node shape) | 48 | 32 |
| `{byte, long, byte, long}` | 48 | 32 |
| `Integer` (outside the cache) | 16 | 16 |
| `String` of 5 ASCII chars | 32 | 48 (24 + 24 byte[]) |
| `int[0]` / `int[4]` | 16 / 32 | 16 / 32 (sum consistent) |
| `byte[5]` | 32 | 24 |
| `Object[2]` | 32 | 24 |
| Identity hash: distinct values of the low 4 bits over 4,096 new objects | **1 of 16** (all 4,096 zero) | 16 of 16 (254 zero) |

### 3.9 Monitors (`raw/monitors*.txt`; 5,000,000 lock/unlock per thread, each thread on its own object; load 60-65)

| Case | -O2 (10 runs) | -O0 (5 runs) | JVM (5 runs) |
|---|---|---|---|
| single thread, ns per lock | 18.45 (17.2-32.8) | 31 (25.4-33.8) | 6.3 (5.5-7.5) |
| 1 thread, private object, ns per lock | 18.65 (17.3-24.6) | 31.6 (26.7-36.4) | 5.9 (5.3-6.8) |
| 2 threads | 140.7 (78.6-231.6) | 126.8 (100.6-153.7) | 6.7 (6-10.2) |
| 4 threads | 291.8 (150.6-407) | 332.6 (313.2-391.8) | 6.3 (6-8) |
| 8 threads | 763.2 (421.4-889.1) | 833.1 (806.9-866) | 7.1 (6.3-12.3) |
| first lock of each of 1,000,000 objects, ns | 131.6 (119.6-359.6) | 290 (235.5-443) | 6.2 (5.8-6.5) |
| peak RSS with 1M objects locked once vs never (5 runs, robust) | 209,872 vs 35,920 KiB (+178 B per object) | - | 78,608 vs 78,736 KiB (no difference) |

The load was highest during this section, but HotSpot ran under the same load and stayed flat, so the collapse with thread count is not a load artifact. Absolute values: re-measure.

### 3.10 Strings (`raw/strings.txt`; 20,000 repetitions; load 26.4)

| Case | -O2 (20 runs) | -O0 (10 runs) | JVM (10 runs) | -O2 / JVM |
|---|---|---|---|---|
| `charAt`, 1,000 ASCII units, ns per char | 2.458 (1.996-4.229) | 6.594 (5.886-8.34) | 0.872 (0.78-1.596) | 2.8 |
| `charAt`, 1,000 units, half `é`, sequential | 9.38 (7.656-19.92) | 26.89 (24.99-44.67) | 0.768 (0.677-0.869) | 12.2 |
| `charAt`, 100,000 non-ASCII units, backwards, stride 97 | 76.64 (49.29-195.3) | 146.5 (123.3-299.2) | 3.287 (3.072-10.32) | 23.3 |
| `length()` of the non-ASCII string, ns per call | 1.312 (1.192-3.841) | 4.145 (3.588-6.295) | 0.283 (0.24-0.808) | 4.6 |
| `StringBuilder.append(char)`, ns per char | 4.097 (2.975-14.8) | 10.59 (9.18-19.82) | 1.569 (1.417-4.748) | 2.6 |

Re-measure.

### 3.11 Stack depth before `StackOverflowError` (`raw/stackdepth-*.txt`, single runs, robust)

| Thread | -O0 | -O2 | JVM |
|---|---|---|---|
| main | 74,095 | 259,340 | 23,130 |
| new `Thread`, default stack | 4,202 | 14,713 | 27,450 |
| new `Thread` with `stackSize` = 8 MiB | 4,202 | 14,713 | 114,832 |

(8 MiB − 64 KiB) / 74,095 = 112 bytes per frame on the main thread; (512 KiB − 64 KiB) / 4,202 = 109 bytes per frame on a worker. Worker threads therefore have the 512 KiB macOS default stack.

## 4. Findings

Severity: P0 crash or data loss in common use; P1 large performance or correctness effect on many programs; P2 significant for specific workloads; P3 minor or hygiene. Evidence classes: *execution* (measured in `bench/raw`), *source* (read in code), *hypothesis* (reasoned, not yet tested). No profiler output was available.

### RT-001: One process-wide mutex serializes every monitor enter and exit

- **Severity** P1. **Confidence** high. **Evidence** execution + source.
- **Where**: `runtime/spacebound_runtime.c:10945-10996` (table and `spacebound_monitors_mu`), `11255-11284` (enter), `11296-11317` (exit looks the node up again through the same mutex), GC walks at `33537-33545, 33556-33567, 33669-33683`.
- **Facts**: per synchronized region, 2 lookups under the global mutex plus 2 node-mutex lock/unlock pairs. Nodes are `calloc`ed on first lock and kept while the object lives.
- **Measured** (§3.9): 18.65 ns per uncontended lock with one thread, 140.7 / 291.8 / 763.2 ns with 2 / 4 / 8 threads on private objects (41× at 8 threads), while HotSpot stays at 5.9-7.1 ns in the same session. First lock of an object 131.6 vs 6.2 ns. 178 bytes per locked object for its lifetime.
- **Impact**: multi-threaded code using `synchronized` on unshared objects (StringBuffer, Vector, Hashtable, `Collections.synchronized*`, JDK internals, application locks) serializes on one lock. Each collection walks the table three times and pins every object that was ever locked.
- **Recommended change**: (1) stripe the table into, say, 256 independently locked segments chosen by `address_hash` (`spacebound_runtime.c:712-716`); node semantics stay the same. (2) Add a per-thread stack of (object, node) for held monitors, so `monitorexit` and recursive `monitorenter` skip the table. (3) Free nodes with no owner, no users and no waiters at collections, so memory stays bounded. A thin-lock bit in the header is only worth it as part of a header redesign (§5).
- **Verify without breaking semantics**: Monitors benchmark (8-thread cost within about 2× of 1 thread); wait/notify/notifyAll fairness, interrupt during `wait`, `IllegalMonitorStateException`, `Thread.holdsLock`, reentrancy depth; `scripts/check-gc.sh` (GcThreads) with `SPACEBOUND_GC_STRESS`: every object with a node must stay pinned (`sb_gc_pin_keys` must cover every segment) and owned or contended nodes must keep their object marked (`spacebound_runtime.c:33537-33545`); management code that iterates the table (`spacebound_runtime.c:11235-11247`) must iterate all segments; the lock-stack fast path needs acquire on enter and release on exit.

### RT-002: Default and `--dev` builds run the collector and the runtime at `-O0`

- **Severity** P1. **Confidence** high. **Evidence** execution + source.
- **Where**: `Sources/Driver/OptimizationLevel.swift:18-23` (default and dev profiles use `-O0`), `58-67` (`.none` → C flags `-O0`); `Build.swift:1495-1498, 1729-1737` (runtime object compiled with the request's level); `ObjectCompiler.swift:37-41, 86`.
- **Measured**: LiveSet young pause median 23.6-34.0 ms at -O0 vs 7.2-18.8 ms at -O2, 3.3× in the least-loaded runs (pauses run only runtime code); 82.3 G vs 34.0 G instructions for the whole program (generated code included); monitors 31 vs 18.45 ns; ASCII `charAt` 6.59 vs 2.46 ns.
- **Impact**: a build without `--release` (the default) collects about 3× slower and runs every runtime function (allocation slow path, strings, monitors, formatting, collections hooks) unoptimized.
- **Recommended change**: compile `spacebound_runtime.c` and the launcher with the `-O2` C flags in every profile (keep `-O0` for generated modules if build speed matters). The object cache keys include the flags (`ObjectCompiler.swift:45-52`), so the extra `-O2` compile happens once per runtime version per cache. A prebuilt runtime object per target is an alternative.
- **Status (working tree on `da376b6`): fixed.** The runtime object is compiled with the `-O2` C flags in every profile and level (`ObjectCompiler.Language.runtime`); generated modules and the launcher still follow `-O`. Measured with default-profile builds (`bench/rt002.sh`, `bench/raw/rt002.txt`): LiveSet young pause median 19.5-19.8 ms → 5.8-5.9 ms and full 55 → 18.2-18.8 ms (3 runs each); `charAt` ASCII 5.72 → 4.20 ns, non-ASCII 23.1 → 8.2 ns; `StringBuilder.append(char)` 8.3 → 5.3 ns; an uncontended monitor 23.2 → 18.0 ns. Contended monitors with 4 and 8 threads are unchanged (RT-001's global mutex). Cost: the runtime compile takes 2.65 s instead of 0.43 s, once per runtime in a cache, so a cold-cache build of Hello takes 3.4 s instead of 0.82 s and every `--no-cache` build 3.2 s instead of 0.76 s; a build with a warm cache is unchanged (0.22 s). `-O1` would cost 2.1 s. `check-gc`, `check-core`, `check-jvm` and `swift test` pass.
- **Verify**: `scripts/check-opt-levels.sh` and `scripts/check-gc.sh` with -O0 modules and an -O2 runtime; stack traces through runtime frames (frame pointers are kept at -O2, `OptimizationLevel.swift:59-63`); first build with a cold cache (cost of one -O2 compile of a 1.2 MB C file, not measured here).

### RT-003: Identity hash codes are addresses, so their low 4 bits are always zero

- **Severity** P1. **Confidence** high for the bit pattern, medium for the size of the slowdown (not measured end to end). **Evidence** execution (bits) + source (consequence through the JDK's own `HashMap`).
- **Where**: `runtime/spacebound_runtime.c:2482-2492` (`return (int)((uintptr_t)obj & 0x7fffffffu)`); cells are 16-byte aligned (`sb_gc.h:204`); class metadata is 8-byte aligned static data.
- **Measured** (§3.8): 4,096 identity hashes of fresh objects all have zero low 4 bits, at -O0 and -O2; HotSpot uses all 16 values.
- **Impact (derived)**: `HashMap` and `ConcurrentHashMap` (compiled from JDK bytecode) index with `(h ^ h>>>16) & (n-1)`. With h's low 4 bits zero, index bits 0-3 come from address bits 16-19 alone, so keys allocated within the same 64 KiB use at most n/16 buckets. Example: 1,000 consecutive `new Object()` keys in a 2,048-bucket table can reach at most 128 buckets, about 8 keys per bucket, which treeifies bins. This hits every key class that does not override `hashCode`, every enum key (`Enum.hashCode` is identity), `Thread` keys, and `Class` keys (class metadata is 8-byte aligned static data, so the low 3 bits are zero). `IdentityHashMap`'s probe start `(h<<1)-(h<<8)` clusters the same way.
- **Recommended change**: return a mix of the stable address, for example `(int)((((uintptr_t)obj >> 3) * 0x9E3779B97F4A7C15ull) >> 33)`, the same idea as the runtime's own `address_hash` (`spacebound_runtime.c:712-716`). Keep `sb_gc_stay`, which is what makes the address, and therefore the hash, permanent.
- **Status (working tree on `a398015`): fixed.** `address_identity_hash` returns `(int)(((addr >> 3) * 0x9E3779B97F4A7C15) >> 33)`, 31 bits and never negative like HotSpot's, for `Object.hashCode`, `System.identityHashCode` and the hash of a native-callback proxy. The address still stays (`sb_gc_stay`), so the hash is stable. New fixture `fixtures/core/src/IdentityHashes.java` in `scripts/check-core.sh`, also under GC stress: the low 4 bits spread, most of 8192 buckets used by 4096 keys, hashes unchanged after moves, enum and `Class` keys. Measured with `bench/HashSpread.java` (`bench/raw/rt003.txt`, `--release` builds): buckets used by 200,000 fresh keys 63,488 → 168,523 of 524,288 (HotSpot 166,376); a random-order `HashMap.get`, median of 5 alternating runs on a loaded host: 51.0 → 37.7 ns at 200,000 keys and 197.9 → 114.9 ns at 2,000,000 keys (`IdentityHashMap` 30.2 → 26.9 and 107.0 → 78.3 ns); 13 → 9 ns at 1,000 keys. With consecutive keys the address hash was sometimes faster, because the keys of neighboring buckets were neighbors in memory. `swift test`, `check-core`, `check-jvm`, `check-gc`, `check-enums`, `check-classes`, `check-reflection`, and with Corretto 21 `check-javabase` and `check-serialization` pass.
- **Verify**: HeaderSize identity line (expect about 16 of 16); a `HashSet<Object>`, `HashMap<SomeEnum,…>` and `IdentityHashMap` get/put benchmark against HotSpot; stability: hash an object, force moves with `SPACEBOUND_GC_STRESS`, hash again (fixture GcMoves); hashes of stack-allocated objects stay stable within their lifetime; default `toString` keeps its `Class@hex` form (no fixture can depend on the value, which is arbitrary on the JVM too).

### GC-001: The 32 MiB trigger is fixed and a young collection costs much more than its survivors

- **Severity** P1. **Confidence** high for the measured cost, medium for which internal step dominates. **Evidence** execution + source.
- **Where**: `sb_gc.h:244-245, 1558-1560` (constant trigger); per-collection work in `sb_gc.h:843-866, 1465-1469, 1053-1058, 1125-1151` and `spacebound_runtime.c:33496-33684` (see GC-002, GC-003).
- **Measured** (§3.3): LiveSet at -O2: 98 young collections at 7.2-7.3 ms (median, runs 1-2) while each keeps about 0.5 MB; GC = 55% of wall time, 0.76 of 1.33 CPU seconds, 16.0 G of 34.0 G instructions. HotSpot G1: 9 young pauses totalling 31-35 ms, churn 5.8-6.6 ns per allocation vs 13.4-13.7 ns. The trade-off in the other direction: 224 MB peak RSS vs 1,092-1,327 MB on HotSpot.
- **Impact**: programs with a large and changing live set (servers, caches, in-memory indexes) spend about half their time collecting, and the collection rate stays at one per 32 MiB however large the heap. The small nursery is good for cache locality when almost nothing survives (AllocLoop: GC under 2% of time).
- **Recommended change**: make the trigger grow with the heap, for example max(32 MiB, live/4), or a GOGC-like target, with an environment override for tuning; keep the full-collection rule and stress-mode behavior. Then reduce the fixed per-collection work (GC-002, GC-003).
- **Status (working tree on `8cdd23f`): fixed, for the trigger.** After each collection the threshold becomes 50% of what survived, at least 32 MiB; `SPACEBOUND_GC_PERCENT=N` sets the percentage and `0` restores the fixed 32 MiB. The full-collection rule, stress mode and the memory that the heap keeps (`sb_gc_return_memory` follows the threshold) are unchanged. Measured with `bench/gc001.sh` (`bench/raw/gc001.txt`, `--release` builds, 3 rounds on a host with load average 8-12):

  | Program | Young collections | GC time | Wall time | Peak RSS |
  |---|---|---|---|---|
  | LiveSet 1M, update | 98 → 47 | 0.66-0.84 → 0.50-1.02 s | 1.25-1.50 → 1.15-2.69 s | 224 → 274 MiB |
  | LiveSet 1M, static | 98 → 54 | 0.32-0.48 → 0.23-0.30 s | 0.88-1.23 → 0.84-0.94 s | 176 → 202 MiB |
  | LiveSet 5M, update | 109 → 16 | 2.18-3.23 → 0.77-0.82 s | 3.35-5.24 → 1.57-1.64 s | 682 → 990 MiB |
  | AllocLoop escape24 | 95 → 95 | 0.02-0.03 s | unchanged | 48 MiB |

  Young pauses get longer (5M: median 19-25 → 34-43 ms) because each collects more garbage, and peak RSS grows by up to half the live set; HotSpot G1 used 1,092-1,327 MB for LiveSet 1M. The Spring Boot fixture keeps less than 64 MiB live, so nothing changes for it (13-14 young collections, 0.05 s, 177 MiB over 20,000 requests, either setting). `check-gc` (peak 101 MB against its 260 MB limit), `check-core`, `check-jvm` and `check-javabase` pass. GC-002 and GC-003 (the fixed work per collection) remain.
- **Verify**: LiveSet in update and `static` modes (collections, pause distribution, CPU, RSS), AllocLoop (no regression), `scripts/check-gc.sh` including the AllocDrop peak-memory limit of 260 MB (`scripts/check-gc.sh:13, 85-95`) and the stress and verify modes.

### GC-002: A young collection that moves objects scans roots and dirty cards twice

- **Severity** P2. **Confidence** medium. **Evidence** source (cost not measured).
- **Where**: `sb_gc.h:1053-1058` (`sb_gc_mark_places` and `sb_gc_update_objects` with `sb_gc_updating`), `1392-1405` (`sb_gc_mark_places` runs `sb_gc_mark_from_old`, i.e. all dirty cards and all live REFS/STRUCT/NATIVE objects, again), `935-959`.
- **Measured context**: every LiveSet young collection moved objects (9,920-16,120 per young collection), so every one paid the second pass.
- **Recommended change**: while marking a young collection, record the old places that pointed into chunks that later empty (a per-collection remembered list), and correct only those instead of rescanning cards and runtime structs.
- **Verify**: measure first with `SPACEBOUND_GC_MOVE=0 SPACEBOUND_GC_LOG=1 /usr/bin/time -l <liveset-O2> 1000000 100000000` against the default; correctness with fixture GcMoves under `SPACEBOUND_GC_STRESS=…` (moves everything movable) and `SPACEBOUND_GC_VERIFY=1`.
- **Status (branch `audit/gc-heap`, commit `2b27561` on GC-004): fixed.** While a young collection that may move marks, `sb_gc_visit` appends each slot it finds outside draining to `sb_gc_remembered` when the target's chunk has `live == 0` (it can only leave if it holds new objects); old weak references record their referent and queue slots. The young update in `sb_gc_move` then corrects those slots, the objects that draining scanned (`sb_gc_scanned`, `sb_gc_update_objects()`) and the weak tables (`sb_gc_visit_weak()`), and no longer reruns `sb_gc_mark_places()` (roots, cards, REFS/STRUCT/NATIVE rescan). A full collection keeps the old path. Under `SPACEBOUND_GC_VERIFY` the old full update also runs afterwards and aborts on any slot that the new one left stale. `gc_test.c` checks, with the verify pass on, that a young update corrects an old REFS buffer, an old STRUCT object and a carded old object that point at moved young objects, and the weak tables. Measured with `bench/gc002.sh` (`bench/raw/gc002.txt`, `--release` builds of `d287c27` and this commit, 5 alternating rounds under heavy parallel load from other streams, load average 57-86, so differences under about 10% are noise): LiveSet 5M young pause median 57.1 → 53.8 ms, update phase median 22.8 → 17.6 ms, move 9.7 → 8.4 ms; LiveSet 1M with moving: young median 11.4 → 12.1 ms and update 4.05 → 4.03 ms, unchanged, because in LiveSet the update phase is spent on the moved objects themselves (`sb_gc_update_objects`) and its old roots, cards and runtime objects are few (cards 0.2-0.5 ms, rescan 0); static mode (no moving) unchanged. Peak RSS unchanged (224-226 MiB at 1M, 854-864 MiB at 5M). AllocLoop is not affected by this change; its numbers in the raw file (escape16 11.7 vs 8.4 ns, escape24 13.0 vs 10.4 ns median) only show the load. The saving is the second roots/cards/REFS/STRUCT/NATIVE pass of a moving young collection, so it grows with the number of old roots, dirty cards and runtime objects; LiveSet has few of those. `gc_test`, `check-gc` (stress and verify, GcMoves at stress 20000), `check-opt-levels.sh gc core jvm` (only the known StackSlots `cleared=false` at -O2 differs) and `swift test` pass on macOS; Linux arm64 is covered by the GC-003 commit's `linux-check.sh` run.

### GC-003: Young collections do work proportional to the whole heap and to runtime tables

- **Severity** P2. **Confidence** medium. **Evidence** source; hypothesis for the size of the effect.
- **Where**: `sb_gc.h:1465-1469` (pin bitmaps of every chunk cleared, 1 bit per 16-byte cell), `849-865` (every chunk's cards read; every live REFS/STRUCT/NATIVE object rescanned), `1125-1151` (sweep visits every chunk and clears its cards); `spacebound_runtime.c:33509-33513` (16,384 reflect-memo buckets), `33537-33567, 33669-33683` (monitor table), `33569-33583, 33638-33666` (exception records, intern table). Reflection objects, proxies, annotations, VarHandles and Patterns are STRUCT objects (`spacebound_runtime.c:17013-17049, 17824, 18354, 26281, 29918`) scanned conservatively at every collection.
- **Impact (estimate, not measured)**: for a 4 GB heap of small objects, about 32 MB of bitmap clearing and 4 MB of card reads and clears per young collection, every 32 MiB of allocation; reflection-heavy frameworks rescan all reflection objects every time.
- **Recommended change**: per-chunk summary flags (any pins set, any card dirty) to skip clean chunks; track STRUCT/REFS objects written since the last collection instead of rescanning all of them (`sb_gc_touch` already exists, `docs/garbage-collection.md:45`); generation-aware lists for monitor and exception records.
- **Verify**: LiveSet `static` mode at 1M, 5M and 20M entries (young pause against live size); a reflection-heavy fixture (for example `fixtures/spring`) with `SPACEBOUND_GC_LOG=1`; `scripts/check-gc.sh`.
- **Status (branch `audit/gc-heap` on GC-002): partly fixed; the REFS/STRUCT/NATIVE rescan stays, by the decision gate.** Chunks have a `pinned` flag (set by `sb_gc_pin_cell`) and only flagged pin bitmaps are cleared; `sb_gc_scan_cards` flags chunks with a dirty card and a young sweep cleans cards only for those and for chunks with new objects (a full sweep cleans all); the first loop of `sb_gc_move` skips chunks with neither live nor new objects. Reflect memos, monitors, exception records and the intern table keep a list of the entries added since the last collection (an exception record is listed again when the runtime writes to it: message, cause, trace, suppressed), and a young collection looks only at those lists for roots, key pins, weak marking and clearing, and the update after moving (`sb_gc_young_tables()`); old entries refer to old objects, which a young collection neither frees nor moves. Under `SPACEBOUND_GC_VERIFY` the checks still walk the whole tables. New fixture `fixtures/gc/src/GcTables.java` in `check-gc` (also under stress 97 without verify): an old exception given a new cause and new suppressed exceptions that only its record holds, many short-lived exceptions, interned strings, monitors and reflection members across collections; with the re-listing of written records removed it fails in all three modes (wrong messages, a verify abort, wrong suppressed list). `gc_test.c` checks that a young collection cleans the dirty cards it read and that a pin lasts for one collection. Measured with `bench/gc003.sh` (`bench/raw/gc003.txt`, `--release` builds of `2b27561` and this commit, 5 rounds under parallel load from other streams, load average 3.8-14.4, phase log `SPACEBOUND_GC_LOG=2`; medians over rounds): the `fixtures/spring` programs (about 140) that `check-spring` builds, run as its gc-stress check does (`SPACEBOUND_GC_STRESS=50`, about 230,000 young collections per round), young time in total 16.6 → 10.6 s (-36%), of which roots 6.3 → 4.2 s, weak 2.9 → 0.03 s and move (key pins) 2.2 → 0.8 s; rescan is 0.09 s, 0.5-0.8% of it. LiveSet static young pause median 1M 3.5 → 3.9 ms, 5M 14.7 → 15.8 ms, 20M 36.7 → 36.6 ms, LiveSet 1M with moving 8.9 → 8.8 ms: unchanged within noise, because LiveSet has few table entries and pins and its young pauses are draining (3.1-31.7 ms) and, at 20M, reading the cards of every chunk with old objects (4.4 ms, still done). New `bench/StructHeavy.java` (keeps N Method/Field objects and Patterns, then makes 24-byte garbage, interning and throwing now and then): young median 1M 15.0 → 15.6 ms and 100k 1.87 → 1.83 ms, unchanged; the weak phase drops 0.10 → 0.01 ms. **Decision gate:** the REFS/STRUCT/NATIVE rescan is 12.5-13.1 ms, 83-84% of the median young pause, at 1M structs and 68-71% at 100k (LiveSet 0%, the `fixtures/spring` programs 0.5-0.8%), above the 25% limit, so STRUCT objects are not carded here; that is the remaining part of this finding and needs a decision. Peak RSS unchanged. AllocLoop: `gc003.sh` runs the old build first in every round and showed 5.69 → 6.45 / 7.28 → 8.08 ns (escape16 / escape24); 7 passes alternating the order (appended to the raw file) give 6.19 → 5.95 and 7.63 → 7.45 ns, so no regression. Suites: on macOS `gc_test`, `check-gc` (stress and verify; AllocDrop peak 103 MB), `check-reflection`, `check-core`, `swift test`, `check-opt-levels.sh gc` (only the known StackSlots `cleared=false` at -O2 differs) and `check-spring` (the same failures as `2b27561`: 14 builds with the known `java.io.Console` link error, Channels pipe EAGAIN, Processes, SystemFigures and AllLanguages-once); on Linux arm64 (`scripts/linux-check.sh`) `check-gc` and `check-reflection`.

### GC-004: 16-byte size-class steps and 8-byte references make reference-heavy objects 25-50% larger than on HotSpot

- **Severity** P2. **Confidence** high. **Evidence** execution + source.
- **Where**: `sb_gc.h:75, 204-209, 374-388`; `Layout.swift:1792-1847` (8-byte references, declaration order).
- **Measured** (§3.8): `{Object,Object}` 32 vs 24 bytes; HashMap.Node shape 48 vs 32; `{byte,long,byte,long}` 48 vs 32; `byte[5]` 32 vs 24; `Object[2]` 32 vs 24. Spacebound is smaller for `{long}` (16 vs 24) and short strings (32 vs 48). LiveSet's live heap after `System.gc()` is 107.6 MB vs 85.8 MB (+25%).
- **Recommended change**: add 24-, 40- and 56-byte classes and make the class lookup table 8-byte granular (the bitmaps are sized for 16-byte cells, so larger cells fit, and cell lookup already divides by the cell size, `sb_gc.h:570-586`). Optionally order fields by size inside each class; offsets are compiler-computed, so `Unsafe.objectFieldOffset` stays right, but offsets the runtime hard-codes (Enum, Thread, boxes, Reference) must stay fixed.
- **Verify**: HeaderSize (expect 24 / 40 / 40 / 24 / 24 for the rows above), LiveSet `used_after_gc_mb`, AllocLoop escape24, `scripts/check-gc.sh` stress and verify; audit any runtime code that assumes 16-byte object alignment (none found in this reading, which was not exhaustive).
- **Status (branch `audit/gc-heap` on `f5ef392`): fixed, without field reordering.** `sb_gc_sizes` has 24-, 40- and 56-byte classes (63 classes) and `sb_gc_classes` maps sizes in 8-byte steps (`SB_GC_CLASS_STEP`); the bitmaps stay sized for 16-byte cells, which the new classes need no more of. Cells are now 8-byte aligned. Audit: no runtime or generated code needs 16-byte alignment of heap objects (no `align 16` in the IR, no tag bits above bit 2, no 16-byte types in heap structs); `address_hash` now drops 3 low bits instead of 4 and the identity-hash comment says 8; `sb_gc_empty_caches` keeps `n < 64` because a run never crosses a word of `used`. `gc_test.c` checks every size 1..32768 against the smallest class that holds it, and that 8..64-byte objects take cells of their own size. Measured with `bench/gc004.sh` (`bench/raw/gc004.txt`, `--release` builds of `f5ef392` and this commit, 5 alternating rounds under parallel load from other streams, load average 6.6-7.4): HeaderSize at -O2 and -O0, `{Object,Object}` 32 → 24, HashMap.Node shape 48 → 40, `{byte,long,byte,long}` 48 → 40, `byte[5]` 32 → 24, every other row unchanged; `Object[2]` stays 32, not the 24 the Verify line expected, because the array header is 16 bytes (class, length, 4 bytes reserved) and 16 + 16 is already a class. LiveSet 1M `used_after_gc_mb` 107.6 → 92.4 (-14%), peak RSS 268.7 → 224.1 MiB (update) and 197.7 → 171.1 MiB (static), young collections 49 → 44 and 58 → 51, young pause median unchanged (7.6-8.3 vs 8.0-8.6 ms update, 3.0-3.3 vs 3.0-3.2 ms static). AllocLoop median ns per allocation escape24 7.97 → 7.93, escape16 6.46 → 6.15 (no regression). Cost: the thread cache grows by 3 × 5 kinds of run and range entries (600 bytes per thread). `swift test`, `gc_test` and `check-gc` (stress and verify) pass. The other suites (`check-core`, `check-reflection`, `check-spring`, `check-opt-levels.sh gc`, `swift test`, and `check-gc` and `check-reflection` on Linux arm64) were run on the GC-003 commit, which contains this change; see the GC-003 Status.

### GC-005: Heap exhaustion exits the process; no heap cap; soft references are never cleared

- **Severity** P2. **Confidence** high. **Evidence** source.
- **Where**: `spacebound_runtime.c:789-795`; `sb_gc.h:1572-1590` (two attempts, then NULL), `593, 1044, 1417`; `Layout.swift:1871-1886`; `docs/garbage-collection.md:23`.
- **Impact**: no `catch (OutOfMemoryError)` recovery, no `-Xmx`-like cap (in a container the OS kills the process instead), `SoftReference` caches never shrink.
- **Recommended change**: an optional limit (environment variable or build flag) checked when chunks are mapped. When it is exceeded after a full collection: clear soft references, collect again, then report `OutOfMemoryError`. Throwing it needs either a pending check after `spacebound_alloc` (none today, `Codegen.swift:7176-7178`) or an emergency reserve so allocation succeeds and the pending check after the constructor call unwinds. A first step that needs no codegen change: print a JVM-style `java.lang.OutOfMemoryError` message and exit, as `-XX:+ExitOnOutOfMemoryError` does.
- **Verify**: a fixture that allocates past a configured limit and catches the error; a SoftReference cache fixture; `scripts/check-gc.sh`.
- **Status (branch `audit/gc005` on `63042b6`): fixed.** `emitNew` checks for a pending exception right after the `spacebound_alloc` + class store (heap objects, runtime boxes, `Object`, `spacebound_thread_new`, the `new String` placeholder; not stack objects), so an `OutOfMemoryError` unwinds before the constructor runs; `newarray`/`anewarray` call new `spacebound_newarray`/`spacebound_anewarray`, which return NULL with the error pending instead of memory past `SPACEBOUND_MAX_HEAP`. The runtime's allocation fast path now tests one global (`!p || sb_gc_alarm`) instead of two thread-locals and `sb_gc_over_heap_limit()` per allocation. Soft references get their own `gc_refs` flag (`softReferenceFlag`/`SPACEBOUND_GC_REFS_SOFT`) and stay strong except in the extra full collection (`sb_gc_collect_soft`) that runs before giving up, both for the heap limit and when `mmap` fails. An emergency reserve of 8 untouched chunks is mapped at start; on real exhaustion 6 become heap and 2 are unmapped for malloc, the allocation succeeds and the error is thrown; it is re-mapped after a later collection, from 9 free chunks' address space when the system maps nothing more (`ulimit -v`). Where nothing can be thrown (mid-collection, a runtime allocation with no memory at all) the process prints `Terminating due to java.lang.OutOfMemoryError: Java heap space` and exits 3 (HotSpot `-XX:+ExitOnOutOfMemoryError` style). `SPACEBOUND_MAX_HEAP` keeps its name. Before → after with `SPACEBOUND_MAX_HEAP=64M` (`bench/raw/gc005.txt`): `fixtures/gc/src/OutOfMemory.java` printed `constructed == returned false` (the constructor ran for the object that threw) → matches `java -Xmx64m`; `SoftCache.java` died with an uncaught `OutOfMemoryError` → matches the JVM (soft entries cleared, queue enqueued, refill works). Cost, `bench/gc005.sh` (old = `63042b6`, `--release` compilers, 7 alternating rounds under parallel load, load average 29-76, so wall times are noisy): instructions retired per allocation (10^8 minus 10^7 runs, load-independent) AllocLoop escape16 337.3 → 305.8 at -O0 and 181.3 → 160.8 at -O2, escape24 377.6 → 346.1 and 221.4 → 198.9; wall medians AllocLoop escape16 -O2 9.46 → 11.19 ns in that run, rerun at load 15 with 9 alternating runs 6.36 → 5.70 ns (-10.4%); Calls changes are within noise (-25% to +24% at load 29-76, no `new` in the loops). `OutOfMemory` at -O2 takes 0.18-0.34 s. New `gc_test.c` case `test_exhaustion` (test-only mapping limit `SB_GC_TESTING`: limit flag, reserve release, allocation failure, re-map from free chunks, may-fail allocation past the limit). `scripts/check-gc.sh` runs both fixtures under `SPACEBOUND_MAX_HEAP=64m` against `java -Xmx64m` (SoftCache also with stress+verify) and on Linux `OutOfMemory` under `ulimit -v 393216` without a heap limit. Passing: `swift test`; `check-opt-levels.sh gc core jvm` on macOS arm64 and `check-opt-levels.sh gc` on Linux arm64 (`scripts/linux-check.sh`), all except the known StackSlots `cleared=false` at -O2; `--java-ir --release` builds of both fixtures match the JVM; AllocDrop peak 102 MB (macOS), 78 MB (Linux). `check-javabase` (Interrupts, java.io.Console link errors) and `check-phase8` (`clean`, `clean-default`, `no-cache`) fail identically at -O0/-O2 and, for phase8, also with the `63042b6` compiler. Open: constructor-reference lambdas (`Codegen.swift` lambda `.constructor` site) and runtime helpers that allocate then continue still run code before the pending error is seen; once any thread has hit exhaustion, `sb_gc_alarm` stays set and every allocation takes the noinline `alloc_exhausted` check.

### GC-006: Documentation, comment and tooling drift

- **Severity** P3. **Confidence** high. **Evidence** source.
- `sb_gc.h:1-2` says "non-moving"; the collector moves (`sb_gc.h:38-48, 961-1068`).
- `docs/garbage-collection.md:12` says a young collection's cost follows its survivors (contradicted by §3.3); line 18 says there is no reference-handler thread (one starts lazily, `ReferenceMethods.java:9-26`); line 20 says method entry checks a flag (it compares the stack limit, `Codegen.swift:3107-3122`); line 23 says unreachable open files are closed (no file release hook found, `spacebound_runtime.c:33686-33700`; needs a test).
- Card-table constants are duplicated without a check: `Codegen.swift:129-130` and `sb_gc.h:173-175`.
- `bench/summarize.py:19` (audit tooling, not the product): the HotSpot pattern `Pause [^0-9]*?` cannot cross "G1 Evacuation Pause", so it reports only full pauses for G1 logs. §3 totals were computed with awk.
- **Recommended change**: fix the texts; add a compile-time or test check that the two card constants agree.

### GC-007: Collection is single-threaded and stops every thread

- **Severity** P3 (design trade-off). **Confidence** high. **Evidence** execution + source.
- **Where**: `sb_gc.h:1436-1505`.
- **Measured** (§3.6): the share of wall time spent in pauses rises from 2.9% with 1 allocating thread to 15.7% with 8, because the trigger is global and one thread marks while all wait.
- **Recommended change**: after GC-001, consider parallel marking of disjoint roots and cards (atomic mark bits and a shared gray list).
- **Verify**: ThreadAlloc 1-8 threads with `SPACEBOUND_GC_LOG=1`; `scripts/check-gc.sh`.

### RT-004: Worker threads get the platform default stack and `Thread(…, stackSize)` is ignored

- **Severity** P2. **Confidence** high. **Evidence** execution + source.
- **Where**: `spacebound_runtime.c:10789-10799` (`(void)stack_size;`), `10910` (`pthread_create(&t->pthread, NULL, …)`), `1149-1158`.
- **Measured** (§3.11): a new thread overflows after 4,202 frames at -O0 and 14,713 at -O2, against 27,450 on HotSpot; asking for 8 MiB changes nothing (HotSpot: 114,832). The per-frame arithmetic matches macOS's 512 KiB default for secondary threads. On Linux the default comes from the C library (glibc follows the stack rlimit, usually 8 MiB; musl uses 128 KiB), so the same program behaves differently per platform.
- **Impact**: code that recurses a few thousand levels on a worker or pool thread throws `StackOverflowError` where HotSpot does not, and the usual Java remedy has no effect.
- **Recommended change**: `pthread_attr_setstacksize(max(requested, default))` with a default at least as deep as HotSpot's (or 8 MiB, the usual glibc default), on every platform. Stacks are reserved address space; RSS grows only with use.
- **Verify**: StackDepth (worker at least as deep as HotSpot, 8 MiB request honored); ThreadOverhead RSS at 1,000 threads (should stay near 36 KiB per thread); `scripts/check-gc.sh` GcThreads (stacks are scanned only between the saved top and the base, `sb_gc.h:1357-1366`); update the 512 KiB window that `sb_gc_check_outside` assumes (`sb_gc.h:618-626`).
- **Status (branch `audit/rt004` on `63042b6`): fixed.** `spacebound_thread_start` creates every thread with `pthread_attr_setstacksize(max(requested, 8 MiB))`, at least `PTHREAD_STACK_MIN`, rounded up to the page size, capped at 1 TiB so that rounding cannot overflow; a request that cannot be mapped fails `pthread_create` and throws `OutOfMemoryError: unable to create native thread`, as on HotSpot. `Thread(group, task, name, stackSize[, inherit])` and `Thread.ofPlatform().stackSize(n)` store the request in the thread object (a new `stack_size` field; 0 or negative means the default, as HotSpot reads it). `sb_gc_check_outside` checks the real stack range of each thread (new `sb_gc_thread_t.stack_end`, set from `measure_stack` before the thread is visible to the collector) and keeps the 512 KiB window only when the bounds are unknown (`gc_test.c` threads). The main thread and threads that join from a library keep the stack they have. New fixture `fixtures/gc/src/ThreadStacks.java` in `scripts/check-gc.sh` (off, on, stress 1000 and 97 with verify): 5,000 allocating frames and 16,000 plain frames on default-size workers, 300,000 frames with a 64 MiB request through the constructor and through `Thread.Builder`, a caught `StackOverflowError` on a worker, four deep allocating workers at once. Its depths stay below HotSpot's interpreter limit with the default 2 MiB stack (17,647 frames of `plain` with `-Xint`; 20,000, as first planned, overflowed on the JVM under load before the JIT compiled the method), and 16,000 is beyond what the old code gave at `-O2` (14,713), so the fixture fails on `f5ef392` at both levels. Measured with `bench/rt004.sh` (`bench/raw/rt004.txt`; old = `f5ef392`, new = this branch, both release compilers; macOS under parallel load from other streams, load average 29-66; Linux in Docker with 4 CPUs): StackDepth worker frames, default / 8 MiB request / 64 MiB request, macOS `-O0` 4,203 / 4,203 / 4,203 → 74,420 / 74,420 / 598,708, `-O2` 14,713 / 14,713 / 14,713 → 260,473 / 260,473 / 2,095,481 (HotSpot 123,524 / 516,740 / 4,186,756; HotSpot's counts vary with how early C2 compiles and inlines the recursion, the audit run saw 27,450 for the default); Linux old already follows glibc's stack rlimit (8 MiB: `-O0` 86,500, `-O2` 173,001, 64 MiB request ignored) and drops to 4,580 / 9,161 with `ulimit -s 512`; new gives 86,500 / 173,001 by default and with `ulimit -s 512`, 698,169 / 1,396,340 with 64 MiB. A request of 8 MiB is no deeper than the default because the default is 8 MiB. ThreadOverhead at 1,000 threads (median of 7 alternating rounds on macOS, 5 on Linux): peak RSS per thread unchanged, macOS 35.3 → 35.4 KiB at `-O2` and 35.3 → 35.3 KiB at `-O0` (HotSpot 59.3), Linux 34.1 → 34.1 / 33.9 → 35.8 KiB (HotSpot 55.2; the `-O0` difference is within the run-to-run spread of 43.6-47.2 MiB); start time 14.1 → 14.1 µs per thread at `-O2` on macOS, 16.5 → 16.5 on Linux. Cost: 8 MiB of reserved address space per thread (8 GB for 1,000 threads), resident only as used; under Linux strict overcommit that would count against the commit limit, as glibc's own 8 MiB default already does. AllocLoop escape16 `-O2` median 8.50 → 8.08 ns (macOS, noise) and 3.42 → 3.41 ns (Linux). Passed: `swift test`, `check-gc` and `check-opt-levels.sh gc` on macOS and Linux arm64 (72 checks at `-O0`; at `-O2` only the known `StackSlots` `cleared=false` failure of the base), AllocDrop peak 78-102 MB; `check-javabase` at both levels on macOS shows only failures that `f5ef392` has too (`Interrupts` pipe case, `java.io.Console` link errors in `AesModes`, `XmlSignatures`, `ClassMetadata`, `RuntimeApis`). Not tested: musl.

### RT-005: String indexing goes through out-of-line calls and, for non-ASCII text, a position cache

- **Severity** P2. **Confidence** high. **Evidence** execution + source.
- **Where**: `Codegen.swift:8069, 8075`; `spacebound_runtime.c:3727-3742, 3989-4005`; `runtime/sb_text.h:80-136`.
- **Measured** (§3.10): ASCII `charAt` 2.8× HotSpot, non-ASCII sequential `charAt` 12×, strided non-ASCII 23×, `length()` 4.6×, `StringBuilder.append(char)` 2.6×. Short strings take a third less memory than on HotSpot.
- **Impact**: character-by-character parsers and scanners run 3-23× slower than on HotSpot.
- **Recommended change**: (1) inline the ASCII fast path in generated code: load `len` (offset 8) and `units` (offset 12); if equal and the index is in range, load `data[20 + i]`; otherwise call the runtime. Inline `length()` when `units` is not -1. (2) For non-ASCII strings that are indexed often, a Latin-1/UTF-16 storage choice at creation (as the JDK's coder) or a per-string UTF-16 copy. That touches every string function, so measure (1) first.
- **Verify**: StringOps; string parity suites (`scripts/check-core.sh`, `check-javabase.sh`, `check-phase5.sh`); supplementary characters and lone surrogates (a 4-byte sequence makes `units != len`, so the fast path never applies to them); `units` is written without synchronization (benign, same value), so the inline path must treat -1 as unknown.
- **Status (on `a16a22c`, after RT-006, GC-005, GC-002/3/4 and the Java IR default): fixed, both parts.** (1) Strings keep UTF-16 units as the JDK's compact strings do (`runtime/sb_string.h`): Latin-1 when every unit is below 0x100, else UTF-16, always in that canonical form, so `equals` is a byte compare; the length is a field, so there is no -1 state. Builders do the same (Latin-1 until a unit above 0xFF, as `AbstractStringBuilder`); `runtime/sb_text.h`, the UTF-8 position cache, is gone. The rest of the runtime reads strings only through accessors (`string_length`, `string_unit_at`, `string_copy_units`, `string_utf8`), and every producer ends in `string_finish` (the one place for RT-006's `sb_publish()`). `string_utf8` returns the value itself for ASCII and otherwise a heap copy of generalized UTF-8, cached per thread until the next collection; it allocates, so it is called before locks and `sb_gc_enter_safe`, and interning compares by content without allocating. (2) Generated code reads `length()` from the field and `charAt` in place when the index is in range (`Codegen.emitStringCharAt`; offsets in `StringLayout.swift`, checked against `sb_string.h` by `StringLayoutTests`); out of range still calls the runtime. Measured with `bench/rt005.sh` (`bench/raw/rt005.txt`, `--release`, 9 alternating runs, load average 4.5 on a host shared with other streams), old `63042b6` → new, HotSpot 21 in brackets: `charAt` ASCII 2.09 → 1.00 ns (0.63), half-`é` 7.87 → 0.99 ns (0.57), 100k-unit text read backwards 54.9 → 0.96 ns (2.21), `length()` 1.18 → 0.27 ns (0.27), `StringBuilder.append(char)` 3.35 → 2.05 ns (0.88). Heap bytes per String (`bench/StringMem.java`, cell only): 8 ASCII units 48 → 32 (HotSpot 48 for String + array), 64 units half `é` 128 → 96 (104), 64 CJK units 224 → 160 (168), 8 CJK 48 → 48 (56); the 4 bytes of struct padding after the units are no longer allocated. No cost elsewhere: AllocLoop escape16 5.84 → 5.87 ns, escape24 7.26 → 7.29 ns, LiveSet churn 517 → 515 ms, Calls unchanged. Behavior changes: `getBytes()` (default charset) writes `?` for a lone surrogate as the JDK does (it wrote the 3-byte sequence); `String(byte[], coder 1)` builds a UTF-16 String instead of throwing `InternalError` (`fixtures/phase5` Latin1Wide now expects the JVM's output); a byte that is not valid UTF-8 in text the runtime takes from C (file names, environment) becomes the unit of its value, so it goes back out as its 2-byte encoding instead of the same byte; `String.join` over a non-String `CharSequence` calls its `toString` once instead of twice; long non-ASCII constants in a concatenation recipe are split between characters (the runtime decodes each part). New fixture `fixtures/core/src/StringStorage.java` (in `check-core`, also under GC stress): supplementary characters, lone surrogates (equals, hash, compareTo, substring, getBytes, intern), Latin-1/UTF-16 boundaries, builder edits, concat, non-ASCII property keys and paths. `check-core`, `check-jvm`, `check-phase5`, `check-reflection`, `check-swift`, `check-gc` (AllocDrop peak 101/80 MB) and `check-java-ir` pass at -O0 and -O2 (`check-opt-levels`; gc differs only in the known StackSlots `cleared=false` at -O2); `check-javabase` and `check-serialization` fail exactly as on the base (ClassMetadata, RuntimeApis, XmlSignatures, AesModes, ObjectStreams, SerializationHooks do not link; Interrupts differs); `swift test` passes; `check-core` passes under ASan (runtime built with `-fsanitize=address` through a `--clang` wrapper) at -O0 and -O2, with and without GC stress. On Linux arm64 (`scripts/linux-check.sh`): `check-opt-levels core jvm phase5`, `check-gc` (AllocDrop peak 101 MB) and `StringLayoutTests` pass. Integrated on `a16a22c`: every String producer publishes once, through `string_finish` (RT-006's per-producer `string_publish` is gone; arrays, builders, boxes and threads keep their own fence); interning stays content-based and keeps GC-003's list of new entries. On that tree, `check-opt-levels` over all suites fails exactly the checks that `a16a22c` (and `f5ef392`) fail, at -O0 and -O2; `check-java-ir` and `swift test` pass; ASan `check-core` + StringStorage passes at -O0 and -O2 with and without GC stress; Linux arm64 `check-opt-levels core jvm phase5 gc` (only the known StackSlots -O2 case) and `check-java-ir` pass. StringOps re-measured there (`--release`, 9 runs, load 3-5): `charAt` ASCII 0.94 ns, non-ASCII 0.94 ns, 100k backwards 0.94 ns, `length()` 0.25 ns, `append(char)` 1.87 ns, the same as or below the numbers above.

### RT-006: No ordering between object initialization and publication

- **Severity** P2. **Confidence** medium (the missing fence is certain; an observed failure on hardware is not demonstrated). **Evidence** source; hypothesis for the outcome.
- **Where**: `Codegen.swift:7176-7178` (allocation, then a plain class-pointer store), `169-190` (plain field stores); fences are emitted only for `Unsafe` and VarHandle fences (`Codegen.swift:13024-13026`; `VarHandleHooks.swift:169`).
- **Impact**: JLS 17.5 promises that a thread that obtains a reference to an object after its constructor finished sees its final fields, even through a data race; HotSpot emits a StoreStore barrier for it. arm64 can make the publishing store visible before the initializing stores, so a racy reader can see a zero final field or a zero class pointer (a crash on dispatch, not an exception). Racy publication of immutable objects is common (lazy caches, value classes, double-checked locking without `volatile`). Separately, plain accesses are non-atomic in LLVM, whose racy loads are `undef`; `unordered` is the LLVM ordering designed for Java fields.
- **Recommended change**: emit `fence release` at the end of every constructor that writes a final field (as HotSpot), and decide whether objects published without a constructor (arrays, runtime-made objects) need one after the header store. Measure the cost (a `dmb` on arm64) with AllocLoop. Consider `unordered` for reference-typed field accesses.
- **Verify**: a two-thread litmus test (writer publishes `new F(i)` with `final int x` to a plain static field; reader checks `x` and makes a virtual call) for 10^7-10^8 rounds at `--release` on arm64, with and without the fence; AllocLoop for the cost; volatile and CAS mappings stay as they are.
- **Status (branch `audit/rt006` on `63042b6`): fixed.** Codegen: `fence release` before every `ret` of a constructor of a class that declares a final instance field (legacy `.return_` and Java IR `.return`, `emitConstructorFence`); `fence release` after the class-pointer store of every heap `new` (`emitNew`, `Object`, the system/format/file-system hook allocations, method-handle and lambda objects) unless the class declares a final instance field, so that its constructors fence anyway (`emitPublicationFence`); boxes and lambda captures fence after their value stores; stack objects get none. Runtime: `sb_publish()` (release fence) at the end of the producers that hand new objects to compiled code: every String producer through one helper `string_publish()`, primitive/object/multi-dimensional/reflective arrays and `Arrays.copyOf`/`copyOfRange`, `StringBuilder` creation and `toString`, number boxes, `Thread` objects, `main` arguments. Plain reference loads and stores (`MemoryType.loadLines`/`storeLines` for `ptr`, inline `aaload`, `aastore`) are `load/store atomic … unordered, align 8`; primitives stay non-atomic, volatile and CAS mappings unchanged. Litmus `fixtures/gc/src/Publication.java` (short run in `check-gc`), `bench/rt006.sh` (`bench/raw/rt006.txt` macOS arm64 M5 Max, `bench/raw/rt006-linux.txt` Linux arm64 in Docker `swift:6.2-noble`, 4 CPUs; `--release`, old = `f5ef392`, 2 readers, 5 runs per mode, alternating): before, mode `all` crashed with SIGSEGV in 5 of 10 macOS runs and threw `ClassCastException` (wrong class pointer seen) in the other 5; mode `fields` at 10^8 rounds saw 113,429-252,616 zero final fields, 0.80-1.51 M incomplete strings, 0.71-1.31 M bad array lengths and 0.88-1.64 M bad boxes per run on macOS; on Linux 16,059-21,936 zero final fields, 1,162-2,130 wrong virtual calls and 69,740-170,098 bad boxes per 10^8-round `all` run. After: 0 of every count and no crash in all 40 runs on both systems. Cost (medians, parallel load: macOS load 58-65 on 18 cores, 15 runs; Linux 7 runs, VM load 3-5): AllocLoop escape16 CPU time +2.4% macOS / +10.2% Linux (6.21 → 6.84 ns per allocation), escape24 +1.4% / +10.9% (8.47 → 9.40 ns), local (stack object) -0.6% / +1.0%; Calls CPU +1.1% / +3.3%; LiveSet 1M CPU +2.1% / +2.3%. The AllocLoop escape cost above 3% is the `dmb ish` after the class pointer of a class without final fields (Point, Node), which is required: without it a reader can see a zero or stale class pointer and crash (the macOS `all` runs); HotSpot emits the same StoreStore barrier after allocation. LLVM IR has no store-store fence, and on this CPU `dmb ishst` cost the same as `dmb ish` in a C loop, so there is nothing cheaper to emit portably. Vectorizer (`clang -O2` remarks on SumLoop's captured IR): `int[]` sum is not vectorized before or after because of the back-edge poll (RT-009) and vectorizes (width 4) before and after with the poll removed; the `Object[]` null count is not vectorized before or after (reduction used outside the loop), and with `unordered` loads it also reports "read with atomic ordering", so reference-array loops will stay scalar after RT-009. Passed: `swift test`; `check-opt-levels core gc streams jvm javabase` at -O0 and -O2 and `check-java-ir` on macOS (with the known pre-existing failures only: `check-gc` StackSlots at -O2, `check-javabase` Interrupts and the four `java.io.Console` link failures, identical at both levels); `check-gc` (with Publication, AllocDrop) on Linux arm64 via `scripts/linux-check.sh`. Open: the class-pointer fence is skipped when the class declares a final field, even if its constructor leaks `this` before its final fence; a reader racing on that leaked reference is outside JLS 17.5 but could see a zero class pointer.

### RT-007: Small-box caches are filled without synchronization

- **Severity** P3. **Confidence** medium. **Evidence** source.
- **Where**: `spacebound_runtime.c:9144-9154` (Integer), same pattern at `9179-9241` (Long, Byte, Short, Character).
- **Impact**: two threads boxing the same small value for the first time can get different objects (JLS 5.1.7 requires the same object for -128..127), and on arm64 a reader can see the cache entry before the box contents.
- **Recommended change**: fill the caches at startup (256 × 16 bytes per type) or publish with a compare-and-swap and release/acquire.
- **Verify**: concurrent first-use test comparing `Integer.valueOf(5) == Integer.valueOf(5)` across threads; boxes remain immortal, so the collector is unaffected.

### RT-008: Class-initialization guards on calls into the method's own class

- **Severity** P2. **Confidence** medium (code certain, cost not isolated). **Evidence** source; execution only indirect.
- **Where**: `Codegen.swift:5286-5299` (guard emission), `5849-5851`, `4788`, `4813`; `JavaIRLowering.swift:110-113` (the only guard elimination, experimental path); `Reachability.swift:2426-2432`.
- **Measured context**: AllocLoop escape24 (static read with guard every iteration) 5.64 ns vs escape24c (hoisted) 5.01 ns at -O2, but HotSpot shows a 0.4 ns gap between two cases it compiles alike, so the 0.6 ns is within noise. Exceptions' plain recursion in a class with a `<clinit>` costs 3.7-7.4 ns per level, which bundles guard, entry check, two pending checks and the call. `bench/Guards.java` isolates this and was never run.
- **Impact**: recursion, private helpers and constants inside any class with a static initializer pay a guard (an acquire load and compare if LLVM inlines it in the same module, a call otherwise) and a pending check per use.
- **Recommended change**: inside methods of class C, treat C, its superclasses and the interfaces that C's guard initializes as initialized. By JVMS §5.5 a method of C runs only after C's initialization has started, and a guard returns at once for the initializing thread, so these guards can never do anything. Keep guards at all entries from other classes, reflection (`ReflectionCalls.swift:59-62`), lambdas and method handles (`Codegen.swift:12466, 12550`) and the launcher.
- **Verify**: `bench/Guards.java` at -O2 vs HotSpot; initialization fixtures: order, `ExceptionInInitializerError`, `NoClassDefFoundError` after a failed initializer, recursive initialization, a second thread blocking while the first initializes.
- **Status (branch `audit/javair` on `f5ef392`): fixed for `<clinit>` and static methods; instance methods and constructors keep their guards.** `MethodEmitter.selfInitialized` (`Sources/Codegen/Codegen.swift`) holds the guards that return at once in a method, and `emitGuard(for:at:proves:)` emits nothing for them: in a `<clinit>`, every guard that the class's own guard calls, transitively (superclasses and the interfaces it initializes); in a static method, the class's own guard only. The recommended change above (the class, its superclasses and interfaces in every method) is not JVM-correct, and the new fixture shows it: an instance that escapes to another thread during `<clinit>` runs its instance methods there with no guard on the way in (JVM: the thread waits at its first static use; with the broad rule it read 0 instead of 15), and a superclass whose initializer initializes a subclass leaves that subclass initialized before the superclass is, so a second thread in a static method of the subclass read a superclass static before its initializer finished (JVM 11, broad rule 2). A static method is entered only through its class's guard (calls from other classes, lambda adapters, method handles, reflection), so dropping that one is safe. Fixture `fixtures/classes/src/InitOrder.java` in `scripts/check-classes.sh` (also with `--reflection=full` and `SPACEBOUND_GC_STRESS=50`): order with superclasses and interfaces with and without defaults, `ExceptionInInitializerError` then `NoClassDefFoundError` (also from a subclass), recursive initialization across two classes, a second thread blocking in a lambda, an escaped instance, the subclass-first case; it matches HotSpot 21 at -O0 and -O2, with and without `--java-ir`. Measured with `bench/rt008.sh` (`bench/raw/rt008.txt`, `--release`, 5 alternating rounds old/new/HotSpot, load average 9-12 from parallel audit streams): guard calls in `Guards.down` 1 → 0; a leaf call to a static method of its own class with a `<clinit>` 1.327 → 0.315 ns median (HotSpot 0.261; the guard in the caller had kept LLVM from inlining it), recursion in a class with a `<clinit>` 6.730 → 5.763 ns per level, now equal to the class without one (5.761; HotSpot 0.576: the rest is the entry check, pending checks and the call). Suites: `check-classes.sh` (InitOrder at -O0/-O2, `--reflection=full`, GC stress) passes; `check-opt-levels.sh` over all suites on macOS arm64 (run with RT-011 part 1 and again with RT-009 on top) shows no new failure: the levels differ only in the known `gc` StackSlots `cleared=false` at `-O2`, and the failures at both levels are the known `java.io.Console` link errors, javabase Interrupts, phase8 `clean`/`no-cache` and 25 `spring` cases that fail the same way with the `63042b6` compiler; `jvm` (stack-trace parity) passes. Linux arm64 (`scripts/linux-check.sh`, Docker `swift:6.2-noble`): `check-opt-levels.sh classes jvm core phase8 gc` the same, classes/jvm/core pass at both levels.

### RT-009: The back-edge poll is a volatile atomic load in every loop

- **Severity** P2. **Confidence** medium (LLVM behavior known, not re-checked on captured IR). **Evidence** source.
- **Where**: `Codegen.swift:2897-2899, 4377-4392`; `JavaIRLowering.swift:128`.
- **Facts**: the comment says loops that call or allocate do not need the poll, but every backward branch gets one. LLVM's loop vectorizer refuses loops containing volatile or atomic loads, so no Java loop is auto-vectorized at `--release`. The direct cost is small: the empty loop runs at 0.24 ns per iteration, the same as HotSpot (§3.4).
- **Recommended change**: strip-mine counted loops (poll once per N iterations in an outer loop, as HotSpot's loop strip mining does), and drop the poll in loops whose every iteration calls a method with an entry check.
- **Verify**: capture IR with `bench/clang-capture.sh`, run `clang -O2 -Rpass=loop-vectorize -Rpass-missed=loop-vectorize` on a module with an `int[]` sum loop; collector: a thread spinning in a counted loop must still stop (GcThreads with `SPACEBOUND_GC_STRESS`), with time to safepoint bounded by N iterations.
- **Status (branch `audit/javair`, on RT-011 part 1): fixed in the Java IR path (the default at `-O2`); the direct emitter (`-O0`) still polls at every backward branch.** `Sources/Optimizer/Loops.swift` finds natural loops from `dominators` and recognizes counted loops (header phi `i < bound` in either spelling, int or long, one latch adding a positive constant step, invariant bound, innermost, only field/static/array accesses, array length and division in it, no handler in or catching it; a step above 1 only with a constant bound that `i` can't step past, so wrapping counters and `i <= n` are left alone); unit tests in `Tests/OptimizerTests/LoopTests.swift`. `LoopPolls` in `Sources/Codegen/JavaIRLowering.swift` strip-mines those loops: on entry and after each strip the limit is `min(bound, i + N*step)`, computed in 64 bits or saturated, the inner loop tests the limit and has no poll, and at the limit the header polls once if the bound is further. N = 1000 (HotSpot's `LoopStripMiningIter`): 100 and 10000 measured the same or worse. A loop to `a.length` keeps its poll: LLVM folds that test with the index check, and the strip limit added a test back (first run: `int_array_sum` 0.245 → 0.268 ns, `array_scale` 0.257 → 0.305). A latch poll is also dropped when every cycle through it runs a block that calls, with no handler before the call, a method that starts with an entry check; the inlining pass (`Inlining.bodies`, `-O2`) now reports those (methods of at most 35 bytecode bytes that call something) in `CodegenContext.entryChecked`, and a caller of another class depends on that in its module index key (`ModuleObjectIndex`). `SPACEBOUND_JAVA_IR_LOG` prints `polls: N strip-mined, M dropped` per method; `SPACEBOUND_STRIP_LENGTH` changes N for measurements (not in any cache key; use `--no-cache`). Documented in `docs/java-ir.md` (Loop polls). Fixtures in `scripts/check-java-ir.sh`: `fixtures/javair/src/LoopEdges.java` (MAX_VALUE bounds, int and long, steps 2 and 7, a wrapping counter, break, index and null exceptions out of the loop, division by zero, nested, empty ranges, `<=`, down-counting, a loop that leaves straight to the header of the next strip-mined loop, which needed a fix in the recovered patch) matches HotSpot at `-O0`/`-O2` and with strips of 3 turns; `SpinStop.java` (threads in a strip-mined `i < Long.MAX_VALUE && !stop` loop, an array loop and a loop whose only poll is the callee's entry check, main thread allocating) passes under `SPACEBOUND_GC_STRESS=97` and `1000`, and aborts with `gc: 1 thread(s) did not stop` when built with strips of 10^15, so it catches a missing poll. Measured with `bench/rt009.sh` + `bench/Loops.java` (`bench/raw/rt009.txt`, `--release`, 7 alternating rounds, load average about 4, shared machine; old = the `63042b6` compiler with `--java-ir`): counted sum 0.246 → 0.127 ns per turn (HotSpot 0.240, LLVM vectorizes it now), inner loop of 7 turns 0.212 → 0.080 (HotSpot 0.242), `i < n` array sum 0.278 → 0.263, `a.length` array sum and scale unchanged (0.253, 0.267), loop calling a method with an entry check 1.875 → 1.855 (poll dropped, within noise), `System.gc()` while a thread spins in a strip-mined loop 40.5 → 39.6 us median (worst 169 → 187; HotSpot 1460). `clang -O2 -Rpass=loop-vectorize` on the LoopEdges module: 0 → 7 loops vectorized or interleaved (`sumTo`, `sumFrom`, `stepSeven`, `twoLoops` twice, `longs`, `nested`); the `int[]` sums (`sum`, `reads`) still don't vectorize: the index check is an early exit (`RecurrencesInEarlyExitLoop`), which needs range-check elimination, not part of this. AllocLoop and Calls (5 rounds, old = `63042b6 --java-ir`): no loop of theirs is strip-mined or loses its poll and `AllocLoop.main`'s IR differs only by an RT-008 guard; escape16 5.45 → 5.75 ns median over 9 rounds (min 5.29 → 5.39) is not from this change; escape24 −6%, local −3.5%, calls within ±3%. Calls `loop_only` (an empty counted loop) drops to 0.002 ns: strip-mined, LLVM deletes it, so that case no longer measures a loop. Cold `--release --no-cache` build of Loops: 4.03 → 4.29 s (the inlining pass also lowers module-local methods of up to 35 bytes now). Suites (macOS arm64): `check-java-ir.sh` passes; `swift test` passes; `check-opt-levels.sh` (all suites) gives the same results as RT-011 part 1: the levels differ only in the known `gc` StackSlots `cleared=false` and a build time in `packs`; the failures at both levels are the known ones (`java.io.Console` link errors, javabase Interrupts, phase8 `clean`/`clean-default`/`no-cache`, and 25 `spring` failures identical to a run with the `63042b6` compiler); `check-gc` AllocDrop peak at `-O2` 78 MB. Linux arm64 (`scripts/linux-check.sh`): `check-java-ir.sh` passes, including SpinStop under stress; `check-opt-levels.sh classes jvm core phase8 gc` as above. Found on the way, not fixed (outside this finding): Linux clang 17 (Swift 6.2.4 toolchain) segfaults in `deadargelim` at `-O2` on a module where a static method with an array loop is called with a literal `null` inside a `try` (with and without the Java IR, so not from this change); macOS clang is fine. Smallest case: `static int sum(int[] a) { int s = 0; for (int i = 0; i < a.length; i++) s += a[i]; return s; }` and `try { System.out.println(sum(null)); } catch (NullPointerException e) {}` in `main`. LoopEdges passes its null through a variable to stay clear of it.

### RT-010: Thread-local accesses on macOS may cost a descriptor call per method

- **Severity** P3 until measured. **Confidence** low. **Evidence** hypothesis.
- **Where**: `Codegen.swift:1609-1610` (`thread_local(localexec)`); `spacebound_runtime.c:77, 1142`; `sb_gc.h:224` (allocation cache pointer).
- **Reasoning**: Mach-O has only the TLV access model, so LLVM ignores `localexec` there and computes each thread-local address through the variable's descriptor (once per function at -O2, per access at -O0). Every method with calls touches two thread-locals (stack limit, pending flag) and every allocation one. On ELF, local-exec is a register read and a load.
- **Status**: `bench/tlv_bench.c` was written for this but produced no output. It also reads the flag in the caller's loop, where the address is loop-invariant and gets hoisted, so it would show only a load; the read has to sit inside the `noinline` callee to model generated code.
- **Recommended change**: measure first. If it matters, keep the flag and the limit in one per-thread block so a method computes one address instead of two, or pass that block to compiled methods.
- **Verify**: corrected microbenchmark; Calls and Exceptions `nothrow` on macOS against Linux arm64.

### RT-011: Runtime fast paths and small cross-class methods are not inlined by default

- **Severity** P2. **Confidence** high. **Evidence** execution + source.
- **Where**: `Build.swift:1323, 1512-1516`; `Sources/spacebound/Spacebound.swift:113-114`; `LineTables.swift:28-33`; `Codegen.swift:3107-3110`; out-of-line runtime calls on hot paths: allocation (`Codegen.swift:7178`), `aastore` check (`Codegen.swift:6812`; fast path in C at `spacebound_runtime.c:6150-6158`), string access (`Codegen.swift:8069, 8075`), monitors, type-check misses.
- **Measured** (§3.4): a one-line static method of another class costs 1.19 ns vs 0.25 ns in the same class (inlined) and 0.30 ns on HotSpot; monomorphic virtual and interface calls 1.19 and 1.27 ns vs about 0.29. Every AllocLoop iteration makes three calls (allocation, constructor in another class, array-store check).
- **Recommended change**: turn on the existing `available_externally` inlining (`Inlining.swift`) by default at `-O2` once `scripts/check-java-ir.sh` and `check-opt-levels.sh` pass with it; emit inline fast paths for allocation (size class known at compile time; thread cache, compare, bump), the array-store check (element class compare) and string access (RT-005). Longer term, inlining methods that call others needs trace reconstruction from DWARF inline information so that `noinline` can go.
- **Verify**: Calls, AllocLoop; stack-trace parity suites (traces must not change); the inline allocation path must keep the run invariants of `sb_gc_alloc` (`sb_gc.h:1592-1604`) and the class-pointer-first rule (`docs/garbage-collection.md:44`).
- **Status (branch `audit/javair` on `63042b6`): part 1 done, the default; the inline fast paths (part 2) are not started.** `BuildRequest.javaIR` now follows the level unless the build chooses: on at `-O2` (so `--release`), off at `-O0`; `--java-ir` forces it on, the new `--no-java-ir` off (`Sources/spacebound/Spacebound.swift`, `Sources/Driver/Build.swift`). It was already in the build fingerprint (`BuildRecord.swift`) and the module index key (`ModuleObjectIndex.swift`, `usesJavaIR`), so cached builds of the two modes don't mix. Cross-class inlining (`Inlining.swift`) comes with it, since it needs the IR and `-O2`. A method whose IR lowering throws is now compiled again by the direct emitter, with the declarations it had added dropped (`ModuleGen.runLenient`, `Codegen.swift`); `java_ir_fallbacks` in `--stats-json` counts these, and `SPACEBOUND_JAVA_IR_LOG` prints the error. Method summaries are made only with `SPACEBOUND_JAVA_IR_LOG`, no longer for every `--stats-json`. `scripts/check-java-ir.sh` now fails if a fixture has `methods_via_java_ir == 0`, checks that a plain `-O2` build uses the IR and `--no-java-ir` doesn't, and runs in `scripts/ci.sh` (so in `ci.yml`). The two `check-phase8.sh` failures at `-O2` were expectations, not bugs, and are re-baselined: the body edit of `Alpha.sum` regenerates `Alpha` and the two modules that inlined it (`Main`, `Epsilon`); undoing it compiles no object, but those two modules generate IR again first, because the module index keeps one record per module source and signature and the edit replaced theirs (`docs/java-ir.md`). Measured with `bench/rt011.sh` (`bench/raw/rt011.txt`, one compiler, `--release` with `--no-java-ir` = old vs default = new, 5 alternating rounds with HotSpot 21, load average 40-60 from parallel audit streams; Calls again with 9 rounds at load 31-41): static call to another class 1.206 → 0.238 ns median (HotSpot 0.310); AllocLoop `local` 1.306 → 0.380 ns per allocation (HotSpot 0.377), `escape16` 9.60 → 7.83, `escape24` 8.21 → 8.22 (no regression); StringOps 2-14% faster; virtual and interface calls, same-class calls and the empty loop unchanged within noise (the 5-round run showed `virtual_bimorphic` +18% and `loop_only` +29%, which the 9-round rerun did not reproduce: 1.348 → 1.313 and 0.246 → 0.239). Cold `--no-cache` builds: 970 methods via the IR and 66-69 cross-class bodies per program; build time 5.1-6.3 s → 5.4-8.5 s under that load (the IR lowers every method once more for inline bodies). `check-gc` AllocDrop peak at `-O2`: 78 MB. Suites (macOS arm64): `check-opt-levels.sh` (all suites, `-O0` and `-O2`) is identical at both levels except `phase8` (fixed above, now passes at both: `body-edit`, `edit-back`) and the known `gc` StackSlots `cleared=false` at `-O2`; failures at both levels are the known ones (`java.io.Console` link errors in https, xml, serialization, spring, fwprobe, javabase; javabase Interrupts) plus `check-phase8` `clean`/`clean-default`/`no-cache`, which fail the same way with the `63042b6` compiler (a `layout` directory is left in the cleaned cache). `check-java-ir.sh` passes; `swift test` passes apart from two `WatchTests` timing tests that failed under load 68 and pass when run alone. Linux arm64 (`scripts/linux-check.sh`): `check-java-ir.sh` passes (it now finds the JDK from `java` when `JAVA_HOME` is unset, as in the runner); `check-opt-levels.sh classes jvm core phase8 gc` passes and is the same at both levels apart from the known StackSlots case and phase8 `clean`/`no-cache`; `check-gc` peak memory ok.

### RT-012: 512-byte class-name buffers in type checks

- **Severity** P3. **Confidence** high (code), low likelihood. **Evidence** source.
- **Where**: `spacebound_runtime.c:5902-5921` (`normalize_class_target` truncates), `5966, 5977, 6074, 9083` (`char …[512]`); `runtime/sb_reflect_call.h:85-88` (returns "not an instance" for names of 512 bytes or more).
- **Impact**: `instanceof`, `checkcast`, reflective argument checks against a binary name of 512+ bytes compare a truncated name and can answer wrong. These are the only real fixed-capacity limits found; the large tables of §2.9 are not.
- **Recommended change**: compare by length without copying, or allocate.
- **Status after the audited commit**: fixed by `d91c7f3` (`normalize_class_target_alloc` and `name_copy_n` replace the buffers; present in `bcea0c0`). Not re-tested.
- **Verify**: a generated fixture with a 600-character nested class name used in `instanceof`, `catch` and `Method.invoke`.

### RT-013: Every class registers itself before `main`

- **Severity** P3. **Confidence** medium. **Evidence** execution for small programs; hypothesis for large ones.
- **Where**: `Codegen.swift:2127-2278`; `Build.swift:2232-2280`.
- **Measured** (§3.1): Hello 2.18 ms and 2.6 MB, StartupMix 5.24 ms and 12.4 MB, against 19.4 ms / 39.6 MB and 47.1 ms / 45.0 MB on HotSpot. How the constructor work grows with class count was not measured (the stats files with class counts were lost).
- **Recommended change**: measure a PetClinic-size program (wall time, page faults from `/usr/bin/time -l`, class count from `--stats-json`). If the constructors dominate, emit registration records into a linker section and build the tables on first lookup.
- **Verify**: startup runner on the large program; reflection, enum, class-loader and interface-check fixtures (registration order matters for type checks).

## 5. Evaluation of design options

| Option | Exists today? | Worth changing? | Evidence |
|---|---|---|---|
| Bump allocation / TLABs | Yes: per-thread runs of zeroed cells per size class, ranges of 8-64 KiB, lock-free fast path (`sb_gc.h:405-521, 1592-1604`). | The allocator itself is not the bottleneck: escape16 at -O2 is 4.26 ns against 4.40 ns on HotSpot (§3.2). Worth doing: an inline fast path in generated code (RT-011) and runs that can span several bitmap words, so a 16-byte class refills once per 8 KiB (512 allocations, the existing `SB_GC_RUN_BYTES` limit, `sb_gc.h:131`) instead of every 64 allocations. Expected gain modest; measure with AllocLoop. | §3.2, §3.6 |
| Compact headers | The header is already 8 bytes (class pointer only), the size of JDK 24's compact headers. | No further shrinking: with 16-byte cells a smaller header saves nothing for most shapes. The memory losses come from size-class rounding and 8-byte references (GC-004), which are cheaper to fix. | §3.8 |
| Compact class ids (32-bit) | No. | Not now. It saves 4 bytes only with 8-byte cell granularity, adds a table load to every dispatch, type check and scan, and touches all runtime C code. Reconsider only together with a lock/hash word (thin locks, hash without pinning). | `Dispatch.swift:167-226`; §3.8 |
| Escape analysis / stack allocation | Yes, interprocedural, default and `--release` profiles, off at `--dev` (`StackObjects.swift:1-60`; `OptimizationLevel.swift:25-32`). Limits: objects up to 256 bytes, 1 KiB per frame, 63 origins per method, no arrays, strings, boxes, `Class` or lambdas. | Effective where it applies: the `local` case never reached the heap (0 collections for 1.6 GB nominal) and ran 3.5× faster than the heap case, but still 3× slower than HotSpot's scalar replacement (1.20 vs 0.38 ns). How often it applies to real programs is unknown: the only committed number is 39 objects in 35 methods for the StackObjects fixture (`docs/development-compilation.md:412-413`); the LangCore statistics of this audit were lost. Next steps: measure `stack_objects_placed` on LangCore/PetClinic, then consider small fixed-size arrays and boxes. | §3.2 |
| String representation (UTF-8 storage, UTF-16 semantics) | Yes (`spacebound_runtime.c:1888-1898`). | Keep the storage: it is compact (32 vs 48 bytes for short ASCII strings). Fix access speed with inline ASCII fast paths first (RT-005). Change the representation only if non-ASCII indexing (12-23× slower) shows up in real workloads. | §3.8, §3.10 |
| Lazy runtime initialization | Partly: trace method table, TLS library, Reference Handler, string indexes and array classes are lazy; class registration is eager (§2.8). | Startup is already about 9× faster than HotSpot for small programs. Measure a large program before changing (RT-013). | §3.1 |
| Fast/slow-path separation | Yes inside the runtime (`noinline` slow paths, `cold` `spacebound_enter_slow`, per-site caches for type checks and literals, guard state byte). | The gap is that fast paths live behind calls: no LTO, one module per class, `noinline` on all non-leaf methods (RT-011, RT-005); monitors have no fast path at all (RT-001). These are the cheapest large wins. | §3.4, §3.9, §3.10 |
| Pending-exception check after calls | Yes: thread-local load, compare, branch after every call that can throw (`Codegen.swift:3024-3039`). | Not worth replacing before measuring. Its cost could not be isolated from the data (tlv_bench never ran). Throwing is already cheaper than on HotSpot (§3.5). Alternatives (returning the exception in a register, LLVM zero-cost EH) change every function signature or the trace design. On macOS, check the TLV cost first (RT-010). | §3.4, §3.5 |
| Per-method stack-limit check | Yes, only in methods that call something; it doubles as the method-entry safepoint poll (`Codegen.swift:3107-3122`; `sb_gc.h:1209-1219`). | Keep: one compare replaces both a stack-overflow check and a safepoint poll. The real stack-depth problem is the worker-thread stack size (RT-004), not the check. | §3.11 |

## 6. What to re-measure on a quiet host, and the missing measurements

All of these need execution, which this report did not do. Not re-verified after the host reset. Commands assume `S=/tmp/sb-audit/runtime`, `B=docs/audit/spacebound/evidence/runtime-gc/bench`, `SB=<release spacebound>` as in `bench/build-all.sh`.

1. **Repeat the timing sections on an idle machine** (load average under 2, nothing else running), ideally pinned to performance cores: `S=$S zsh $B/build-all.sh && SECTIONS="startup alloc liveset calls exceptions threadalloc threadoverhead monitors strings" zsh $B/run-all.sh`. Priority: monitors (RT-001), LiveSet (GC-001, RT-002), strings (RT-005), calls (RT-011), exceptions, ThreadAlloc (the JVM 2- and 4-thread runs are unusable), startup.
2. **Class-init guard cost** (RT-008): add `Guards` to the list in `build-all.sh` (or build it the same way), then `python3 $B/rep.py 20 guards-O2 $B/raw/guards.txt $S/out/guards-O2 1000000` and `python3 $B/rep.py 10 guards-java $B/raw/guards.txt java -cp $S/classes/guards Guards 1000000`.
3. **Thread-local cost** (RT-010): fix `tlv_bench.c` so the flag is read inside a `noinline` callee, then `clang -O2 $B/tlv_bench.c -o $S/bin/tlv_bench && $S/bin/tlv_bench > $B/raw/tlv_bench.txt` on macOS and on Linux arm64.
4. **Young-collection scaling** (GC-003): `SPACEBOUND_GC_LOG=1 /usr/bin/time -l $S/out/liveset-O2 <N> 100000000 static` for N = 1,000,000, 5,000,000, 20,000,000.
5. **Cost of moving in young collections** (GC-002): `SPACEBOUND_GC_MOVE=0 SPACEBOUND_GC_LOG=1 /usr/bin/time -l $S/out/liveset-O2 1000000 100000000`, five runs, against the default.
6. **Identity-hash impact** (RT-003): a new benchmark doing `HashSet<Object>` and `HashMap<Enum,…>` get/put with consecutively allocated keys, Spacebound vs HotSpot.
7. **Stack-allocation coverage**: `jq '.stack_objects_placed, .stack_objects_methods' $S/stats/langcore-O0.json $S/stats/*-O0.json` after `build-all.sh`.
8. **Vectorization** (RT-009): `SB_IR_CAPTURE=$S/ir/sum $SB build … --release --clang $B/clang-capture.sh` on an `int[]` sum loop, then `clang -O2 -Rpass=loop-vectorize -Rpass-missed=loop-vectorize -c $S/ir/sum/<Class>.ll -o /dev/null`.
9. **Final-field publication** (RT-006): litmus test of §4 RT-006 at `--release` on arm64.

Results that do not need re-measurement: object sizes and identity-hash bits (§3.8), stack depths (§3.11), peak RSS figures, GC counts, objects moved, live sizes, instructions retired, checksums.
