# Final verification

macOS arm64, 30–31 December 2026. All changes are uncommitted on `fix/correctness-campaign`.

## Completed

- Audit and plan, before changing code.
- `PlatformModuleProvider`, with JMOD and native JIMAGE sources, and `--platform-source auto|jimage|jmod`.
- Cache identity, data files, class resources and absent modules for both sources.
- JDK 22 to 27: the failures that the gates and fixtures found are fixed.
- Documentation, and a `newer-jdks` job in CI (Temurin 25 and Corretto 27). The job has never run.

Decisions are in [the architecture](JIMAGE_ARCHITECTURE.md). Bugs, causes, fixes and regressions are in
[bugs and fixes](JIMAGE_BUGS_AND_FIXES.md). The runtime ABI went from 25 to 26, so libraries and packs must
be rebuilt.

## What ran

`swift test`: 298 tests in 69 suites passed on JDK 21, on the final code. Four tests are skipped because their
`test.jar` is not present.

Gates (`scripts/check-<name>.sh`), each with no failure in its last run:

| JDK | Gates |
|---|---|
| 21 | core, javabase, reflection, streams, xml, serialization, https, gc, phase4, phase5, phase6, phase7, phase8, phase9, packs, jvm, classes, enums, fwprobe, swift, jdk-inventory, long-names, watch, dev-profile |
| 25 (Temurin, no `jmods`) | core, javabase, reflection, streams, xml, serialization, https, gc, phase7, phase8, packs |
| 27 | core, javabase, reflection, streams, xml, serialization, https, gc, phase7, phase8, phase9, packs |
| 22 | core, javabase, reflection, https |
| 24, 26 | core, javabase, reflection, https |

Not every gate ran on the very last code. Three fixes came after the full pass (a signal now ends a channel
read or write; `realpath` of the JDK's own files; the package table and class variants for JDK 24), followed by
the ABI number. What ran again after the three fixes:

- core and javabase on every JDK in the table;
- https on 21, 24, 26 and 27;
- phase7 on 25 and 27, phase9 on 27;
- the core set of `check-happy.py` on every row of the [matrix](JIMAGE_COMPATIBILITY_MATRIX.md).

After the ABI number: `swift test`, phase7, phase8, phase9 and packs on 21, phase7 and packs on 27.
The other results, among them reflection, streams, xml, serialization and gc, are from before those changes.

Not run: `scripts/ci.sh` as a whole, `check-spring.sh`, `check-opt-levels.sh`. phase9 does not apply to a JDK
without `jmods`.

## Limitations

- With a `jlink` image, two programs of the core set differ from that image's JVM: `PlatformPackages` names a
  module that the image lacks, and `LocalizedDates` has locale data that an image without `jdk.localedata`
  lacks. Both are in [known gaps](../known-gaps.md).
- On newer JDKs, `Module.canRead` follows JDK 21's module graph, and `BreakIterator` follows JDK 21's word breaks.
- A test compares the reader with JMODs; it ran on 21, 26 and 27.

## Remaining risks

- **Newer JDKs.** Support is shown by these programs, not proven. Each of 22 to 27 had failures that only larger
  sets found, and code that no fixture reaches may still not build or may behave differently.
- **The `newer-jdks` job** has not run, so neither its YAML nor the runners' JDKs are confirmed.
- **Reviews.** The new natives and Java replacements have had no independent review.

## Release blockers

None known on the tested configurations. Linux, x86_64 and iOS are untested, so nothing is claimed for them.

## One fix that also concerns `main`

Programs built by Spacebound, on JDK 21 too, replaced characters in `Files.writeString` and `Files.readString`
where the JVM throws. `main` has this bug. Rebuild such programs once the fix is in, and check important files:
a replaced character cannot be recovered from the written file.
