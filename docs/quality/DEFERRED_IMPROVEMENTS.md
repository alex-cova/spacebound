# Deferred improvements

These items are intentionally outside the correctness batches unless one is shown to cause a confirmed bug. They come from docs/audit/spacebound/15_FINDINGS.md.

## Performance and size

- ARCH-004: whole-program vtable numbering and direct-call decisions in per-class modules force broad regeneration after API edits.
- ARCH-006: reachability is serial and re-run across passes; continuation only covers monotonic additions.
- ARCH-009: stack analysis, inlining and summaries inspect emitted text rather than a resolved call description.
- PERF-001/002/004/005/012: one Clang process per module, large IR text, re-reading emitted text, runtime declarations emitted then trimmed, and String.write for IR files.
- PERF-003/007/013: statistics-only metadata scan, repeated jmod reads, and repeated layout/descriptor/hook lookups.
- PERF-006/015: build inputs hashed twice, and whole-program facts making JDK classes compile differently per program.
- GC-003/007/009: young collection work grows with heap size, single-threaded collector phases, and weak references to finalizable objects are cleared late.
- RT-008/009/010/013/014/015: class-initialization guards, loop back-edge polls, macOS thread-local access, per-class constructors before main, 511-byte name truncation, and a hard-coded default locale.

## Architecture and larger investigations


- ARCH-001: oversized MethodEmitter, buildExecutable, isIntrinsic and ReachabilitySession. Split only along existing seams with IR-digest parity.
- ARCH-002: textual LLVM IR is the only backend interface. Keep it for now; record facts while emitting instead of rescanning.
- ARCH-003: JDK hook knowledge is duplicated across Analysis, Codegen, Driver and runtime. Consider a single declaration per runtime-provided method.
- ARCH-005/ARCH-010: module dependencies inferred from symbols and hand-recorded sets, with loaded classes held in several hand-synchronized maps. The lambda case is fixed first; a recording accessor design is the larger follow-up.
- ARCH-007/008: build and lib orchestration diverge, and module boundaries do not match responsibilities.
- CACHE-001/002/007/008: cache key and module reuse soundness. CACHE-008 is in the current P0 batch; broader key-per-module work remains.
- SEC-016/018/019/026/027/028: class circularity, cache content checks, verifier array-type collapse, pre-constructor object use, and nesting-depth bounds. Investigate with concrete reproducers before changing verifier behavior.
- JAVA-013: determine whether the PetClinic webjar URL difference is startup timing, resource lookup, or a compiler/runtime defect.
- Platform coverage: Linux x86_64/arm64, macOS x86_64, JDK 22-27, non-javac class files, and other build modes remain unverified by the differential matrix.
- LINK-001 keeps every method a library class could call. Recording the virtual call sites in `.sbmeta` would keep fewer.
- Objects made by clone or reflection get no `finalize()` call, as docs/garbage-collection.md says of reflection. The JVM finalizes them.
- Exceptions from intrinsics and C replacements have no frame for the JDK method (JAVA-005).
