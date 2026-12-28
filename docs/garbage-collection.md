# Garbage collection

Compiled programs free unreachable objects. The collector is part of the C runtime: [`runtime/sb_gc.h`](../runtime/sb_gc.h) holds the heap and the algorithm, and the end of [`runtime/spacebound_runtime.c`](../runtime/spacebound_runtime.c) tells it about roots and runtime tables.

The [v10 contract](beta-subset-v10.md) includes the collector.

## Design

- **Each thread allocates from cells of its own.** It takes a range of free cells of one size from the shared chunks under a lock, 8 KB at first and up to 64 KB as it goes on, and then hands them out by advancing a pointer. Most allocations therefore take no lock and write no shared memory. Objects above 32 KB get memory of their own under the lock. A range counts as allocated from the moment a thread takes it. Each collection takes back the cells that threads have not used, and a finished thread leaves its cells to the next one that starts.
- **Stop-the-world mark-sweep.** One collection runs at a time while every other Java thread is stopped. It starts when the program has allocated as much as survived the last collection, and at least 32 MB.
- **Objects never move.** The identity hash is the address, and monitors and exception records are keyed by it.
- **Stacks and registers are scanned conservatively.** Any word that points into an object, also into its middle, keeps it. Compiled code therefore needs no stack maps, at any optimization level. The cost is that a stale word can keep garbage for longer.
- **Objects are scanned by type.** The compiler emits the offsets of the reference fields of each class (`gc_refs`), and each module registers its static reference fields. A class with an unknown superclass has no map and every word is scanned.
- **Weak and phantom references are cleared after marking.** Their map has a negative count and names the referent and the queue at the end, so marking skips the referent. A cleared reference that has a queue waits in the collector, and the queue enqueues it at the next `poll`, `remove` or `isEnqueued`; there is no reference handler thread. Soft references are strong: the JVM only promises to clear them before it runs out of memory. Because stacks are scanned conservatively, a stale word can delay clearing.
- **String literals live outside the heap.** The first time a literal runs, the runtime makes its String or finds the one of an equal literal, and that place in the code keeps the address. The program keeps these strings until it ends, and a collection does not visit them. Strings from `String.intern` and the names of classes and members are in a weak table. A string that a program computes, such as `Integer.toString(7)`, is a new object each time, as on the JVM.
- **Threads stop themselves.** They check a flag on method entry, at backward branches, and when an allocation needs more cells, which is at least every 64 allocations of one size. A thread that blocks (monitor, `wait`, `sleep`, `join`, socket or stdin I/O) counts as stopped until it returns.
- **Threads of a Swift app join at their first call.** In a library of `spacebound swift` ([`runtime/sb_library.h`](../runtime/sb_library.h)), a thread that the runtime didn't start counts as stopped between two calls. During a call, only the stack below the exported function is scanned. Arguments and results are copied, so no address of an object leaves the heap.

There is no heap limit option. `OutOfMemoryError` handling is unchanged: running out of memory ends the process. Finalizers and `Cleaner` get no support from the collector. An unreachable open file or socket is closed when it is freed.

## Settings

Environment variables of the compiled program:

| Variable | Effect |
|---|---|
| `SPACEBOUND_GC=0` | Never collect |
| `SPACEBOUND_GC_LOG=1` | One line on stderr per collection: allocated, live, pause |
| `SPACEBOUND_GC_STRESS=N` | Collect every N allocations and overwrite freed memory, to find missed references |

`System.gc()` collects at once.

## Rules for runtime code

Breaking one of these frees a live object or hangs a collection.

1. A reference stored in `malloc` memory is invisible. Use `alloc_refs` for a buffer of references, or make the table a root in `sb_gc_mark_roots`.
2. `spacebound_alloc` and `alloc_native` memory must start with a class pointer. Use `alloc_atomic` for memory without references.
3. Wrap a call that can block in `sb_gc_enter_safe()` and `sb_gc_leave_safe()`, and touch no Java object in between.
4. Never allocate, poll, or call Java code while holding a mutex that a running thread can wait for.
5. A new field in a struct with a reference map, or a new builtin class with native resources, needs a case in `sb_gc_scan_object` or `sb_gc_release`.
6. An object shared by the whole process and stored in a C static comes from `alloc_immortal`.

`scripts/check-gc.sh` runs the collector's unit test and compares the fixtures in `fixtures/gc` with the JVM in normal and stress modes.
