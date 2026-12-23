# Reflection progress log

## 2026-12-23 — Phase 0: audit + baseline (done)

- Wrote `docs/reflection/01-CURRENT-STATE-AUDIT.md`.
- Baseline: `swift build` clean, `swift test` 35/35, `scripts/ci.sh`
  clean, harness 25 MATCH / 15 REJECTED / 1 STDOUT_DIFF (WorkerThread
  tids), phases 4/5/7/8/9 green (5 under JDK 27, rest under JDK 21).
- No source changes in this phase.

## 2026-12-23 — CLI, rooting, field access (done)

- `--reflection=minimal|full` (`Sources/spacebound/Spacebound.swift`,
  `Sources/Driver/{ReflectionMode,Build}.swift`, `CodegenContext.fullReflection`).
  Full mode roots every code-carrying method of included classes via a
  second reachability run (no clinits), lenient analysis with
  `reflect_omitted` in stats JSON, runtime ABI 2 -> 3 (reflect tables
  grew; old archives fail loudly).
- Bundle entries carry modifiers, field index, exceptions, signatures;
  `register` takes per-class `__rget`/`__rset` (generated switches reusing
  typed guarded field paths; emitted in full mode only, incl.
  metadata-only modules).
- Runtime conversion engine (`to_boolean/byte/char/short/int/long/
  float_bits/double_bits`, `check_ref`, `token_for_slot`), full field
  get/set incl. 8+8 primitive variants with JVM widening, lookup
  (`getDeclaredField`, `getField(s)`), accessibility flags,
  `Field.getName/getType/getModifiers/getDeclaringClass/isSynthetic/
  isEnumConstant`.
- `Refl1` probe MATCHES the JVM in full mode; `swift test` 35/35,
  minimal-mode `R1` unchanged.

Next: method invocation + constructor reflection.

## 2026-12-23 — Method invocation + constructors + access control (done)

- Generated per-class `__invoke`/`__construct` switches over the bundle
  index (`Sources/Codegen/Codegen.swift`: `emitReflectInvoke`,
  `emitReflectConstruct`, `reflectInvokeCase`, `reflectInvokeCall`,
  `reflectCtorTail`, `reflectEmitUnbox`). Instance calls dispatch through
  the receiver vtable slot (overrides and abstract declarations resolve
  virtually); static and private members call directly. Argument handling
  reuses the field conversion engine (JVM widening, `check_ref`);
  conversion failures throw unwrapped, callee throws are wrapped in
  `InvocationTargetException` via `spacebound_reflect_wrap_target`.
  Measured JDK 21 semantics (no packing, strict arity, array
  pass-through, null array passes null) replaced the planned varargs
  packer before it ever shipped.
- Missing compiler hooks added for `Class.getMethod(s)`,
  `Class.getConstructor(s)`, `Method.getModifiers/isVarArgs/getReturnType/
  getParameterTypes/getExceptionTypes/getParameterCount/isBridge/
  isSynthetic`, `Constructor.getDeclaringClass/getModifiers/
  getParameterTypes/getParameterCount/getExceptionTypes/isVarArgs/
  isSynthetic`, plus the closed-list intrinsic entries (`Sources/Codegen/
  Layout.swift`).
- Access control: nestmate-private access via bundle nest hosts
  (`NestHost` attribute, `reflect_caller_class` skips generated
  trampolines), same-package and subclass-protected rules, and
  instantiation checks (abstract/interface `InstantiationException`,
  enum `IllegalArgumentException`) ordered before access checks per
  measured JDK order. Bundles now carry class modifiers and nest hosts;
  runtime ABI 3 -> 4 (`Sources/Driver/Toolchain.swift`; `Universe.swift`
  rejects older archives loudly, `check-phase9.sh` derives the pinned ABI
  from source instead of hardcoding 2).
- Latent bugs fixed along the way: `get_method` passed a char buffer to
  the string-object comparator (all public lookups failed); the generic
  `getDeclaringClass` hook shadowed `Field`/`Constructor` (answered with
  the member object's class); external superclass guards were called
  without declares; metadata-only modules never defined their guard;
  registration-time string constants were interned after the definition
  flush; a duplicated `NoSuchMethodException` builtin from the handoff.
- Differential harness: `scripts/check-reflection.sh` with
  `fixtures/reflection/src/{ReflFields,ReflInvoke,pkg/Helper2}.java`
  (fields incl. 8+8 primitive variants/widening/lookup/metadata, plus
  ctors, overloads, statics, privates, varargs strictness, ITE/cause
  chains, abstract/enum, nestmate/package/protected access, member
  metadata). Both probes MATCH the JVM byte for byte in full mode:
  `REFLECTION PASSED`.
- Regression: `swift test` 35/35; `check-phase4` (4 ok), `check-phase5`
  (23 ok, JDK 27), phase-6 fixtures (16 ok; fulljar part needs the
  absent `test.jar`), `check-phase7` (3 ok), `check-phase8` (8 ok),
  `check-phase9` PASSED (JDK 21).
- Compatibility matrix (full mode; minimal mode keeps the old
  sig-limited C fallback for linked members, everything else fails
  loudly at lookup):
  - Implemented and verified: `getDeclaredMethod(s)`, `getMethod(s)`,
    `getDeclaredConstructor(s)`, `getConstructor(s)`,
    `Method.invoke` (all compilable signatures), `Constructor.
    newInstance`, `Field` get/set incl. primitive variants,
    `setAccessible`/`trySetAccessible`/`canAccess`, `Method` +
    `Constructor` metadata above, `Field` metadata above.
  - Partially implemented: protected access (caller-side rules only;
    the receiver narrowing of JLS 6.6.2.1 is a known gap),
    `Constructor.getName` (no hook yet, fails loudly).
  - Unsupported (fail loudly, P1+): annotations, generics
    reification, proxies, `getParameters`/parameter names,
    `Method.isDefault`.
  - Known message-level divergences (classes always match):
    `IllegalArgumentException` from argument conversion carries no
    message (JDK says "argument type mismatch"); arity and receiver
    errors carry the static JDK prefixes.

## 2026-12-23 — Framework integration probes (done)

- New gate `scripts/check-fwprobe.sh` with `fixtures/fwprobe/src/`
  (`FwInject`, `FwProxy`, `FwAnno`): `FWPROBE PASSED`.
  - DI-style injection (construct + private-field inject + init call +
    config read, all reflective) MATCHES the JVM.
  - Proxy through reflection (`Method.invoke` on a proxy receiver)
    MATCHES: slot dispatch now routes proxies through the invocation
    handler like ordinary virtual calls (previously segfaulted; raw slot
    calls on proxies crash). Metadata-only modules (interfaces,
    body-less classes) now emit `__invoke` so interface dispatch works;
    constructors stay on the loud C fallback there.
  - Annotation-driven dispatch rejects precisely at build time
    (`cannot compile call to unloaded class java/lang/reflect/Method`
    for `getAnnotation`): annotations stay P1.
- PetClinic Kotlin gate still rejects as expected (exit 1,
  `linked=false`, 37849 classes / 8592 methods / 3 diagnostics). The 3
  blockers are subtyping + generics, none reflection dispatch:
  `ManagedProperties` not assignable to `Map`, `ClassFormatException`
  not assignable to `Throwable`, `getGenericParameterType` putfield of
  `Object` into `Type`. Untouched subsystems, pre-existing category.
- Framework matrix: DI-by-reflection works; proxies work direct and
  reflective; annotations, class-path scanning helpers beyond
  `forName`, and generics reification fail loudly (P1+).

Beta paperwork done 2026-12-23: v3 freeze (`docs/beta-subset-v3.md`)
authorizes the P0 reflection surface, evidence
`docs/audit/beta/evidence/16-reflection-2026-12-23/`, README pointers
updated. v1 and v2 stay byte-identical.

## 2026-12-23 — Annotations scoped (P1)

- Scope note `docs/reflection/02-ANNOTATIONS-SCOPE.md`: three slices
  (query intrinsics, annotation data pipeline, proxy-based instances),
  retention semantics, and the hard rule that the loud reject stays
  until all three work end to end. Non-goals: `@Inherited`,
  `@Repeatable`, parameter/`TYPE_USE` annotations.
