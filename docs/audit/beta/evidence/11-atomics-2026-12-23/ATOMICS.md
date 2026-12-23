# Atomics evidence (2026-12-23, JDK 21.0.11-oracle, `--release 17` probe)

## Verdict: AtomicInteger/Long/Reference MATCH

- `AtomicCas.build.log`: build exit 0. `AtomicCas.sb.out` is byte-identical
  to `AtomicCas.jvm.out` (`ai=200000`, `al=5`, ref CAS `true`, both class
  names). The contended 2x100k CAS loop printed `ai=200000` on 4/4 runs.

## What changed for this slice

- `runtime/spacebound_runtime.c`: int/ref CAS are now single
  `atomic_compare_exchange_strong` operations (the previous
  load-then-store form lost updates under contention); `AtomicReference`
  storage is `_Atomic(void *)`; added `spacebound_atomic_long_cas` and the
  missing `AtomicLong`/`AtomicReference` class records (both `new` stubs now
  tag the header, so `getClass().getName()` works).
- `Sources/Codegen/Codegen.swift`: lifted the atomic cases from
  `betaSubsetClassUseRejection` (sockets stay rejected); added the
  `AtomicLong.compareAndSet` hook and its declare.
