# Backend optimization phase: measurements

Measured on 2027-01-01 on an Apple M5 Max (18 cores), macOS 27.3, JDK 21.0.11,
release compilers, on `fixtures/boot` as the
[backend audit](../../backend-performance-audit.md) builds it (`--dev`).

- `before-timing.json`, `before-memory.json`: the compiler at `90dc05d`, by
  `../backend-audit/measure.py timing` (5 rounds) and `memory` (3 rounds).

## Batch 1: object checks and SHA-256

Medians of 6 body edits, alternating the compilers, one cache each.

| | Before | After |
|---|---|---|
| Body edit wall s | 4.94 | 4.84 |
| CPU s | 19.62 | 18.96 |
| Object checks, CPU s | 2.32 | 1.59 |
| Module generation wall s | 0.51 | 0.40 |
| Compiler and linker peak MB | 3,441 | 3,440 |

The new compiler built on the old one's cache: it regenerated the IR of all
15,104 modules, because the module index is keyed by the compiler, compiled none
of them, and found 15,129 objects (the launcher was the one miss).

The portable digest, 256 MiB on Linux arm64 in Docker:

| MB/s | Swift | With the processor |
|---|---|---|
| Release | 390 | 3,330 |
| Debug | 24 | 415 |

The x86 SHA path was compared with a plain implementation under Docker's
emulation, not on x86 hardware.

## Batch 2: classify the reachable methods once

The reachable methods were sorted four times (the reflection warning sorted all
of them a second time before it kept the application's) and asked twice whether
they are intrinsic. Medians of 6 body edits, alternating with Batch 1's compiler.

| | Batch 1 | Batch 2 |
|---|---|---|
| Body edit wall s | 4.86 | 4.58 |
| CPU s | 18.95 | 18.62 |

Cold builds, a body edit and an added method made the same objects, the same
executable and the same messages as Batch 1's compiler.
