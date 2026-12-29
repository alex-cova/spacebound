# Garbage collection

Compiled programs free unreachable objects. The collector is part of the C runtime: [`runtime/sb_gc.h`](../runtime/sb_gc.h) holds the heap and the algorithm, and the end of [`runtime/spacebound_runtime.c`](../runtime/spacebound_runtime.c) tells it about roots and runtime tables.

The [v10 contract](beta-subset-v10.md) includes the collector.

## Design

- **Each thread allocates from cells of its own.** It takes a range of free cells of one size from the shared chunks under a lock, 8 KB at first and up to 64 KB as it goes on, and then hands them out by advancing a pointer. Most allocations therefore take no lock and write no shared memory. Objects above 32 KB get memory of their own under the lock. A range counts as allocated from the moment a thread takes it. Each collection takes back the cells that threads have not used, and a finished thread leaves its cells to the next one that starts.
- **An object that never leaves its method is not allocated.** The compiler follows each new object through the whole program ([`StackObjects.swift`](../Sources/Codegen/StackObjects.swift)). If no field, array, thread or runtime function can get it, it lives in the frame of the method. A method that makes an object for its result has a second version, which makes it in the frame of the caller when the caller keeps it to itself. That covers the iterator of a loop over a list too: the call compares the class of the list with `ArrayList` first. Objects above 256 bytes, strings, boxes, lambdas and arrays always go to the heap, and so does an object that one round of a loop makes while the one of the last round is still in use.
- **Stop-the-world mark-sweep.** One collection runs at a time while every other Java thread is stopped. It starts when the program has allocated 32 MB since the last one.
- **Two generations.** The mark bits of a collection stay set, and that makes its survivors old. A young collection starts from the roots, stops at old objects and frees only what was allocated since the last one, so its cost follows the new objects that survive. A full collection clears all marks first. It runs when the old objects have doubled, and by at least 32 MB, or when the program calls `System.gc()`.
- **Cards find the old objects that changed.** Compiled code sets a byte for the 1 KB around the place where it stores a reference in an object or array, and `sb_gc_touch` does the same for the runtime's C code. A young collection scans the old objects in those places. It also scans once more each object that a stack or register has pointed to since it was new, because the frame that made the object can still fill it in without setting a card. Buffers and structs that the runtime writes (`alloc_refs`, `alloc_struct`, `alloc_native`) are always scanned.
- **Objects can move, when it frees memory.** After marking, the collector looks for chunks in which few objects are left, moves those objects to free cells of other chunks, and corrects the references to them. The emptied chunks serve new objects of any size, and a full collection gives the memory of most of them back to the system. The step costs a second look at the references that marking followed, so it only runs when at least 8 chunks (2 MB) and an eighth of the chunks in use become free. Large objects never move.
- **What can't be corrected is not moved.** Words on stacks, in registers and in the runtime's own structs may be references or just look like one, so an object that one of them points to stays where it is during that collection. So does an object whose address is a key: that of a monitor or of an exception record. The identity hash is the address, so an object stays for good once its hash was asked for.
- **Stacks and registers are scanned conservatively.** Any word that points into an object, also into its middle, keeps it. Compiled code therefore needs no stack maps, at any optimization level. Codegen reduces the stale roots it controls: it zeroes reference-capable locals and operand slots on method entry, clears popped reference slots, and clears reference slots on returns and unwind paths ([`Codegen.swift`](../Sources/Codegen/Codegen.swift)). Registers, C runtime frames and dead locals in a still-live frame remain conservatively scanned, so some stale retention is still possible.
- **Objects are scanned by type.** The compiler emits the offsets of the reference fields of each class (`gc_refs`), and each module registers its static reference fields. A class with an unknown superclass has no map and every word is scanned.
- **Weak and phantom references are cleared after marking.** Their map has a negative count and names the referent and the queue at the end, so marking skips the referent. A cleared reference that has a queue waits in the collector, and the queue enqueues it at the next `poll`, `remove` or `isEnqueued`; there is no reference handler thread. Soft references are strong: the JVM only promises to clear them before it runs out of memory. Because stacks are scanned conservatively, a stale word can delay clearing.
- **String literals live outside the heap.** The first time a literal runs, the runtime makes its String or finds the one of an equal literal, and that place in the code keeps the address. The program keeps these strings until it ends, and a collection does not visit them. Strings from `String.intern` and the names of classes and members are in a weak table. A string that a program computes, such as `Integer.toString(7)`, is a new object each time, as on the JVM.
- **Threads stop themselves.** They check a flag on method entry, at backward branches, and when an allocation needs more cells, which is at least every 64 allocations of one size. A thread that blocks (monitor, `wait`, `sleep`, `join`, socket or stdin I/O) counts as stopped until it returns.
- **Threads of a Swift app join at their first call.** In a library of `spacebound swift` ([`runtime/sb_library.h`](../runtime/sb_library.h)), a thread that the runtime didn't start counts as stopped between two calls. During a call, only the stack below the exported function is scanned. Arguments and results are copied, so no address of an object leaves the heap.

`SPACEBOUND_MAX_HEAP` bounds the managed heap (live bytes plus bytes allocated since the last collection). A request that would cross the limit runs a full collection first; if the heap is still over the limit after that, the allocation sets a catchable `OutOfMemoryError` with the message `Java heap space`, and a handler can release references, collect and continue. `Runtime.maxMemory()` and the heap `MemoryUsage` report the configured limit; without the variable they report unlimited (`Long.MAX_VALUE` and `-1`). A failure of the OS allocation itself (`mmap`/`malloc`) still ends the process.

`java.lang.ref.Cleaner` actions run when their registered object is collected, on the cleaner's own thread (created by the supplied thread factory, or the JDK default; verified by `fixtures/spring/java21/Cleaners.java` on JDK 21 and 27). A class that overrides `finalize()V` gets a finalizer registered for objects created by `new`: when the object is no longer reachable, the collector resurrects it and queues it once for its finalizer, which runs asynchronously on the reference handler thread; exceptions thrown by a finalizer are ignored, as in the JDK. Finalizers are not promised to run before exit, and objects made by reflection/serialization allocation helpers are not registered. An unreachable open file or socket is closed when it is freed. Cleared reference frame slots no longer retain objects in `fixtures/gc/src/StackSlots.java` (matching the JVM in normal and GC-stress modes; baseline kept `cleared=false`); residual register/C-frame/dead-local scanning can still keep a stale reference alive longer than a JVM would (`fixtures/gc/src/FinalizerTest.java`, `scripts/check-gc.sh`).

## Settings

Environment variables of the compiled program:

| Variable | Effect |
|---|---|
| `SPACEBOUND_GC=0` | Never collect |
| `SPACEBOUND_GC_LOG=1` | One line on stderr per collection: young or full, allocated, live, objects moved, pause |
| `SPACEBOUND_GC_STRESS=N` | Collect every N allocations, every eighth time in full, move every object that can move, and overwrite freed memory, to find missed references |
| `SPACEBOUND_GC_MOVE=0` | Leave all objects in place. A mistake that goes away with this is a reference that was not corrected |
| `SPACEBOUND_GC_VERIFY=1` | Mark everything again after each young collection, and stop at the first object it would have freed by mistake, or at a reference from the heap to an object on a stack. The message names the object and the one that refers to it |
| `SPACEBOUND_MAX_HEAP=16M` | Limit the managed heap; accepts bytes or a `K`, `M` or `G` suffix (with optional `B`). Crossing it after a full collection raises catchable `OutOfMemoryError: Java heap space` |

`System.gc()` runs a full collection at once.

## Rules for runtime code

Breaking one of these frees a live object or hangs a collection.

1. A reference stored in `malloc` memory is invisible. Use `alloc_refs` for a buffer of references, or make the table a root in `sb_gc_mark_roots`: with `sb_gc_visit` and the address of the place if it always holds a reference, and otherwise with `sb_gc_mark`, which keeps the object in place. A weak table needs its places in `sb_gc_visit_weak` as well. If the address of an object is a key, add it to `sb_gc_pin_keys`.
2. `spacebound_alloc` and `alloc_native` memory must start with a class pointer. Use `alloc_atomic` for memory without references.
3. After storing a reference in an object or array that the function did not make itself, call `sb_gc_touch` with the address of the field or element, or `sb_gc_touch_range` for several. Structs from `alloc_struct` and `alloc_native`, and buffers from `alloc_refs`, need no call.
4. Wrap a call that can block in `sb_gc_enter_safe()` and `sb_gc_leave_safe()`, and touch no Java object in between.
5. Never allocate, poll, or call Java code while holding a mutex that a running thread can wait for.
6. A new field in a struct with a reference map, or a new builtin class with native resources, needs a case in `sb_gc_scan_object` or `sb_gc_release`.
7. An object shared by the whole process and stored in a C static comes from `alloc_immortal`.
8. An object can be on the stack of its thread. The functions that casts, `instanceof`, `switch`, `getClass`, `identityHashCode` and Object's own `equals`, `hashCode` and `toString` call may see one and must not keep its address. All other functions only get objects of the heap.

`scripts/check-gc.sh` runs the collector's unit test and compares the fixtures in `fixtures/gc` with the JVM in normal and stress modes, with each young collection checked in the stress modes.
