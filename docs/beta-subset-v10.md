# Spacebound Beta subset v10

**Status:** FROZEN 2026-12-24.
**Authority:** this file is the Beta contract from this freeze forward and replaces [`docs/beta-subset-v9.md`](beta-subset-v9.md) (v9, frozen 2026-12-23). v9 and earlier are kept unmodified as history; where they disagree, this file wins. Everything not listed here is unchanged from v9.
**Evidence:** `swift test` (95 tests), all thirteen scripts in `scripts/ci.sh`, and `scripts/check-opt-levels.sh`, green on macOS arm64 at commit 648bb33 on 2026-12-24 ([CI run](https://github.com/alex-cova/spacebound/actions/runs/51603976852), Swift 6.3.3, Corretto 21.0.13, and 27.0.1 for phase 5).

A later change to this contract needs a new freeze.

## Why v10

- v9 listed "empty-model streams" as in subset: every source dropped its elements, so terminals on nonempty input returned wrong answers. That broke the contract's own rule against silent stubs. v10 has a real pipeline and rejects the rest at build time.
- v9 said "no GC". Compiled programs now free unreachable objects.
- Enums in default builds printed `null` names and had ordinal 0, although their row said ready.

## Platform and toolchain

Unchanged from v9, except:

| Item | v10 |
|---|---|
| Memory | Unreachable objects are freed, cycles included, by a stop-the-world mark-sweep collector. On by default; `SPACEBOUND_GC=0` turns it off. See [`docs/garbage-collection.md`](garbage-collection.md) |
| Optimization | `-O0` (default) and `-O2`. Both give the same results |
| Precompiled libraries | Runtime ABI 8. `.sbmeta` libraries built for v9 must be rebuilt |

## In subset

| Feature | Evidence |
|---|---|
| Garbage collection, `System.gc()` | `check-gc.sh`: collector unit test, and fixtures that match the JVM with collection off, on, and forced |
| `-O2` builds | `check-opt-levels.sh`: every parity script at both levels, against the JVM and each other |
| Enums in default builds: `name`, `ordinal`, `valueOf`, class literals | `check-enums.sh` MATCH, with and without `--reflection=full` |
| `Class` values used as plain objects: printing, concatenation, `equals`, `hashCode`, `HashMap` keys | `check-classes.sh` MATCH |
| Streams, as listed below | `check-streams.sh` MATCH, and one diagnostic per rejected call |

### Streams

This was the state of v10. Now the JDK's own `java.util.stream` is compiled, and none of its calls is rejected.

Sequential `java.util.stream.Stream` over references. Callbacks run lazily, one element at a time, in the JDK's order, with the JDK's short-circuiting. A stream used twice throws `IllegalStateException`.

| Kind | Supported |
|---|---|
| Sources | `Collection.stream()` (virtual, so an override wins), `Stream.of` (both overloads), `Stream.empty`, `Arrays.stream(T[])` |
| Intermediate | `filter`, `map`, `flatMap`, `distinct`, `sorted(Comparator)`, `skip` |
| Terminal | `forEach`, `toList` (the JDK's unmodifiable list), `anyMatch`, `allMatch`, `findFirst`, `collect(Collector)` |
| Collectors | `toList` (`ArrayList`), `toSet` (`HashSet`), `joining()`, `joining(delimiter)`, `toCollection`, `Collector.of` (with and without a finisher) |

`Stream.toList`, `Collectors.toList`, and `Collectors.toSet` build JDK collections, so they need the default JDK classes and are rejected under `--no-default-jdk`.

Iterating or printing a `HashSet` now compiles too, because streams over sets need the same JDK classes.

### Carried from v9

All v9 rows, except its two stream rows (empty-model streams and `Collector.of`), which the list above replaces.

Still must-fix:

- Calling a method through an interface on a built-in class can crash the compiled program. This includes `compareTo`, `toString`, `equals` and `hashCode` through `Comparable`, so generic code such as `<T extends Comparable<T>> T max(T a, T b)` crashes for `Integer` and `String`; `equals` and `hashCode` through `CharSequence`; and `Type.getTypeName()` on a `Class`. `CharSequence.toString()`, calls through `Object`, string concatenation, and interfaces on application classes work. Seen on Linux x86_64; not run on macOS arm64. Not new in v10.

## Out of subset

The v9 table, plus:

| Feature | Result |
|---|---|
| Every other call on a `java.util.stream` type (`count`, `limit`, `sorted()`, `reduce`, `mapToInt`, `IntStream`, other `Collectors`, ...) | Build diagnostic naming the calling method, offset, and stream call |
| `parallelStream`, `Arrays.stream` over primitives or a range | Same |
| `StreamSupport.stream` (accepted by v9, always empty) | Same |
| `Collector.of` with a `Set` of characteristics, or a finisher and no characteristics array (accepted by v9) | Same. JDK 21 has no such overloads |
| A class that implements `Stream` or `Collector` | Build diagnostic naming the class |
| `Collection.stream()` when an application collection overrides `spliterator()` | Build diagnostic naming the class |
| `WeakReference`, `SoftReference` (carried) | Build diagnostic |

## Documented divergences

The v9 list, without its always-empty stream entry, plus:

- Finalizers never run. This is not diagnosed.
- There is no heap size option, and running out of memory ends the process instead of throwing `OutOfMemoryError`.
- Stacks are scanned conservatively, so some garbage can live longer than on the JVM.
- An uncaught exception from a callback prints no `java.util.stream` frames in its stack trace.
- `sorted` is stable and gives the JVM's order, but calls the comparator on different pairs. A comparator with side effects, or one that breaks its contract, can tell.
- Changing a collection from inside its own pipeline still throws `ConcurrentModificationException`, but at the next element. The JVM's `ArrayList` finishes the traversal first.

## What this freeze does not do

- It does not authorize Spring. The Spring inventory was not re-run after v9, and the newly rejected stream calls may add diagnostics to it.
- It does not cover `check-features.sh`, which still fails to build, or the checks that need a `test.jar` that is not in the repository.
- It does not modify v1–v9: those files stay byte-identical.
