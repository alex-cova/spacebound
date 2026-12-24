# Spacebound Beta subset v10

**Status:** PROPOSED 2026-12-24. Not frozen: the gates below still have to run on macOS arm64.
**Authority:** once frozen, this file replaces [`docs/beta-subset-v9.md`](beta-subset-v9.md) (v9, frozen 2026-12-23). v9 and earlier are kept unmodified as history. Everything not listed here is unchanged from v9.
**Evidence:** `scripts/check-streams.sh` and `swift test`, run on Linux x86_64 with OpenJDK 21.0.13 and local stand-ins for the Darwin headers and the SwiftPM dependencies. That is development evidence, not platform evidence.

## Why v10

v9 listed "empty-model streams" as in subset: every source dropped its elements, so terminals on nonempty input returned wrong answers. That broke the contract's own rule against silent stubs. v10 replaces the model with a real pipeline and rejects the rest at build time.

## In subset

Sequential `java.util.stream.Stream` over references. Callbacks run lazily, one element at a time, in the JDK's order, with the JDK's short-circuiting. A stream used twice throws `IllegalStateException`.

| Kind | Supported |
|---|---|
| Sources | `Collection.stream()` (virtual, so an override wins), `Stream.of` (both overloads), `Stream.empty`, `Arrays.stream(T[])` |
| Intermediate | `filter`, `map`, `flatMap`, `distinct`, `sorted(Comparator)`, `skip` |
| Terminal | `forEach`, `toList` (the JDK's unmodifiable list), `anyMatch`, `allMatch`, `findFirst`, `collect(Collector)` |
| Collectors | `toList` (`ArrayList`), `toSet` (`HashSet`), `joining()`, `joining(delimiter)`, `toCollection`, `Collector.of` (with and without a finisher) |

`Stream.toList`, `Collectors.toList`, and `Collectors.toSet` build JDK collections, so they need the default JDK classes and are rejected under `--no-default-jdk`.

Iterating or printing a `HashSet` now compiles too, because streams over sets need the same JDK classes.

## Out of subset

| Feature | Result |
|---|---|
| Every other call on a `java.util.stream` type (`count`, `limit`, `sorted()`, `reduce`, `mapToInt`, `IntStream`, other `Collectors`, ...) | Build diagnostic naming the calling method, offset, and stream call |
| `parallelStream`, `Arrays.stream` over primitives or a range | Same |
| `StreamSupport.stream` (accepted by v9, always empty) | Same |
| `Collector.of` with a `Set` of characteristics, or a finisher and no characteristics array (accepted by v9) | Same. JDK 21 has no such overloads |
| A class that implements `Stream` or `Collector` | Build diagnostic naming the class |
| `Collection.stream()` when an application collection overrides `spliterator()` | Build diagnostic naming the class |

## Documented divergences

- An uncaught exception from a callback prints no `java.util.stream` frames in its stack trace.
- `sorted` is stable and gives the JVM's order, but calls the comparator on different pairs. A comparator with side effects, or one that breaks its contract, can tell.
- Changing a collection from inside its own pipeline still throws `ConcurrentModificationException`, but at the next element. The JVM's `ArrayList` finishes the traversal first.
