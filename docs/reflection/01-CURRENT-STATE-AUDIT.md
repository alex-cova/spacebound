# Current-state audit: reflection in spacebound (2026-12-23)

Baseline: `swift build` clean, `swift test` 35/35, `scripts/ci.sh` clean,
harness 25 MATCH / 15 REJECTED / 1 STDOUT_DIFF, phases 4/5/7/8/9 green
(phase 5 under JDK 27, the rest under JDK 21.0.11-oracle). No GC:
allocation never frees. Closed-world AOT: reachability-driven method
inclusion, per-class vtables, static dispatch, `spacebound_trap_omitted`
for calls to uncompiled methods.

## What already exists

### Per-class reflection bundles (emitted, registered, partly served)

- Emission: `ModuleGen.prepareReflectionRegistry(emittedBodies:)` in
  [Sources/Codegen/Codegen.swift](/Users/alex/Developer/spacebound/Sources/Codegen/Codegen.swift:10671)
  writes `sb_refl_m_<class>` (methods), `sb_refl_c_<class>` (ctors),
  `sb_refl_f_<class>` (fields) LLVM tables plus a
  `spacebound_reflect_register` call per class
  ([Codegen.swift](/Users/alex/Developer/spacebound/Sources/Codegen/Codegen.swift:1501)).
- Every method except `<clinit>` gets a row (name, descriptor,
  isStatic, sig id, fn pointer or null). `fnLinked` requires the body
  to be emitted in the same unit AND a supported signature.
- Shape coverage is a closed `ReflectSigId` enum (~13 shapes: `()V`
  ctors only; `(II)I`, `(String)String`, `(Object)Object`, etc.) in
  `reflectSigId(method:)` ([Codegen.swift](/Users/alex/Developer/spacebound/Sources/Codegen/Codegen.swift:10600)).
  Anything else gets sig 255 (`SPACEBOUND_SIG_UNSUPPORTED`).
- Field rows carry name/descriptor/isStatic only — no byte offset, no
  modifiers, no type beyond the descriptor string
  (`reflectFieldArrayLine`, [Codegen.swift](/Users/alex/Developer/spacebound/Sources/Codegen/Codegen.swift:10737)).

### Runtime registry and dispatch

- Registry: `reflect_registry` list of `spacebound_reflect_bundle_t`
  in [runtime/spacebound_runtime.c](/Users/alex/Developer/spacebound/runtime/spacebound_runtime.c:7506),
  keyed by declaring `spacebound_class_t*`. No lock (same class of bug
  as the fixed intern race; registration happens at startup today).
- Discovery works: `spacebound_class_get_declared_methods`,
  `..._constructors`, `..._fields`, `..._declared_method` (with
  primitive-aware `match_params`/`token_param_type`).
- `spacebound_reflect_method_invoke` dispatches the closed sig set;
  ints come back boxed via `spacebound_integer_valueof`. Gaps: no
  receiver-type check, no arg-count check, no boxing/widening (int
  args are assumed `Integer`), no access-control check, no
  `InvocationTargetException` wrap (target exceptions propagate raw).
- `spacebound_reflect_ctor_newInstance` exists (`spacebound_reflect_ctor_new`
  declared in the header); ctor entries only cover `()V`.
- `spacebound_reflect_field_get` / `field_set` are stubs throwing
  `UnsupportedOperationException`. Field access is unimplemented.
- `spacebound_method_get_name`, `spacebound_method_get_declaring_class`
  exist; most other `Method`/`Field`/`Constructor` metadata getters do not.

### Codegen hooks (intrinsics)

`isIntrinsic` in [Sources/Codegen/Layout.swift](/Users/alex/Developer/spacebound/Sources/Codegen/Layout.swift:329)
plus emitters in [Sources/Codegen/Codegen.swift](/Users/alex/Developer/spacebound/Sources/Codegen/Codegen.swift:7617)
cover: `Class.forName` (1- and 2-arg; the boolean is ignored),
`getDeclared{Methods,Constructors,Fields}`, `getDeclaredMethod`,
`getDeclaredConstructor`, `Method.invoke`, `Constructor.newInstance`,
`Method.getName`, `Method.getDeclaringClass`, `Array.newInstance`,
`Proxy.newProxyInstance`, `Class.getPrimitiveClass`, plus class-token
metadata (`getName`, `getSimpleName`, `isInstance`, `getComponentType`,
`desiredAssertionStatus`, `getClassLoader`).

### Class identity model

- `forName` returns the `spacebound_class_t*` metadata pointer as the
  token (`spacebound_class_for_name`,
  [spacebound_runtime.c](/Users/alex/Developer/spacebound/runtime/spacebound_runtime.c:7690)).
  Class literals (`ldc Class`) go through `emitClassToken`
  ([Codegen.swift](/Users/alex/Developer/spacebound/Sources/Codegen/Codegen.swift:5619));
  full `ldc` of a class errors `class literals need reflection
  (unsupported)` in some paths. `spacebound_Class_class`,
  `spacebound_Method_class`, `spacebound_Field_class`,
  `spacebound_Constructor_class` metadata globals exist but Method/Field
  wrapper objects are allocated fresh per lookup (no caching, and no
  accessibility state yet — nothing to share or diverge).

### Reachability: no reflection awareness

`computeReachability` in
[Sources/Analysis/Reachability.swift](/Users/alex/Developer/spacebound/Sources/Analysis/Reachability.swift)
does not model `forName`, `getDeclared*`, or reflective invoke: bundle
methods live or die by ordinary reachability, and invoking an unlinked
entry throws `IllegalStateException("reflect invoke not linked")` at
run time. The existing `recordSite`/`VirtualSite` machinery (used for
`Object.toString` and hook dispatch) is the integration point for
reflection-aware rooting.

### CLI and docs

- No `--reflection` flag. Conventions to follow: `--admit`, `--lib`,
  `--root`, `--no-default-jdk` (see `spacebound build --help`).
- No `docs/reflection/` yet (this file is its first entry).
- Contract: `docs/beta-subset-v2.md` (frozen `docs/beta-subset.md`
  stays byte-identical); scope lines in `README.md`.

## Reuse list

Vtables + `compiledReference`, `instanceLayout` (field offsets),
`parseMethodDescriptor`/`JvmType`, `spacebound_integer_valueof` and
sibling box/unbox helpers, `spacebound_virtual_equals/hash` dispatch
pattern, `match_params` param matching, Mongoose-style probe harness
(`docs/audit/beta/evidence/03-differential/run_harness.py`) for the
differential phase, phase-gate scripts for regression.

## Baseline Java version

JDK 21 (pinned 21.0.11-oracle; phase 5 uses 27.0.0.0-amzn).
Class-file majors accepted: 61/65 only.
