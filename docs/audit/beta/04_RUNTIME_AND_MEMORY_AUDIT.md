# 04 — Runtime and memory audit

Evidence: `evidence/04-runtime/`.

## Allocation and GC

- `AllocGrow`: RSS grew with live nodes: ~1.7 MB (1k), ~19 MB (50k), ~72 MB (200k). **VERIFIED** growth with live set.
- `AllocDrop`: 8 rounds of 100k unreachable nodes. Native peak RSS **554,516,480** bytes; JVM **109,641,728**. **VERIFIED** unreachable garbage is retained.
- Cyclic graph `a.next.next == a` printed true. **VERIFIED**.
- OOM path (`exit(1)` vs `OutOfMemoryError`) **UNVERIFIED** (not exhausted).
- Source: `calloc`, never frees heap objects. Matches AllocDrop.

## Strings and identity

- Literal `==` and compile-time concat intern: MATCH (`InternEq`).
- `StringBuilder.toString()` not `==` literal: MATCH.
- `new String(...)` rejected, so `intern()` of `new String` **UNVERIFIED**.
- `identityHashCode` stable for same object: MATCH.

## Exceptions

- Pending-flag across caught calls: `PendingFlag` MATCH.
- Uncaught main: MATCH (`Uncaught`).
- Worker throw: JVM reports on worker and `join` returns; native prints `Exception in thread "main"` and exits 1. **VERIFIED_MISMATCH**.
- NPE messages: native `null` vs JVM helpful message. **VERIFIED_MISMATCH**.
- User `getMessage`: **VERIFIED_MISMATCH**.
- `addSuppressed`: **UNVERIFIED** at runtime (probe rejected). Source discards the throwable after checks.

## Threads and monitors

- pthreads exist (`nm -u` shows `_pthread_create`/`_pthread_join`). **VERIFIED**.
- Header comment “single thread” is stale. **SOURCE**.
- `synchronized` no-op. **VERIFIED** lost updates.
- `currentThread` always main. **VERIFIED**.
- `spacebound_pending` is process-global. Worker throw becoming main failure is consistent with that. **VERIFIED** symptom.
- `interrupt` **UNVERIFIED** (probe rejected).
- TSan: `clang -fsanitize=thread` works for trivial C. Generated Spacebound binaries were not rebuilt with TSan (would require intercepting the compiler’s Clang line). Race evidence is the SyncRace/AtomicCas mismatches.

## Atomics and object headers

- `AtomicInteger` CAS loop: lost updates. Source CAS is load/compare/store. **VERIFIED**.
- `AtomicLong.get()` worked (`alGet=1`) but `getClass()` NPE. `spacebound_atomic_long_new` does not set `cls`. **VERIFIED**.
- `FileReader`/`BufferedReader` `getClass()` NPE. Allocators only `calloc`. **VERIFIED**.
- `AtomicInteger.getClass()` MATCH.

## I/O and sockets

- `File.createTempFile` + `delete`: MATCH.
- `ServerSocket` ignores requested port. **VERIFIED**.
- `BufferedReader` 1024 split: **UNVERIFIED** (probe rejected on `File`). Source: `char line[1024]`.
- `close` on user `Closeable`: MATCH (`CloseSide`). JDK stream close as no-op: **UNVERIFIED** as a side-effect probe.

## Linkage / clean machine

Hello native:

- `otool -L`: only `/usr/lib/libSystem.B.dylib`
- No JVM dylibs
- Undefined symbols are libSystem/libc/pthread/socket, not `spacebound_integer_new`
- `new Integer` never linked because the build rejected earlier

## Java vs C semantics summary

The runtime is a small C stand-in, not a JVM. Where it diverges, programs often keep running with wrong answers (concat, format, err, ports, messages) or crash (float concat, stack overflow, omitted vtable slots, null class pointers).
