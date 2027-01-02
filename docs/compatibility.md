# Compatibility

What the Beta does, and how each claim was checked. "Compared with the JVM" means that a gate asks the same questions
of the program on the JVM and as a native program, and that the answers are the same. It covers what the gate asks, not
everything a library can do. The dated results are in [beta-readiness.md](beta-readiness.md).

## Platforms and JDKs

| | State |
|---|---|
| macOS 26 and later, arm64 | supported |
| Linux, arm64 | supported; tested in `swift:6.2-noble` |
| Linux x86_64, macOS x86_64 | **not in the Beta**: they build, but nothing of this release was run on them natively |
| Windows | not supported |
| JDK 21 (21.0.13 and later) and JDK 25 | supported |
| JDK 22 to 24, 26 and 27 | accepted by the compiler; only `check-happy.py` runs against 27 |

Before 21.0.13 a JDK gives some time zone names that depend on which locale the program asked first. Spacebound answers
as 21.0.13 does, so a comparison with an older JVM can differ in those names. JDK 25 differs in the ways that
[known-gaps.md](known-gaps.md) lists, mostly because Spacebound has the locale data of JDK 21.

## Automatic: a Spring Boot application processed ahead of time

`spacebound build -o app target/app.jar`, with no options for Spring. Checked on Spring Boot 4.0 and 3.5 by
`scripts/check-spring-aot.sh`, which compares the program of [`fixtures/aot`](../fixtures/aot) with the JVM:

- constructor injection, `@Bean` and CGLIB `@Configuration`, `@Profile` chosen at build time,
  `@ConfigurationProperties` records, `@PostConstruct`
- Spring MVC: parameters, path variables, request bodies, exception handlers; bean validation
- Jackson, in handlers and used directly, with `@JsonTypeInfo` subtypes; annotations read by reflection
- message bundles, classpath resources, `ServiceLoader`
- `@Transactional` with rollback, `@Async`, `@Cacheable`, aspects, JDK and scoped proxies
- JDBC with H2, Spring Data JPA repositories, lazy collections

The build says how much reachability metadata it read and what of it is not supported, and `--stats-json` has the
counts (`spring_aot`, `reachability_metadata`).

## Manual configuration

These are compared with the JVM only with options written by hand (`--reflection=app --missing-classes=runtime`, and a
`spring.properties` that turns the generated code on), by `scripts/check-app.sh` and `scripts/check-boot.sh`. They have
**not** been checked with automatic detection, so do not count on them there:

| Application | What it uses |
|---|---|
| `fixtures/clinic` | Spring MVC, Thymeleaf, Hibernate with H2, validation, two languages |
| `fixtures/office` | Spring Security, Actuator, a cache, aspects, scheduled tasks, a REST client |
| `fixtures/post` | JDBC with Flyway, signed tokens, uploads, streaming, web sockets |
| `fixtures/feed` | WebFlux on Netty, R2DBC, server-sent events, a reactive client, web sockets |
| Spring PetClinic Kotlin 4.2.0 | `scripts/check-petclinic-kotlin.sh` |

A class whose name only the running program can compute is not found unless the build is told of it: a program is a
closed world. In `app` mode this applies to classes of dependency jars (the application's own classes are all kept).
Name them in reachability metadata, in an input or in a directory given with `--reflection-config`. The build warns
about such lookups in the application's code, not in the code of its dependencies.

Spring without ahead-of-time processing needs `--spring-classes` for the subclasses that Spring makes; see
[spring.md](spring.md#subclasses-made-at-build-time).

## Experimental

`--reflection=inferred` and `--reflection=full` need `--experimental-reflection`, and every build with them says so.
Automatic detection never selects them. Their known wrong behaviors:

| Mode | Behavior | What the build says |
|---|---|---|
| `inferred` | Annotations of a class that nothing else reflects on are missing, and asking answers `null` | names the application's annotated classes that this applies to; not those of dependencies |
| `inferred` | Jackson mapping of a class given as `X.class` can fail while running | reports the site as unresolved, so `--reflection-strict` fails; only in the application's code |
| `inferred` | A computed class name in a dependency throws `ClassNotFoundException` | nothing beyond the general warning |
| `full` | A class of a jar that nothing names would not be in the program | the build fails and names such classes |

## Unsupported

- Lazy `@ManyToOne` and `@OneToOne`: Hibernate cannot define its proxy class. The build warns, and reading one before
  it is loaded throws `HibernateException`. Enhancing the entities with Hibernate's build plugin avoids it.
- Defining a class from bytes at run time, and so anything that generates code while running.
- JNI entries and serialized lambdas in reachability metadata: the build names and ignores them.
- `native-image.properties` and GraalVM feature classes are not run.

## Untested

- jOOQ, and any library or framework not named above.
- Spring Security, Actuator, Thymeleaf, WebFlux, R2DBC, jjwt and Flyway with automatic detection.
- Lazy Hibernate associations after build-time enhancement are not part of a gate.
- Spring Boot versions other than 4.0 and 3.5.
- A Gradle build of an ahead-of-time processed application: built once by hand, no gate repeats it.
