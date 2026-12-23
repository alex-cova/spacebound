# Spacebound Beta subset v6

**Status:** FROZEN 2026-12-23.
**Compiler state:** compliant on the evidence below. Audit verdict: **GO** for the scope this file defines.
**Authority:** this file is the Beta contract from this freeze forward. [`docs/beta-subset-v5.md`](beta-subset-v5.md) (v5, frozen 2026-12-23), [`docs/beta-subset-v4.md`](beta-subset-v4.md) (v4), [`docs/beta-subset-v3.md`](beta-subset-v3.md) (v3), [`docs/beta-subset-v2.md`](beta-subset-v2.md) (v2), and [`docs/beta-subset.md`](beta-subset.md) (v1) are kept unmodified as history; where the six disagree, this file wins.
**Evidence:** `check-phase9.sh` section 6 (`StringJoinerOnly`, `ArrayDequeOnly` explicit-admit parity), and the `swift test` / `ci.sh` / `check-phase4/5/7/8/9` / `check-reflection` / `check-fwprobe` gates, all green on 2026-12-23 (JDK 21; phase5 under JDK 27 as before). No compiler or runtime code changed in this freeze: both probes match with the v5 binary.

A later change to this contract needs a new freeze. Expanding the subset requires compile+run evidence against the JVM, or an explicit reject diagnostic.

## Rules

Unchanged from v5 (in-subset matches; out-of-subset fails the build with class, method, and offset; no silent stubs; unverified is out; independent probes required).

## Platform and toolchain

Unchanged from v5 (macOS arm64, Spacebound 0.1.x, native executable, JAR/dir/`.class` inputs, `--release 17`/`21` only, `--no-default-jdk` and pinned-JDK default builds, `--reflection=full`, JDK 21 parity, no GC, real threads).

## In subset

### New in v6 (both matched the JVM on 2026-12-23, explicit `--admit`)

| Feature | Evidence |
|---|---|
| `--admit java/util/StringJoiner`: join/add/length/merge/toString, empty and prefixed forms | `StringJoinerOnly` MATCH |
| `--admit java/util/ArrayDeque` plus `java/util/ArrayDeque$DeqIterator`: add/offer/peek/poll/remove/size/isEmpty, `toString`, forward iteration | `ArrayDequeOnly` MATCH |

Inner classes are never pulled in implicitly: the deque iterator needs its own admit (observed: `cannot compile new java/util/ArrayDeque$DeqIterator` without it). Unprobed members stay out (`ArrayDeque.clone` needs `Object.clone`; `spliterator` needs the streams row).

### Carried from v5 (ready rows, not re-probed in this freeze)

All v5 rows (annotation queries with RUNTIME retention, CLASS invisibility, missing-type skip, loud enum/member throws, join loaded-side preference, lazy-jar shell fixpoint, and every earlier row). The fwprobe annotation probes (`FwAnno`, `FwAnnoClass`, `FwAnnoMissing`) re-observed MATCH on the v6 binary; the loud-throw probes (`FwAnnoEnum`, `FwAnnoMissingMember`) re-observed.

Still must-fix (carried, not re-probed): none.

## Out of subset

Unchanged from v5 (volatile, `String.format`, asserts, record patterns, `new String`/`Integer`, weak refs/GC, readers, `File.exists`, method handles, `altMetafactory`, streams, `Object.clone`, runtime class loading, non-`java.base` admits beyond frozen rows, other class-file majors, parameter annotations, Spring Boot and friends unverified).

## Documented divergences inside the subset

The v5 list, plus:

- Explicit admits cover only the probed operations above. Unprobed members of admitted classes fail loudly at build time when reached (`ArrayDeque.clone`, `ArrayDeque.spliterator` observed on the Spring DI probe).

## Acceptance probes

Compliance is the conjunction of these on the release binary, JDK 21:

**Must match JVM** — every v5 MATCH row **plus** `check-phase9.sh` section 6: `StringJoinerOnly`, `ArrayDequeOnly`.

**Must reject** — every v5 REJECTED row (unchanged).

**Must throw loudly at run time** — every v5 loud-throw row (unchanged).

## What this freeze does not do

- It does not authorize Spring: the DI-only probe stands at ~1.8k diagnostics behind the ClassLoader/`volatile`/old-bytecode wall (commons-logging ships Java-8 bytecode, below the frozen version gate; `-48` from the v6 admits). ClassLoader `registerNatives` stays a precise `no implementation` diagnostic.
- It does not modify v1–v5: those files stay byte-identical.
