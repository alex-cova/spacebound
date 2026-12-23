# Expansion 2026-12-23 — beyond the frozen Beta subset

The user chose to expand Beta beyond `docs/beta-subset.md` (which stays
frozen): implement collections, threads/sync/atomics, and sockets instead of
merely rejecting them. This note records what landed and what is next. The
frozen contract itself is unchanged; a re-freeze should adopt the new scope
once the remaining slices verify.

## Landed: collections in the default build (verified)

- ArrayListOnly and HashMapOnly build with the default JDK slice (no
  `--admit`) and MATCH JVM stdout/exit on JDK 21, including iterators,
  `ConcurrentModificationException` paths, and hashing.
- Slice additions (`Sources/Driver/OpenJDK.swift`): iterator/inner classes,
  `ConcurrentModificationException` + `RuntimeException`/`Exception`/`Throwable`
  chain, `AssertionError`/`Error`, `Comparable`, `StackTraceElement`,
  `StringUTF16`, `ObjectStreamField`, `StringLatin1`, `SharedSecrets`,
  `JavaLangAccess`, `HashMap$Node`/`TreeNode`/`EntrySet`/`EntryIterator`,
  `Collections` shells.
- Admitted-JDK asserts compile as disabled (`assertionsAsDisabled` in
  `CodegenContext`, wired in `Build.swift` + `Lib.swift`); app classes with
  asserts still reject (`Assertions` probe verified in both modes). `-ea` is
  never honored.
- Class-level fail-fast sweeps (synchronized/monitors) skip admitted classes;
  reached members still hit method-level diagnostics. Metadata-only JDK
  modules skip body-guarding sweeps (no bodies emitted).
- Trap intrinsics (`spacebound_trap_unimplemented_jdk`, loud abort naming
  the method) for reached-but-never-executed JDK helpers:
  `Class.getGenericInterfaces`, `ArraysSupport.utf16hashCode/mismatch/
  vectorizedMismatch/vectorizedHashCode`. Verified dead on the subset probes
  (any new caller aborts loudly instead of miscompiling).
- Trap bodies are skipped by reachability in build mode (`skipBody`), so
  they no longer pull initializers/classes the image never needs.
- Platform facts: `Unsafe.getUnsafe` returns null (pre-existing hook);
  `Unsafe.isBigEndian` / `StringUTF16.isBigEndian` answered by a byte-order
  probe (`spacebound_is_big_endian`).
- Archive-miss UX (`Universe.libProvided`): an app method a linked archive
  did not compile is now a build error naming the method and the `--root`
  fix, instead of a link failure with mangled symbols.
- `check-phase9.sh`: version-aware admit filtering (names missing on JDK 21
  but present on 26+, e.g. `FormatSpecifierParser`, `DecimalDigits`);
  fuller `arraylist-get` roots; default-admit `ArrayListOnly`/`HashMapOnly`
  parity section; corrected compiled-set expectation.
- `check-phase5.sh`: hermetic output tree + `-source/-target 17` for the
  `--patch-module`/`--add-exports` fixtures (version gate only accepts 61/65).
- `check-phase8.sh`: corrected stale object count (29, was 9).
- Tests: `ParserTests` skips when `test.jar` is absent; `InventoryModeTests`
  builds hermetically (`--no-default-jdk`).
- Release hygiene: `LICENSE` (MIT), README without the dead install URL or
  Spring/test.jar claims, Beta-path quick start.

## Gates (evidence in this directory)

- `swift test` exit 0 (default JDK; log here), `scripts/ci.sh` exit 0.
- `check-phase4/5/7/8/9` exit 0 (phase5 on JDK 27 Amazon, rest on JDK 21).
- 28 narrow differential probes: 21 MATCH + 7 precise rejects.
- `ArrayListOnly`/`HashMapOnly` default-admit: MATCH.

## Done: threads/sync/atomics/sockets (2026-12-23)

All four slices now build and match the JVM; evidence lives in the sibling
directories (known divergences noted in each):

- `../09-threads-2026-12-23/THREADS.md` — `WorkerSimple` byte-identical;
  `WorkerThread` names/identity exact (tids inherently JVM-internal);
  `WorkerThrow` contained with exact header and app frames (the JVM's
  internal `Thread.run` frame has no counterpart); interruption still rejects.
- `../10-monitors-2026-12-23/MONITORS.md` — `SyncRace` byte-identical across
  repeat runs; synchronized methods still reject.
- `../11-atomics-2026-12-23/ATOMICS.md` — `AtomicCas` byte-identical across
  repeat runs (int/ref CAS are single compare-exchange operations now).
- `../12-sockets-2026-12-23/SOCKETS.md` — `ServerPort` byte-identical;
  `ServerPortSimple` exact except the OS-assigned ephemeral number; bind
  conflicts and refused connects throw the exact JVM exception types.
