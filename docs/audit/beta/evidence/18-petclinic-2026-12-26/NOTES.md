# PetClinic Kotlin attempt — 2026-12-26 (macOS arm64)

> **Follow-up:** under JDK 21 with `--missing-classes=runtime --reflection=app`
> the jar now compiles and links with 0 diagnostics (previously 87); native
> startup stops at `SpringFactoriesLoader` naming
> `org.springframework.boot.webmvc.WebMvcWebApplicationTypeDeducer`. See
> [`../22-roadmap-followup-2026-12-26/`](../22-roadmap-followup-2026-12-26/).

Source: `spring-petclinic/spring-petclinic-kotlin` at commit
`a2a84574c73051783dbe6ef8dc02490a47ebc0c0`, Gradle project version 4.2.0,
Spring Boot 4.2.1, Kotlin 2.5.0.

## External dependency / first blocker

`scripts/check-petclinic-kotlin.sh` cloned the repository successfully, but
`./gradlew bootJar -x test` failed because the project requests
`jvmToolchain(17)` and this host has no JDK 17 (only 21/25/26/27; Gradle
toolchain download repositories are not configured):

```
Cannot find a Java installation on your machine (Mac OS X 27.3 aarch64)
matching: {languageVersion=17, vendor=any vendor, implementation=vendor-specific,
nativeImageCapable=false}. Toolchain download repositories have not been configured.
```

Log: `check-petclinic-kotlin-original-attempt.log`. To proceed, Temurin
17.0.21.1+2 was downloaded to `/tmp/jdk17/Contents/Home` and the build was
rerun with that JDK. `./gradlew bootJar -x test` then succeeded in 51 s; jar
was 67 MB: `build/libs/spring-petclinic-kotlin-4.2.0.jar`
(`gradle-bootjar.log`).

## JVM baseline verified

Running the jar with JDK 21 on port 18082 started PetClinic in 3.567 s.
`GET /` returned HTTP 200 with title
`PetClinic :: a Spring Framework demonstration`, and
`GET /owners/find` returned HTTP 200 with the same title (`jvm-baseline.txt`,
`jvm-run.log`). The jar is a valid JVM application.

## Spacebound result

Command:

```sh
.build/release/spacebound build \
  /tmp/spring-petclinic-kotlin/build/libs/spring-petclinic-kotlin-4.2.0.jar \
  -o /tmp/spacebound-petclinic/petclinic \
  --stats-json /tmp/spacebound-petclinic/petclinic-stats.json
```

Exit code **1**, precisely rejected (no native binary): stats report
`linked: false`, `diagnostics: 87`, `classes_loaded: 37799`,
`methods_reachable: 30479`, `codegen_modules_attempted: 5284`.
Full log: `petclinic-spacebound.log`; stats: `petclinic-stats.json`.

87 diagnostic groups:

- 30 unloaded Kotlin/Kotlinx classes (Kotlin reflection `kotlin/reflect/...`,
  `kotlinx/coroutines/...`)
- 23 unloaded optional framework classes (`javax/money`, `groovy`,
  `org/osgi`, `org/crac`, `io/micrometer`)
- 22 unloaded reactive/stream classes (`reactor`, `org/reactivestreams`,
  `io/smallrye`, `io/reactivex`)
- 8 class literals need reflection (OSGi/reactive/coroutines types)
- 1 unloaded `java/lang/Class` (`kotlin/jvm/internal/ClassReference.hashCode`)
- 1 field of unloaded `kotlinx/coroutines/Job`
- 1 field of unloaded `kotlinx/coroutines/GlobalScope` (AopUtils)
- 1 field of unloaded `io/reactivex/rxjava3/core/...`

Most common callers: `ReactiveAdapterRegistry` (29),
`CoroutinesUtils` (9 + 5 in AOP), `GroovyBeanDefinitionReader` (7),
JSR-354 money formatters (5+3+1), `SpringFactoriesLoader` (3).

Result at this stage: PetClinic Kotlin is **not built natively**; it is
rejected with precise diagnostics after the JDK17 toolchain dependency is
supplied. The failure is not a link error: no binary exists to run. The JVM
baseline above is the reference for a later pass.
