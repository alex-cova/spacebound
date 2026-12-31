# Plan: Automatic Spring Boot detection and fat-jar support for `--spring-classes`

## Context

The Spring Boot demo application is built as a Spring Boot executable fat jar
(`springboot-demo.jar`, Spring Boot 4.2.1 / Spring Framework 7.1.1):

- application classes live under `BOOT-INF/classes/`
- dependencies live as nested jars under `BOOT-INF/lib/*.jar`
- the outer jar root contains only the Spring Boot loader

Currently `--spring-classes` runs `SpringClassMaker.java` with only the original
input paths on the JVM classpath. Java's source launcher compiles the helper
with `-cp` pointing at the fat jar, so `javac` cannot see `org.springframework.*`
classes inside `BOOT-INF/lib/*.jar`. The helper also never scans nested jars,
and its path filter rejects any entry containing `-`, which includes every
`BOOT-INF/...` path.

Separately, users should not need to pass `--spring-classes` for an ordinary
Spring Boot application. Spacebound should detect that automatically, while
keeping `--spring-classes` as an explicit force/fallback option.

The default JDK on the test machine is Temurin 25.0.5.1. Full end-to-end testing
of `springboot-demo.jar` on JDK 25 also needs the earlier JDK 25 gaps fixed, or
the build must use JDK 21 via `--jdk ~/.sdkman/candidates/java/21.0.11-oracle`.
This plan covers the Spring Boot detection and `--spring-classes` work.

## Requirements

1. `spacebound build springboot-demo.jar` detects a Spring Boot application
   and generates needed Spring/CGLIB subclasses automatically.
2. `--spring-classes` remains supported as an explicit override/fallback when
   detection cannot infer the application or the user wants to force it.
3. Detection is based on jar contents/manifest/classes, not the file name
   `springboot-demo.jar`.
4. `--spring-classes` works directly on Spring Boot executable jars with
   nested `BOOT-INF/lib/*.jar` entries; no manual extraction is required.
5. Existing directory/plain-jar `--spring-classes` behavior and existing
   AOT-processed Boot fixtures continue to work.

---

## 1. Automatic Spring Boot detection

Add a detector in `SpringSupport` and call it from the `Driver` before cache
fingerprinting and before `makeSpringClasses`.

### Detection rules

Primary check: Spring Boot executable jar manifest.

- `Start-Class` present together with `Spring-Boot-Version`,
  `Spring-Boot-Classes`, or `Spring-Boot-Lib`.
- Or `Main-Class` under `org.springframework.boot.loader.*` plus a valid
  `Start-Class`.
- Confirm the `Start-Class` class actually exists in the inputs.

Secondary check: plain/unpacked Spring Boot application.

- Main class comes from `--main-class` or the manifest `Main-Class`.
- The main class has `@SpringBootApplication` or `@SpringBootConfiguration`
  (including meta-annotations).
- `org/springframework/boot/SpringApplication` is present in the inputs.

Do not auto-enable generation for arbitrary plain Spring-only builds; those
continue to use the explicit `--spring-classes` flag.

### Avoid redundant work on AOT-processed jars

Skip automatic generation when the input already looks AOT-processed, such as:

- `META-INF/spring/aot.factories`
- generated classes `*__BeanDefinitions`
- generated classes `*__ApplicationContextInitializer`
- existing generated classes `*$$SpringCGLIB$$*`

An explicit `--spring-classes` still forces generation when requested.

### Flag semantics

Keep `--spring-classes` and update its help text, for example:

> Force running Spring on the build JVM to generate subclasses; automatic for
> detected Spring Boot applications.

Internally distinguish:

- `auto` (default): detect Spring Boot applications and generate only when
  detected;
- `forced`: generate because `--spring-classes` was explicitly passed.

During the recursive build that incorporates generated classes, disable
automatic detection for that recursive build so it cannot loop. Ensure the
detector result is applied before fingerprint/cache lookup so cache keys and
build records match what actually ran.

Verbose builds should explain that Spring Boot was detected and Spring class
generation was run.

---

## 2. Stage Spring Boot fat jars for the Spring helper

Implement input staging in `Sources/SpringSupport/SpringClasses.swift`, shared
by the build/lib/pack paths that call `runSpringClassMaker`.

For each input:

- **Spring Boot executable jar** (`BOOT-INF/classes/` or `BOOT-INF/lib/`):
  - extract `BOOT-INF/classes/**` to a temporary application-classes
    directory;
  - extract each `BOOT-INF/lib/*.jar` to a uniquely named temporary jar;
  - put application classes first on the classpath, then nested libraries;
  - stage other nested jars similarly if encountered.
- **Plain directory or ordinary jar**:
  - use the existing path unchanged.

Reuse the existing `ClassFile` archive utilities for safe extraction:

- `InputArchive.open` / `InputArchive.extract`
- `ArchiveBudget` and nested-depth/size limits
- path validation so entries cannot escape the staging directory

Place staging under the existing per-build
`spacebound-spring-classes-<UUID>` directory so existing cleanup handles both
success and failure.

Update the helper process invocation so both `-cp` and the scanner arguments
receive the staged paths, not the original outer fat jar. Pass arguments as
separate `Process.arguments`, never through a shell.

---

## 3. Fix the embedded Java helper for Boot layouts

In the Java source embedded in `SpringClasses.swift`:

- remove the blanket `file.contains("-")` filter, which rejects every
  `BOOT-INF/...` path;
- explicitly skip:
  - `META-INF/` entries, including multi-release class copies;
  - `module-info.class`;
- scan staged application class directories and staged dependency jars
  normally;
- derive binary names from normal package paths after stripping
  `BOOT-INF/classes/`;
- ensure the helper classloader sees both staged application classes and
  staged Spring jars;
- ensure `writePolicy` compiles `SpringNamingPolicy.java` against the same
  staged classpath.

The generated output directory and `SpringNamingPolicy` replacement behavior
remain unchanged.

---

## 4. Tests and verification

### Unit tests (CI)

Add a synthetic Boot-layout jar test:

- `BOOT-INF/classes/example/App.class`
- `BOOT-INF/lib/foo.jar` containing nested classes

Verify:

- application classes are staged with normal package paths;
- nested jars are extracted, readable and uniquely named per input;
- classpath order puts application classes before libraries;
- malformed paths and traversal attempts are rejected;
- staging is cleaned up after success and failure.

Add detection tests:

- Boot executable jar manifest with `Start-Class` returns true;
- plain jar whose main class has `@SpringBootApplication` returns true;
- ordinary non-Boot jar returns false;
- AOT-processed jar returns false for auto mode;
- explicit `--spring-classes` forces generation.

### Integration checks

Use the existing `springboot-demo.jar` at the project root as the real
regression case:

- build without `--spring-classes`;
- confirm automatic detection runs Spring class generation;
- confirm fat-jar staging and generated subclass compilation succeed;
- compare native behavior with the JVM.

Repeat with `--spring-classes` to verify the explicit fallback still works.

Confirm existing behavior:

- `bakery.Bakery`, `lab.Lab`, `studio.Studio` via
  `scripts/spring-inventory.sh` still pass with explicit `--spring-classes`;
- `fixtures/boot` / `scripts/check-boot.sh` and PetClinic builds are
  unchanged.

### Documentation

Update:

- `docs/spring.md`
- `README.md` CLI flag descriptions
- `--spring-classes` help text

Document automatic detection for Spring Boot applications, the explicit
force/fallback behavior, and nested Boot jar support.

---

## Acceptance criteria

- `spacebound build springboot-demo.jar` works without `--spring-classes`
  after normal required flags, such as `--missing-classes=runtime` and
  `--reflection=app`.
- `--spring-classes` still forces generation for plain Spring applications
  and other cases.
- No manual extraction of `BOOT-INF/classes` or `BOOT-INF/lib` is required.
- Existing Spring/AOT fixtures remain unchanged.
- Run `swift test` and the relevant Spring gates after implementation.
