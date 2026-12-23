# Native reflection evidence (2026-12-23, JDK 21.0.11-oracle, runtime ABI 4)

Byte-identical to the JVM throughout: `scripts/check-reflection.sh`
(`REFLECTION PASSED`) and `scripts/check-fwprobe.sh` (`FWPROBE PASSED`),
both re-run for this freeze. Full mode only (`--reflection=full`).

- `ReflFields`: all 8 primitive `Field` gets, widening sets
  (`Byte`->`int`, `Integer`->`double`), static fields, `set` type
  mismatch (IAE), null-receiver NPE, nestmate-private without override,
  `setAccessible` flip, same-package and protected fields, `getFields` /
  `getDeclaredFields` counts, `getName` / `getType` / `getModifiers` /
  `getDeclaringClass` / `isSynthetic` / `isEnumConstant`, missing-field
  `NoSuchFieldException`.
- `ReflInvoke`: constructor overloads (incl. private + `setAccessible`),
  method overload resolution, static invoke, private-method access
  control, varargs strictness (spread rejected, array pass-through, null
  array passes null, wrong array type rejected), boxed-actual widening,
  arity / null-receiver / bad-argument / bad-receiver errors with JDK
  message prefixes, `InvocationTargetException` with cause chains,
  abstract (`InstantiationException`) and enum (`IllegalArgumentException`
  with message) constructors, cross-package protected denial vs
  subclass-protected allowance, `canAccess` flips, return/parameter/
  exception-type metadata, bridge/synthetic flags, constructor
  declarer/modifiers/parameter metadata, varargs-constructor
  pass-through.
- `FwInject`: DI-style container (construct, private-field inject, init
  call, config read) — MATCH.
- `FwProxy`: direct proxy call, reflective `Method.invoke` on a proxy
  receiver (routes through the invocation handler), reflective handler
  call — MATCH.
- `FwAnno`: annotation-driven dispatch rejects at build time, see
  `FwAnno.reject.log` (`getAnnotation` is P1).

## What changed for this slice

- `Sources/Codegen/Codegen.swift`: generated per-class
  `__invoke`/`__construct` switches (vtable-slot virtual dispatch;
  direct calls for static/private; proxy receivers routed to the
  invocation handler), ~20 new reflection hooks with closed-list
  intrinsic entries.
- `Sources/Codegen/Layout.swift`: intrinsic entries for the new hooks.
- `Sources/Driver/Toolchain.swift`: runtime ABI 3 -> 4 (bundles carry
  class modifiers and nest hosts; older archives rejected loudly).
- `runtime/`: nestmate/package/subclass access rules, instantiation
  checks ordered before access checks per measured JDK order.
- `scripts/check-phase9.sh`: pinned ABI now derives from
  `Toolchain.swift` instead of hardcoding 2.
- Latent fixes: public method lookup comparator, `getDeclaringClass`
  hook shadowing, superclass guard declares, metadata-only guard
  definitions, registration string-constant ordering, duplicated
  `NoSuchMethodException` builtin.

## Known gaps (carried, not authorized)

- Protected receiver narrowing (JLS 6.6.2.1 caller side only).
- `IllegalArgumentException` from argument conversion carries no message.
- `Constructor.getName` has no hook (fails loudly).
- Annotations, generics reification, class-path scanning beyond
  `forName` (P1+).
