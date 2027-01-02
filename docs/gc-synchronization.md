# How threads stop for a collection

The collector (`runtime/sb_gc.h`) is stop-the-world: one thread collects while every other registered thread is stopped. This is the protocol between them. [garbage-collection.md](garbage-collection.md) describes the collector itself.

## State

| Variable | Meaning | Written by |
|---|---|---|
| `sb_gc_world_mu` | Guards the thread list and the state below, and is held for the whole of a collection | |
| `sb_gc_world_cv` | Signalled when a thread's state or `sb_gc_collecting` changes | |
| `sb_gc_collecting` | A collection, or another stop of the world, is under way | the collector, under the lock |
| `sb_gc_running` | Registered threads that are not stopped, the collector among them | each thread for itself, under the lock |
| `t->stopped` | Whether this thread counts in `sb_gc_running` | its thread; its creator before it starts |
| `t->safe_depth` | Nesting of safe regions | its thread only |
| `t->registers`, `t->stack_top`, `t->frame` | What to scan and trace | its thread, when it stops |
| `spacebound_gc_stop`, each thread's stack limit | Make running compiled code come and look | the collector |

## Transitions

A thread is **running** (Java or runtime code) or **stopped**.

| From | To | Where | When |
|---|---|---|---|
| (new) | stopped | `sb_gc_add_thread`, by the creator | its `Thread` object is then a root before it runs |
| stopped | running | `sb_gc_thread_begin` | waits while a collection runs |
| running | stopped, then running | `spacebound_gc_poll` | at a method entry, a loop back edge or a slow allocation, when a collection asks |
| running | stopped | `sb_gc_enter_safe` | before a call that can block: sockets, files, channels, `kqueue`, park, sleep, join, monitors, class initialization, signals, child processes |
| stopped | running | `sb_gc_leave_safe` | after it; waits while a collection runs |
| running | gone | `sb_gc_remove_thread` | waits while a collection runs |

A thread of a library made for Swift is also stopped between two calls (`library_set_frame` in `runtime/sb_library.h`).

## Stopping the world

`sb_gc_collect_some` and `sb_gc_pause_world`, with the lock held:

1. set `sb_gc_collecting`;
2. `sb_gc_ask_to_stop(1)`: set each thread's stack limit to the highest address, and `spacebound_gc_stop`;
3. save the collector's own registers;
4. wait on the condition variable until `sb_gc_running` is 1;
5. collect;
6. clear `sb_gc_collecting` and the requests, and broadcast.

## Invariants

1. **No thread runs Java code while the world is stopped.** To become running, a thread has to see `sb_gc_collecting` clear, and the collector must then count it as running.
2. **A stopped thread's roots are published before it counts as stopped.** Its registers, stack top and frame are written first. The collector reads them only after it has seen the count drop.
3. **A stopped thread does not change its roots or touch a Java object** until it is running again. What its blocking call does to the stack below `stack_top` is not scanned. References that its caller holds are in the saved registers or above `stack_top`.
4. **No lost wakeup.** The collector waits for the count and the mutators wait for the flag, each checking under the lock that the condition variable releases.
5. **A resuming thread sees everything the collection wrote**: moved references, emptied allocation runs, cleared marks.
6. **No deadlock through other locks.** A thread never allocates, polls or calls Java while holding a mutex that a running thread can wait for, and releases mutexes before `sb_gc_leave_safe`, which can block.
7. **A request to stop reaches every running thread**: by its stack limit at the next method entry, by the flag at the next loop back edge, and by the allocator.

## Cost

Every blocking call takes the lock twice, and broadcasts the condition variable twice, although a collection is rarely running. `SPACEBOUND_GC_LOCK_STATS=1` reports at exit, per transition, how often the lock was taken, how often it was held by another thread, how long the waits were, and how long threads were parked for a collection.

## Safe regions without the lock (`SPACEBOUND_GC_FAST_SAFE=1`, experimental)

`sb_gc_running` and `sb_gc_collecting` are atomic, and every access to them is sequentially consistent. The collector and a thread in transition each write their own variable and then read the other's:

| | writes | then reads |
|---|---|---|
| collector, under the lock | `sb_gc_collecting = 1` | `sb_gc_running` |
| `sb_gc_enter_safe` | `sb_gc_running - 1` | `sb_gc_collecting` |
| `sb_gc_leave_safe` | `sb_gc_running + 1` | `sb_gc_collecting` |

In the single order of these operations at least one side sees the other's write.

- **Entering.** If the thread sees the flag clear, the collector's later load includes the decrement. If it sees it set, it takes the lock and broadcasts. The collector holds the lock between its load and its wait, so the broadcast cannot be lost (invariant 4).
- **Leaving.** If the thread sees the flag clear, the collector either has not started, and its load will include the increment, or has finished, and its store of 0 happens before the thread's load (invariants 1 and 5). If it sees the flag set, it takes the lock, takes the increment back, and waits as without the option. While the collector counted it as stopped, it ran only this code: no Java, and no write to its saved registers (invariant 3).
- **The count can be high for a moment** while such a thread is on its way to the lock. A collector that sees it waits and is woken by the decrement. One that has already proceeded does not look again.
- **Roots.** The registers, stack top and frame are written before the decrement, which is a release. The collector's load of the count is an acquire of the chain of all such operations (invariant 2).

The other transitions take the lock as before. Their updates of the count are the same atomic operations.

### Testing

- `Tests/RuntimeTests/gc_test.c` (in `check-gc.sh`): handshakes that force each order of a transition and a stop, with one thread, in both modes; and threads entering and leaving safe regions while the world is stopped over and over, with a hook (`SB_GC_RACE`) that stalls them between the two steps. None may run while the world is stopped, what it holds must survive moving, `errno` is kept and the count ends exact. A watchdog ends a hang. Each of these changes made the test fail: no broadcast in `sb_gc_enter_safe`, a `sb_gc_leave_safe` that ignores the flag, and one that does not take its count back.
- `GC_TEST_ONLY=stops GC_TEST_SLOW=20` runs those alone, for ThreadSanitizer (`-fsanitize=thread`), which reports nothing on macOS arm64.
- `fixtures/gc/src/GcTransitions.java`: sockets, monitors, park and unpark, interrupts and short-lived threads over a live heap, compared with the JVM, also with verification and stress.

### What it gains

The Spring Boot program of `fixtures/boot` (`scripts/bench-boot.py`), `--release`, JDK 27.0.1, Apple M5 Max (18 cores), macOS 27.3, load generator on the same machine. "Unchanged" is the compiler before this work. POST requests per second, medians of 5 alternating rounds:

| Connections | 1 | 4 | 10 | 32 | 128 | 256 |
|---|---|---|---|---|---|---|
| Unchanged | 12,216 | 34,973 | 42,175 | 29,898 | 19,913 | 17,244 |
| Switch off | 12,222 | 34,455 | 42,727 | 29,293 | 20,482 | 17,710 |
| Switch on | 12,209 | 35,723 | 44,873 | 41,165 | 21,792 | 17,429 |
| HotSpot | 28,537 | 94,391 | 122,399 | 134,792 | 134,287 | 131,675 |

Seven more rounds at 10 and 32, median and range:

| POST | unchanged | switch off | switch on |
|---|---|---|---|
| requests/s, 10 | 41,482 [40,722–41,683] | 41,538 [41,376–42,303] | 44,102 [43,583–44,278] |
| requests/s, 32 | 29,983 [25,653–31,406] | 27,787 [26,020–28,981] | 42,268 [39,952–44,822] |
| server CPU s per 60,000, 10 | 7.47 | 7.40 | 6.52 |
| server CPU s per 60,000, 32 | 14.20 | 14.78 | 9.29 |
| p50 ms, 32 | 0.59 | 0.66 | 0.34 |
| p99 ms, 32 | 11.81 | 11.82 | 11.30 |

- **Gain:** 6% more POST requests per second at 10 connections and about 40% more at 32, with less CPU. GET behaves alike.
- **No gain** at 1 and 4 connections, where the lock is rarely held, or at 128 and 256. At 256, GET was lower with the switch (20,669 requests/s against 21,880 and 23,329).
- **Unchanged:** the number and length of collections (p50 about 7 ms from 10 connections up), peak memory beyond noise, p99 beyond 32 connections, and the binary (120 bytes more than before, with the counters).
- **The lock is not why throughput falls beyond 10 connections.** The program without it still falls to a fifth of HotSpot's rate at 128 and beyond. Why is not known.

In the counted runs, the transitions found the lock held about 340,000 times at 10 connections and waited 3 s in all, and never with the switch on. That is separate from waiting for a collection, which the switch does not change. Counted runs are not timed.

### Not tested

Linux, x86_64, JDKs other than 27, runs of hours, and a machine with few cores.
