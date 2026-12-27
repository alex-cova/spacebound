# java.base blocker slices — 2026-12-26 (18-suite run, macOS arm64)

Regenerated `docs/java-base-blockers.tsv`, `docs/java-base-inventory.tsv` and
`docs/java-base-packages.tsv` with `scripts/java-base-inventory.sh` including
the new `javabase` suite and `phase5` (JDK 27):

`jvm`, `core`, `javabase`, `xml`, `serialization`, `spring`, `reflection`,
`phase9`, `classes`, `streams`, `gc`, `v9`, `fwprobe`, `phase6`, `enums`,
`https`, `phase4`, `phase5`.

## Totals

- `VERIFIED`: 13,494 (was 13,087, +407)
- `IMPLEMENTED_UNVERIFIED`: 33,203
- `MISSING`: 2,058 (was 2,380, -322)
- `BLOCKED`: 2,754 (same as baseline)
- `UNSUPPORTED_BY_DESIGN`: 11,468
- compiled 44,019 (11,847 verified), runtime 2,283 (1,461 verified),
  substituted 395 (186 verified)

## Slices

- **Class metadata** (`fixtures/javabase/src/ClassMetadata.java`):
  `Class.forName`/`forName0`, `isHidden`, raw annotations/type annotations,
  enclosing method/constructor, declaring/simple binary names, nest host and
  members, permitted subclasses, record components, annotated superclass and
  interfaces, protection domain, modifiers/access flags and `getClasses`.
  `Class.isHidden`, `getRawTypeAnnotations`, `getEnclosingMethod0` and the
  other Class blockers no longer appear in `probe.log`; the `java/lang/Class`
  row is 78 VERIFIED / 69 MISSING with 0 blocked methods.
- **Host locale adapter** (`fixtures/javabase/src/HostLocale.java`):
  Core Foundation implementations of all 26 `HostLocaleProviderAdapterImpl`
  natives (display language/script/country/variant/currency, time zones,
  date/number patterns, date/time symbols, calendar data and calendar names).
  The adapter row is 44 VERIFIED / 3 IMPLEMENTED_UNVERIFIED / 0 MISSING with
  0 blockers, and no `HostLocaleProviderAdapterImpl` group remains in
  `docs/java-base-blockers.tsv`.
- **Thread carrier** (`fixtures/javabase/src/ThreadCarrier.java`):
  `Thread.currentCarrierThread`, carrier thread locals, stack trace/trace id
  helpers; `ThreadLocal` is 18 VERIFIED and `Thread.currentCarrierThread` is
  VERIFIED.
- **Optional, reflection and method handles**
  (`fixtures/javabase/src/OptionalReflection.java`): Optional/OptionalInt/
  OptionalLong/OptionalDouble APIs, `Array` reflection, methods/constructors/
  fields/parameters, `MethodHandle`/`MethodHandles.Lookup` and
  `MethodHandles.classData`/`classDataAt`. `java/util/Optional` is 20 VERIFIED
  with 0 MISSING; `java/lang/reflect/Array` is 20 VERIFIED; reflection
  `DirectMethodHandleAccessor$NativeAccessor` and
  `DirectConstructorHandleAccessor$NativeAccessor` native blockers are gone.
