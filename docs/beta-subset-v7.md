# Spacebound Beta subset v7

**Status:** FROZEN 2026-12-23.
**Compiler state:** compliant on the evidence below. Audit verdict: **GO** for the scope this file defines.
**Authority:** this file is the Beta contract from this freeze forward. [`docs/beta-subset-v6.md`](beta-subset-v6.md) (v6, frozen 2026-12-23), [`docs/beta-subset-v5.md`](beta-subset-v5.md) (v5), [`docs/beta-subset-v4.md`](beta-subset-v4.md) (v4), [`docs/beta-subset-v3.md`](beta-subset-v3.md) (v3), [`docs/beta-subset-v2.md`](beta-subset-v2.md) (v2), and [`docs/beta-subset.md`](beta-subset.md) (v1) are kept unmodified as history; where the seven disagree, this file wins.
**Evidence:** `check-phase4.sh` (`VolatileOps`, `VolatileSpin`, `VolatilePub` MATCH on debug and release binaries), standalone `VolatilePub` runs (3/3 MATCH), emitted-IR inspection (`load atomic`/`store atomic` `seq_cst` with natural alignment), `check-features.sh` delta (all 7 volatile diagnostics gone; only the pre-existing `BufferedReader`/assertions rows remain), and the `swift test` / `ci.sh` / `check-phase5/7/8/9` / `check-reflection` / `check-fwprobe` gates, all green on 2026-12-23 (JDK 21; phase5 under JDK 27 as before).

A later change to this contract needs a new freeze. Expanding the subset requires compile+run evidence against the JVM, or an explicit reject diagnostic.

## Rules

Unchanged from v6 (in-subset matches; out-of-subset fails the build with class, method, and offset; no silent stubs; unverified is out; independent probes required).

## Platform and toolchain

Unchanged from v6 (macOS arm64, Spacebound 0.1.x, native executable, JAR/dir/`.class` inputs, `--release 17`/`21` only, `--no-default-jdk` and pinned-JDK default builds, `--reflection=full`, JDK 21 parity, no GC, real threads).

## In subset

### New in v7 (all matched the JVM on 2026-12-23)

| Feature | Evidence |
|---|---|
| `volatile` field reads/writes of every field type (int, long, float, double, references), static and instance, as sequentially-consistent atomics (JLS 17.4 total order) | `VolatileOps` MATCH (all types, read-modify-write, 64-bit values, null stores) |
| Cross-thread volatile publication and spin-visibility (guards against hoisting/fusing spin loads; joins order the assertions) | `VolatileSpin`, `VolatilePub` MATCH |
| Volatile access through reflective `Field` get/set compiles to the same atomics | Code paths unified; `ReflFields` gate still green |
| Inherited volatile fields stay atomic through subclass-typed receivers (volatility is read off the defining class) | By construction; no silent plain fallback |
| `Thread.onSpinWait()` as a no-op (a spin hint has no semantics, so eliding it is exact, not a stub) | `VolatilePub` MATCH (it calls `onSpinWait` in its spin loop) |

### Carried from v6 (ready rows, not re-probed in this freeze)

All v6 rows (explicit admits `StringJoiner`/`ArrayDeque`, annotation queries, join loaded-side preference, lazy-jar shell fixpoint, and every earlier row). The fwprobe annotation probes re-observed MATCH/loud on the v7 binary; the phase9 admit probes re-observed.

Still must-fix (carried, not re-probed): none.

## Out of subset

The v6 table, with `volatile fields` removed, plus:

| Feature | Result |
|---|---|
| `VarHandle` / `Unsafe` volatile operations | Out (unprobed; unhandled calls keep rejecting precisely as before) |
| `volatile` array elements | N/A in Java (only the array reference can be volatile); unchanged |

## Documented divergences inside the subset

The v6 list, plus:

- Reflective writes to `static final volatile` fields are not observed (constant-folded reads, like all static finals).
- 64-bit volatile atomicity relies on single-copy 64-bit access, which the arm64-only platform row already assumes.

## Acceptance probes

Compliance is the conjunction of these on the release binary, JDK 21:

**Must match JVM** — every v6 MATCH row **plus** `check-phase4.sh`: `VolatileOps`, `VolatileSpin`, `VolatilePub`.

**Must reject** — every v6 REJECTED row **except** `volatile fields` (now in subset); `check-features.sh` still fails the build, but only on the pre-existing `BufferedReader` and assertions rows.

**Must throw loudly at run time** — every v6 loud-throw row (unchanged).

## What this freeze does not do

- It does not authorize Spring: the DI-only probe stands at ~1.5k diagnostics and the full Boot closure at ~1.9k (both down ~250 on volatile, now zero), behind `ClassLoader` natives, unadmitted JDK classes, `String.format`, method handles, and pre-61 third-party bytecode.
- It does not modify v1–v6: those files stay byte-identical.
