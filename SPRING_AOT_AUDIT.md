# Spring AOT: audit and backlog

Started 2027-01-01, on `476eba4` (`beta/readiness`, then equal to `main` and `perf/backend-phase`).

## What exists

| Capability | Where | Evidence |
|---|---|---|
| Reachability metadata of inputs and nested jars | `Sources/Driver/ReachabilityMetadata.swift`, `Sources/Analysis/ReachabilityHint.swift` | `check-nested-jars.sh` |
| Hints retain classes, members, proxies | `ReachabilitySession.follow`, `Sources/Analysis/Reachability.swift` | `check-boot.sh`, `check-app.sh` |
| Hints in the snapshot key | `Sources/Driver/OpenJDK.swift` | by reading |
| AOT-processed Boot 4.0 and 3.5 applications run natively | `fixtures/aot`, `fixtures/boot`, `clinic`, `office`, `post` | compared with the JVM on JDK 21 |
| Classes that CGLIB generates at build time | `Sources/Codegen/SpringHooks.swift` | `fixtures/aot` `Settings` |
| `Start-Class` as the entry point | `Sources/Driver/Build.swift` | `check-boot.sh` |

Today a user must write `spring.properties` with `spring.aot.enabled=true` into an input, and pass
`--reflection=app --missing-classes=runtime`.

## Gaps at the start

| Gap | Detail |
|---|---|
| No detection or `--spring-aot` | |
| Four metadata files are not read | `proxy-config.json`, `resource-config.json`, `serialization-config.json`, `jni-config.json`. Boot 3.5 writes the second |
| Entries are dropped without a word | `"type": {"proxy": [...]}` (in `fixtures/clinic`) and array types. Resource `glob` is not parsed. Unknown keys are ignored |
| Sources do not name the dependency | `source` is the file name inside the jar |
| `--reflection=minimal`, the default, ignores every hint | |
| No AOT diagnostics, statistics, gate or documentation | `check-boot.sh` does not run the larger applications when given flags |

## Baseline on `476eba4`

macOS 27 arm64, JDK 21.0.11 (Oracle).

| Command | Result |
|---|---|
| `swift build`, `swift build -c release` | pass |
| `scripts/ci.sh` | `swift test` 341 tests passed; all gates passed but `check-spring.sh` (5 runs) and `check-packs.sh` |
| `check-boot.sh`, `check-nested-jars.sh`, `check-shared-cache.py` | pass |
| `check-app.sh feed` | 1 difference: the order of the `/actuator` links, a known gap |
| `check-spring-reflection.sh` | crashed: compiler stack overflow |
| `check-opt-levels.sh` | `-O0` and `-O2` fail the same two gates as `ci.sh` |

`check-packs.sh` fails only when its scratch directory is behind a symbolic link: `pack create` spells the path as
`/tmp/...` in one output and `/private/tmp/...` in another. Open, minor.

## Correctness defects fixed (Batch 1)

| Defect | Commit |
|---|---|
| A build from a thread with a small stack crashed | `d7ee0da` |
| `Thread.stop`, `suspend`, `resume` stopped a build, which broke Boot 3.5 | `7f32022` |
| Two exception messages differed from JDK 21.0.11 | `afdff0e` |
| No Boot application built with JDK 25, and TLS failed | `1840ec4` |
| `FileChannel.lock` failed with JDK 25 | `2b0ef02` |
| Byte views allowed atomic access that newer JDKs refuse | `969d0aa` |
| Number parsing messages differed on newer JDKs | `741b220` |
| `Class.forName` made array classes of missing elements (reflection audit P0-04) | `8b49981` |

What still differs is in `docs/known-gaps.md`.

## Reflection audit P0 items outside `--reflection=app`

These are not fixed, and need a decision on whether Beta covers them.

| Item | Mode | Effect |
|---|---|---|
| P0-01 annotations missing on classes that nothing else reflects on | `inferred` | silent wrong answer |
| P0-02 Jackson direct and polymorphic mapping | `inferred` | fails while running |
| P0-03 classes of a jar that nothing names | `full` | `ClassNotFoundException` |
| P0-05 computed names in dependency jars | `inferred` | `ClassNotFoundException` |

## After the batches

The gaps above are closed, except that the console prints no AOT summary beyond the detection line. Fixed since the
table of Batch 1:

| Defect | Commit |
|---|---|
| Builds and `watch` could not be interrupted on Linux | `2df4a04` |
| Spring Boot 4.0 did not start with JDK 25 | `3a4ab4d` |

The state of each check, and what is left, is in [docs/beta-readiness.md](docs/beta-readiness.md).
