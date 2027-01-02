# Beta readiness

Status on 2027-01-01, on `beta/readiness`. Correctness is measured against the JVM: the same program, asked the same
questions, compared byte for byte (times and tokens masked).

**Not ready to declare without two decisions**: whether the reflection gaps of the `inferred` and `full` modes are in
the Beta's scope, and whether the limitations listed below are acceptable.

## Where things ran

macOS 27.3 on Apple M5 Max (arm64, native). JDK 21.0.11 (Oracle) and 25.0.5.1 (Temurin). Linux is arm64 in Docker
(native, not emulated) with Swift 6.2.4 and OpenJDK 21.0.13. Not run: x86_64 anywhere, and the CI workflow itself.

Commits named in the tables: `6ad30c3`, then `2df4a04` (signals on Linux), then `3a4ab4d` (startup order of one JDK
class). The last two came after the full `scripts/ci.sh`, which was not repeated.

## Spring applications

`--spring-aot` detection with no options: `DETECT=1 scripts/check-app.sh`, 46 answers.

| Fixture | JDK | Mode | Commit | Result |
|---|---|---|---|---|
| `aot`, Boot 4.0.11 and 3.5.16 | 21 | `--dev`, `--release` | `2df4a04` | pass |
| `aot`, Boot 3.5.16 | 25 | `--dev`, `--release` | `2df4a04` | pass |
| `aot`, Boot 4.0.11 | 25 | `--dev`, `--release` | with the `3a4ab4d` fix | pass; failed to start before it |
| `check-spring-aot.sh` | 21 | release default | `3a4ab4d` | pass |
| `check-spring-aot.sh` | 25 | release default | with the `3a4ab4d` fix | pass |
| `aot` built by Gradle 9 | 21 | default | before `2df4a04` | pass, once; no gate |

Traditional and processed applications with written options:

| Fixture | JDK | Commit | Result |
|---|---|---|---|
| `check-boot.sh`; `clinic`, `office`, `post` | 21 and 25 | `3a4ab4d` | pass |
| `feed` | 21 | `6ad30c3` | 1 difference: the order of the `/actuator` links ([known gap](known-gaps.md)) |

## Gates

| Command | Commit | Result |
|---|---|---|
| `scripts/ci.sh` (JDK 21): `swift test` 353 tests, every gate | `6ad30c3` | one failure: `check-spring.sh`, `AllLanguages-once` ([known gap](known-gaps.md)) |
| `check-opt-levels.sh` | `6ad30c3` | `-O0` and `-O2`: the same one failure |
| `check-spring-reflection.sh` | `6ad30c3` | pass |
| `check-nested-jars.sh`, `check-shared-cache.py` | `3a4ab4d` | pass |
| `check-core.sh`, `check-javabase.sh`, `check-reflection.sh`, `check-phase8.sh` | `3a4ab4d` | pass |
| `check-classes.sh`, JDK 21 and 25 | `3a4ab4d` | pass |
| `swift test`, `check-happy.py --changed` (117 programs) | with the `3a4ab4d` fix | pass |
| `check-spring.sh`, JDK 25 | `2df4a04` | 334 runs pass; the programs of [known gaps](known-gaps.md) differ, as before |
| Linux: `swift test`, `check-watch.sh`, `check-happy.py` (23 programs) | `2df4a04` | pass |
| Linux: Spring, AOT, every other gate; anything on `3a4ab4d` | | not run |

## Cache

| Case | Checked by |
|---|---|
| Cold, unchanged rebuild, body edit, new and removed calls and methods | `check-phase8.sh`, `swift test` |
| Shared between programs | `check-shared-cache.py` |
| Metadata added and removed by `--reflection-config`, `--spring-aot` mode, other beans: same bytes as from nothing | `check-spring-aot.sh` |
| Damaged entries | `swift test`, `check-phase8.sh` |
| A changed dependency jar that changes only its metadata; a change of one generated proxy alone | not tested |

## Cost against the backend phase

`fixtures/aot` on Boot 4.0, `--reflection=app --missing-classes=runtime`, medians of 3, `476eba4` against `2df4a04`.

| | Before | After |
|---|---|---|
| Cold build s | 50.12 | 49.92 |
| Cold peak resident GB | 9.49 | 9.45 |
| Second build, same cache, s | 13.06 | 13.28 |
| Second build peak resident GB | 4.07 | 4.07 |
| Executable bytes | 319,082,920 | 319,099,432 |

Not measured: bytes written per edit (unchanged code paths; the figures of the backend phase and
[the proposal](cache-write-design.md) stand), and the speed of the built programs.

## Definition of done

| Item | State |
|---|---|
| AOT detected in a packaged application | yes |
| Legacy and consolidated metadata formats, in a documented scope | yes; JNI entries and serialized lambdas are reported, not supported |
| Generated initialization runs natively; generated proxies work | yes, for the fixtures |
| Spring MVC and Jackson | yes, for the fixtures |
| No GraalVM | yes |
| Traditional Boot still works | yes |
| Unsupported metadata and features give diagnostics | metadata and lazy Hibernate proxies: yes. Not every unsupported runtime feature is detected when building |
| Incremental equals clean; shared cache correct | yes, for the cases above |
| Gradle and Maven examples | in [spring.md](spring.md); the Gradle one was built by hand and no gate repeats it |
| AOT gate passes | yes, on macOS (JDK 21 and 25); not run on Linux, and CI has not run it |
| Remaining limitations documented | below |

## Limitations

- Lazy `@ManyToOne` and `@OneToOne`: Hibernate cannot define its proxy class. The build warns; reading one before it
  is loaded throws `HibernateException`, where the JVM loads it or throws `LazyInitializationException`.
- `--stats-json` counts metadata files, ignored entries, bean definitions and proxies, not reflection or resource
  requirements, and the console prints no summary beyond the detection line.
- Spring Security, actuator, Thymeleaf, WebFlux, R2DBC, jjwt and Flyway are compared with written options only, not
  with detection. jOOQ is not checked.
- JDK 25: the differences of `check-spring.sh` in [known gaps](known-gaps.md).
- `check-packs.sh` fails when its scratch directory is behind a symbolic link.

## Open decision: reflection outside `--reflection=app`

From the reflection audit; details in [the AOT audit](../SPRING_AOT_AUDIT.md). Detected applications build with `app`.

| Item | Mode | Effect |
|---|---|---|
| P0-01 annotations missing on classes that nothing else reflects on | `inferred` | silent wrong answer |
| P0-02 Jackson direct and polymorphic mapping | `inferred` | fails while running |
| P0-03 classes of a jar that nothing names | `full` | `ClassNotFoundException` |
| P0-05 computed names in dependency jars | `inferred` | `ClassNotFoundException` |
