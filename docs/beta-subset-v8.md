# Spacebound Beta subset v8

**Status:** FROZEN 2026-12-23.
**Compiler state:** compliant on the evidence below. Audit verdict: **GO** for the scope this file defines.
**Authority:** this file is the Beta contract from this freeze forward. [`docs/beta-subset-v7.md`](beta-subset-v7.md) (v7, frozen 2026-12-23), [`docs/beta-subset-v6.md`](beta-subset-v6.md) (v6), [`docs/beta-subset-v5.md`](beta-subset-v5.md) (v5), [`docs/beta-subset-v4.md`](beta-subset-v4.md) (v4), [`docs/beta-subset-v3.md`](beta-subset-v3.md) (v3), [`docs/beta-subset-v2.md`](beta-subset-v2.md) (v2), and [`docs/beta-subset.md`](beta-subset.md) (v1) are kept unmodified as history; where the eight disagree, this file wins.
**Evidence:** `check-fwprobe.sh` (`FwClassQuery` MATCH plus four loud-trap negatives, all green), the Spring DI-only inventory 1547 → 1307 diagnostics (240 methods fixed, zero newly failing, v6 admits included), the full Boot closure 1929 → 1676 (253 methods fixed, zero newly failing), and the `swift test` / release `swift build` / `check-phase4/5/7/8/9` / `check-reflection` / `check-fwprobe` gates, all green on 2026-12-23 (JDK 21; phase5 under JDK 27 as before).

A later change to this contract needs a new freeze. Expanding the subset requires compile+run evidence against the JVM, or an explicit reject diagnostic.

## Rules

Unchanged from v7 (in-subset matches; out-of-subset fails the build with class, method, and offset; no silent stubs; unverified is out; independent probes required).

## Platform and toolchain

Unchanged from v7 (macOS arm64, Spacebound 0.1.x, native executable, JAR/dir/`.class` inputs, `--release 17`/`21` only, `--no-default-jdk` and pinned-JDK default builds, `--reflection=full`, JDK 21 parity, no GC, real threads).

## In subset

### New in v8 (all matched the JVM on 2026-12-23)

| Feature | Evidence |
|---|---|
| `Class.isArray/isInterface/isAnnotation/isPrimitive` from closed-image metadata (no compiled `java.lang.Class`, never vtable-dispatched) | `FwClassQuery` MATCH (classes, interfaces, annotations, primitives, arrays, void) |
| `Class.isAssignableFrom` with array covariance, primitive identity, and null-argument NPE | `FwClassQuery` MATCH (9 assignability rows incl. `Cloneable`/`Object` over arrays) |
| `Class.getSuperclass` (null for interfaces/primitives, `Object` for arrays) | `FwClassQuery` MATCH |
| `Class.getModifiers` from the reflect bundle (ACC_SUPER masked), builtin stand-ins from a 98-row measured table, arrays/primitives/void `0x411` | `FwClassQuery` MATCH (incl. member-class `0x9`/`0x609`/`0x2609` via InnerClasses inner flags) |
| `Class.getInterfaces` returning direct superinterfaces in declaration order; primitives empty; arrays `[Cloneable, Serializable]` | `FwClassQuery` MATCH (`Derived` reports `[Sub]` only, not the transitive set) |
| `Class.componentType` (and existing `getComponentType`) answering primitive tokens for primitive-element arrays | `FwClassQuery` MATCH (`int[].class.componentType()` is `int.class`) |
| `Class.arrayType` (void throws `UnsupportedOperationException` with the JDK message) | `FwClassQuery` MATCH (message diffed byte for byte) |
| `Class.getPackageName/getTypeName/getCanonicalName` for top-level classes, primitives, and arrays | `FwClassQuery` MATCH |
| `Class.cast` (null passes, failures throw `ClassCastException`) | `FwClassQuery` MATCH (exception class diffed; messages stay with the checkcast machinery) |
| `Modifier.isPublic/isPrivate/isProtected/isStatic/isFinal/isSynchronized/isVolatile/isTransient/isNative/isInterface/isAbstract/isStrict` as pure integer bit tests | `FwClassQuery` MATCH |
| Nested-class `getModifiers` reads the class's own InnerClasses entry (member/local/anonymous), searched deterministically across loaded classfiles | `FwClassQuery` MATCH; JDK-oracle probe (member `0x9`, local/anonymous `0x0`) |

### Carried from v7 (ready rows, not re-probed in this freeze)

All v7 rows (volatile atomics, `onSpinWait`, and every earlier row). The fwprobe annotation probes re-observed MATCH/loud on the v8 binary; the phase9 admit probes re-observed.

Still must-fix (carried, not re-probed): none.

## Out of subset

The v7 table, plus:

| Feature | Result |
|---|---|
| `Class.getCanonicalName` on nested/local/anonymous classes (needs InnerClasses spellings) | Loud runtime abort naming the method |
| `Class.getTypeParameters` on classes/interfaces (needs the Signature attribute); primitives and arrays answer empty | Loud runtime abort naming the method |
| `Method.getTypeParameters` (needs the Signature attribute) | Loud runtime abort naming the method |
| `Class.getInterfaces` without direct-interface metadata (builtin stand-ins, proxies) or naming an uncompiled interface | Loud runtime abort naming the method (and the missing interface) |

## Documented divergences inside the subset

The v7 list, plus:

- `getModifiers` on lambda and proxy tokens answers 0 (no modifiers are registered for them); no subset caller observes it through `getModifiers` today.
- `getComponentType` on primitive-element arrays now answers the primitive token instead of null; this matches the JVM (the old null was a latent bug, unpinned by any gate).
- The two hand-added builtin-modifier rows (`TypeVariable` 0x601, `UnsupportedOperationException` 0x1) match the JDK declarations; the gate re-verifies the queried rows.

## Acceptance probes

Compliance is the conjunction of these on the release binary, JDK 21:

**Must match JVM** — every v7 MATCH row **plus** `check-fwprobe.sh`: `FwClassQuery`.

**Must reject** — every v7 REJECTED row (unchanged).

**Must throw loudly at run time** — every v7 loud-throw row **plus** `check-fwprobe.sh`: `canontrap`, `tpvars`, `builtiniface`, `methodtp` (each exits non-zero with the method named on stderr).

## What this freeze does not do

- It does not authorize Spring: the DI-only probe stands at 1307 diagnostics and the full Boot closure at 1676 (down 240/253 methods on this freeze, zero newly failing). The top remainder is commons-logging `Log`/`LogFactory` (179, behind the pre-61 bytecode gate), then `Class` (40, scattered across `getModule`, `getEnclosingClass`, 3-arg `forName`, `isSealed`/`isRecord`/`isEnum`, and nest queries), `reflect.Method` (35), and streams (33).
- It does not modify v1–v7: those files stay byte-identical.
