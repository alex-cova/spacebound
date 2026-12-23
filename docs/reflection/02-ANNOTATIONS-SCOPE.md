# Annotations scope (P1)

Goal: `fixtures/fwprobe/src/FwAnno.java` (route by `@Route` value)
MATCHES the JVM instead of rejecting at build time.

## Current state (evidence)

- `@interface` types and annotated methods already compile. The only
  failure is the query call itself:
  `cannot compile call to unloaded class java/lang/reflect/Method`
  (`docs/audit/beta/evidence/16-reflection-2026-12-23/FwAnno.reject.log`).
  `Method`-typed values can be invoked and array-iterated but not passed
  as call arguments, so `m.getAnnotation(Route.class)` cannot lower.
- No annotation data flows today: `ClassFile` keeps raw
  `AttributeInfo` (including `RuntimeVisibleAnnotations`) but nothing
  parses it, and reflection bundles carry no annotation rows. Only the
  `java/lang/annotation/Annotation` interface shell exists in the runtime.

## Slices (in order; each is landable, none is shippable alone)

1. **Query intrinsics.** Hook `getAnnotation`, `isAnnotationPresent`,
   `getAnnotations`, `getDeclaredAnnotations` on `Class`/`Method`/
   `Field`/`Constructor` receivers, same pattern as the existing
   `invoke`/`getName` hooks. This bypasses loading the reflect classes
   as value types entirely.
2. **Data pipeline.** Parse `RuntimeVisibleAnnotations` (classes,
   methods, fields; method-parameter annotations deferred) in
   `Sources/ClassFile`, thread the rows through Analysis into the
   reflection bundles as (annotation-type, member-values). Member kinds:
   String/primitive/`Class` first; enum/nested-annotation/array members
   throw loudly at query time until supported. Parse
   `AnnotationDefault` too, so omitted members resolve.
3. **Instances.** Synthesize an object implementing the annotation
   interface per query. Recommended spike: reuse the existing
   `DynamicProxy` machinery with a handler that answers members from
   the bundle rows and special-cases `annotationType`/`equals`/
   `hashCode`/`toString` per the `Annotation` contract. Fallback:
   codegen one impl class per annotation type.

## Semantics to carry

- Only `RUNTIME` retention is visible; no `@Retention` defaults to
  `CLASS` (invisible). Retention is read off the annotation type's own
  class file, which must be in-build.
- Missing annotation type at query time throws
  `TypeNotPresentException`, mirroring the JVM.

## Hard rule

The precise build-time reject for annotation queries stays until all
three slices work end to end. Landing slice 1 with no data would return
`null` where the JVM returns an annotation: a silent miscompile, which
is worse than the current loud reject.

## Non-goals (stay loud)

`@Inherited`, `@Repeatable` containers, parameter and `TYPE_USE`
annotations, `AnnotatedType`/`getParameterAnnotations`.

## Acceptance

- `FwAnno` MATCHES; `check-fwprobe.sh` flips that probe from
  precise-reject to diff-clean.
- New negative probes: `CLASS`-retention invisible, missing type
  throws, unsupported member kind throws loudly.
- Contract change recorded in a new `docs/beta-subset-vN.md`; frozen
  docs stay byte-identical.

## Risks

Proxy-based `equals`/`hashCode` spec fidelity; bundle size growth from
annotation rows; retention lookup when the annotation type is only in a
JDK module.
