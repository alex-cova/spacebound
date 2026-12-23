# Records, sealed classes, and interning evidence (2026-12-23, JDK 21.0.11-oracle)

Byte-identical to the JVM throughout. The harness now reports
`Modern: MATCH` and `WaitNotify: MATCH` (25 MATCH / 15 REJECTED /
1 STDOUT_DIFF, the latter the known WorkerThread tid divergence).

- `RecSealed`: record `toString`/`equals`/`hashCode`/accessors, a sealed
  interface with record implementations, an exhaustive pattern `switch`
  without `default`, and an `instanceof` pattern.
- `RecEdge`: empty record (`Empty[]`, hash 0), exact hash values
  (`Person[name=Ann, age=30]` hashes to 2045565; nested `Wrap` to
  63412515), compact-constructor normalization (`age=-5` becomes 0),
  `equals` against `null` and a wrong type, a `null` component printing
  as `null`, nested-record `toString`, and `Object`-typed
  concat/`equals` dispatch.
- `SealEx`: abstract sealed class with non-record permitted subclasses,
  exhaustive `switch` without `default`, and a local record inside a
  lambda (`Local[q=7]`, hash 7).
- `InternRace`: 8 threads x 2000 iterations interning fresh
  `substring` strings over 50 keys; every thread observes the same
  canonical instance (`mismatch=0`), and a runtime-built `"l"+"it"`
  interns to the literal (`literal=true`). Stable across 5 runs.
- `Modern` (harness probe): records, sealed hierarchy, pattern switch,
  lambdas, and method references in one image — MATCH.
- Dollar-name record (`record Top$` in `A$B`): `Top$[x=5]` on both.
- `RecPat` / `RecPat2`: record deconstruction patterns in `switch`,
  including nested (`Line(Point, Point)`), guarded
  (`case Point(int x, int y) when x > 0`), `null`, and `default` — all
  MATCH. (The `typeSwitch` code comment that said record patterns fail
  was corrected in this slice.)

## What changed for this slice

- `Sources/Codegen/Codegen.swift`: the `ObjectMethods.bootstrap`
  rejection now calls the existing `emitObjectMethodsIndy` (same
  one-line pattern as the earlier `typeSwitch` wiring); the
  record/sealed class-level rejections are lifted. Record `toString`
  literal fragments go through `spacebound_new_string` like `ldc` —
  passing raw constants to `sb_append_string` read garbage lengths and
  hung in `sb_reserve`. The record name uses `Class.getSimpleName`
  from the record's own `InnerClasses` entry (member `R1$Point` prints
  `Point`, local `SealEx$1Local` prints `Local`, top-level `A$B` keeps
  its `$`). Record `hashCode` seeds 0 per `ObjectMethods` (measured:
  `Point(2,3)` hashes to 65, not `Objects.hash`'s 1026) and hashes ref
  components with `spacebound_virtual_hash` (null-safe virtual dispatch).
- `Sources/Analysis/Reachability.swift`: `Object`-rooted virtual sites
  (the synthetic `toString`/`equals`/`hashCode`/`compareTo` sites and any
  `Object`-typed receiver) now match every newly reachable class, and a
  newly recorded `Object`-rooted site matches all noted classes. The
  ancestor/child walks stop at unloaded middles (`java/lang/Record`,
  `java/lang/Enum`), so record overrides reached only through string
  concatenation previously trapped as omitted. Regression test
  `Object-rooted sites reach overrides under unloaded supers` fails
  without the fix and passes with it.
- `runtime/spacebound_runtime.c`: the intern table (`interned` list) is
  guarded by `intern_mu` in both `spacebound_new_string` and
  `spacebound_string_intern`. Negative control: the pre-fix runtime
  segfaults 2 of 3 `InternRace` runs; the fixed runtime matches 5 of 5.
- `Tests/AnalysisTests/ReachabilityTests.swift`: the regression test
  above (`swift test` 35/35).

## Gates

`swift test` 35/35, `scripts/ci.sh` (release build + tests) clean,
harness 25 MATCH / 15 REJECTED / 1 STDOUT_DIFF, phases 4 (JDK 21), 5
(JDK 27), 7, 8, 9 (JDK 21) all green. Phase 9 must run under JDK 21:
under JDK 27 its admit set pulls `ImmutableCollections.listCopy`,
which references `List.of`, and the archive roots do not cover it.
That failure reproduces with the reachability fix stripped, so it is
environmental, not a regression.
