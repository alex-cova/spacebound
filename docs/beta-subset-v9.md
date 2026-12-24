# Spacebound Beta subset v9

**Status:** FROZEN 2026-12-23.
**Compiler state:** compliant on the evidence below. Audit verdict: **GO** for the scope this file defines.
**Authority:** this file is the Beta contract from this freeze forward. [`docs/beta-subset-v8.md`](beta-subset-v8.md) (v8, frozen 2026-12-23), [`docs/beta-subset-v7.md`](beta-subset-v7.md) (v7), [`docs/beta-subset-v6.md`](beta-subset-v6.md) (v6), [`docs/beta-subset-v5.md`](beta-subset-v5.md) (v5), [`docs/beta-subset-v4.md`](beta-subset-v4.md) (v4), [`docs/beta-subset-v3.md`](beta-subset-v3.md) (v3), [`docs/beta-subset-v2.md`](beta-subset-v2.md) (v2), and [`docs/beta-subset.md`](beta-subset.md) (v1) are kept unmodified as history; where the nine disagree, this file wins.
**Evidence:** unit probes with JVM byte-parity (LogProbe, ClsProbe, MethProbe, DefProbe, StmProbe, CofProbe), the Spring DI inventory (commons-logging 108, `reflect.Method` 26, `java.lang.Class` 28, `java.util.stream` 12 — all zero after, net total 827 → 681 with zero newly failing callers), and the `swift test` / `scripts/ci.sh` / `check-phase4/7/8/9` / `check-reflection` / `check-fwprobe` gates, all green on 2026-12-23 (JDK 21).

A later change to this contract needs a new freeze. Expanding the subset requires compile+run evidence against the JVM, or an explicit reject diagnostic.

## Rules

Unchanged from v8 (in-subset matches; out-of-subset fails the build with class, method, and offset; no silent stubs; unverified is out; independent probes required).

## Platform and toolchain

Unchanged from v8 (macOS arm64, Spacebound 0.1.x, native executable, JAR/dir/`.class` inputs, `--release 17`/`21` only, `--no-default-jdk` and pinned-JDK default builds, `--reflection=full`, JDK 21 parity, no GC, real threads).

## In subset

### New in v9 (all matched the JVM on 2026-12-23)

| Feature | Evidence |
|---|---|
| Commons-logging `LogFactory.getLog(Class/String)` returning a shared no-op logger; all six `is*Enabled` answer false; all twelve write overloads elided (commons-logging ships major-52 bytecode, below the 61/65 gate, so the classes never load — the intrinsics bypass loading entirely) | LogProbe compiles clean; level checks and elided writes observed natively (JVM prints via JUL: documented divergence below) |
| `Class.forName` 3-arg (loader and init flag drop: one loader, eager init) | ClsProbe MATCH (`forName3=java.lang.String`) |
| `Class.isEnum`/`isSynthetic` from class-file flags (`0x4000`/`0x1000`) in the reflect bundle | ClsProbe MATCH (`isEnum=true,false`, `isSynthetic=false`) |
| `Class.toString` (`class `/`interface ` prefix; bare name for primitives/void) | ClsProbe MATCH (`class java.lang.String\|int\|interface java.util.List\|class [I`) |
| `Class.asSubclass` (token on success; `ClassCastException` carrying `toString()` on mismatch) | ClsProbe MATCH (`asSubclass=java.lang.Integer`, `asSubclass-fail=class java.lang.String`) |
| `Class.getClassLoader0` answering the application loader; `Class.getDeclaredAnnotation` sharing the `getAnnotation` query (no `@Inherited` split) | ClsProbe MATCH (`loader0=true` via `--add-opens` JVM oracle; `declAnno=probe`) |
| `Method.equals` (declaring class plus bundle entry) with a consistent `hashCode` | MethProbe MATCH (`eq=true,false,false,false`, `hash=true`) |
| `Method.toString` in the JDK header format (modifiers, `default`, return/declaring/parameter/throws type names) | MethProbe MATCH (three signatures incl. `int[],double[][]` params and `throws`, byte for byte) |
| `Method.isDefault` (public non-abstract non-static on an interface); `AccessibleObject.isAccessible` answering the stored flag for Field/Method/Constructor | DefProbe MATCH (`def=true,false`, `defStr=public default void MethProbe$WithDefault.run()`); MethProbe MATCH (`isAcc=false` → `true` after `setAccessible`) |
| `Method.getDeclaredAnnotation` sharing the `getAnnotation` query (no `@Inherited` split) | ClsProbe MATCH (`declAnno=probe`) |
| Empty-model streams: `Stream.empty/of`, `StreamSupport.stream`, `skip`/`distinct`/`flatMap` pass-through, `anyMatch=false`/`allMatch=true`/`findFirst=Optional.empty`, `collect` over `toList/toSet/joining/toCollection/Collector.of` | StmProbe exact rows (`join=`, `any=false,true`, `first=Optional.empty`, `tocol=[]`); CofProbe MATCH (`of=[]`, `ofFin=[]`) |
| `Collector.of` (4-arg, array, and `Set` overloads) with `IDENTITY_FINISH` short-circuiting the finisher; `Collector$Characteristics` as a stand-in enum (array allocation maps to `Object` meta) | CofProbe MATCH (finisher `x->null` correctly skipped under `IDENTITY_FINISH`) |

### Carried from v8 (ready rows, not re-probed in this freeze)

All v8 rows. The fwprobe class/annotation probes and the phase9 admit probes re-observed green on the v9 binary.

Still must-fix (carried, not re-probed): none.

## Out of subset

The v8 table, plus:

| Feature | Result |
|---|---|
| `Class.getModule/getEnclosingClass/getDeclaredClasses/getProtectionDomain/getResource/getResourceAsStream/setSigners/newInstance/getEnumConstants/getRecordComponents/getGenericSuperclass/toGenericString/isAnonymousClass/isMemberClass/isRecord/isSealed` (need modules, resources, protection domains, signer tables, nest/outer metadata, generic signatures, enum/record tables) | Loud runtime abort naming the method |
| `Method.getDefaultValue/getGenericParameterTypes/getGenericReturnType/toGenericString/getAnnotatedReturnType/getParameters` (need `AnnotationDefault`, Signature, `AnnotatedType`, and parameter-name data) | Loud runtime abort naming the method |

## Documented divergences inside the subset

The v8 list, plus:

- Commons-logging has no backend: level checks answer false and all writes are dropped, so log output never appears (the JVM routes through JUL). Logging must not carry program semantics.
- The closed-image stream is always empty: `of`/`Arrays.stream` sources drop their elements, so `collect` answers always describe the empty input (`toList`→`[]`, joining→`""`, general collectors→`finisher(supplier())`, or the container under `IDENTITY_FINISH`). Terminals on nonempty streams misreport.
- Empty `List`/`Set` singletons print identity `toString` (`java.util.List@…`) rather than `[]`; `ArrayList` and other real collections print normally. Pre-existing helper behavior, unchanged by the `collect` routing.
- `Class.asSubclass` failure messages use `toString()` (the JDK message); `Class.newInstance` stays a loud trap (use `getDeclaredConstructor().newInstance()`).
- `Method.isAccessible` answers the stored flag only; `Method.equals` on proxies or non-bundle Method instances is out of subset.
