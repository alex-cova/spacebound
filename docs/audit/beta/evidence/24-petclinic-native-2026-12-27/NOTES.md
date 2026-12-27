# PetClinic Kotlin native gate — 2026-12-27 (macOS arm64)

> **Follow-up:** evidence
> [`25-petclinic-http-surface-2026-12-27/`](../25-petclinic-http-surface-2026-12-27/)
> extends this gate to vets, owner search/details/forms and validation,
> pet/visit forms, `/oups`, and `/actuator` plus `/actuator/health`.

Host: Darwin 27.3 arm64, Swift 6.4.4, Apple Clang 21.0.0.
Build JDK: Amazon Corretto 21.0.11 with jmods. Gradle toolchain: Temurin
17.0.21.1. Runtime ABI: 15. The jar is the same Spring PetClinic Kotlin 4.2.0
artifact as evidence 18 (commit `a2a84574c73051783dbe6ef8dc02490a47ebc0c0`).

## Gate result

```sh
JAVA_HOME=/tmp/jdk17 \
SPACEBOUND_JDK_HOME=$HOME/.sdkman/candidates/java/21.0.11-amzn \
scripts/check-petclinic-kotlin.sh
```

Exit status **0** (`petclinic-gate.log`):

- `spacebound build ... --missing-classes=runtime --reflection=app` exited 0.
- `linked=True`, `diagnostics=0`, `main_class=org.springframework.samples.petclinic.PetClinicApplicationKt`.
- 37,799 classes loaded, 34,662 parsed, 26,624 classes compiled, 210,905
  reachable methods, 34,616 codegen modules; binary 1,004,911,344 bytes
  (`petclinic-stats.json`).
- Native server on port 18083: `GET /` → **200**, `GET /owners/find` → **200**;
  both HTML responses contain
  `<title>PetClinic :: a Spring Framework demonstration</title>`
  (`petclinic.root.html`, `petclinic.owners.html`).
- `petclinic.run.out` records Tomcat startup, Hibernate/JPA initialization,
  repository initialization and `Started PetClinicApplicationKt in 4.885 seconds`.
  The only build warning is the expected 1,501 missing optional classes
  (`petclinic.build.log`).


## Regression checks

- `swift test`: exit 0; 154 tests in 35 suites across the five test targets,
  including the nested Spring factory binary-name test (`swift-test.txt`).
- `scripts/build-runtime-classes.sh --check` with JDK 21 on `PATH`:
  `runtime/classes matches its sources`.
- `scripts/check-spring.sh` added `--missing-classes=runtime` to the
  `Factories` fixture check; `shop.Factories` builds with
  `--reflection=app --missing-classes=runtime`, prints the same stdout/stderr
  as the JVM, and exits 0. Only the expected four optional
  `jdk.internal.module` classes are missing from that fixture.

## What made it work

- **Spring metadata without broad rooting.** `META-INF/spring.factories`
  implementations are conditional on the factory key being reachable;
  `META-INF/spring/*.imports` candidates are present-only and root only
  entry points/conditions that can apply. Auto-configuration conditions from
  `META-INF/spring-autoconfigure-metadata.properties` filter classpath/web
  choices. Nested factory names such as `Outer.Inner` resolve to `Outer$Inner`
  through the lazy jar index.
- **Resources and scanning.** Resource directories inside `BOOT-INF/classes`
  are normalized like Spring Boot's launcher, app class bytes stay available
  for component scanning, and static/template resources are served.
- **Targeted reflection hooks.** Kept Spring configuration methods, controller
  and actuator handler methods, `@Reflective` members, Thymeleaf `Mvc`/`Fields`
  paths, `Class.getMethod` strings, runtime-class call classes, and a few JDK
  reflection details (annotation arrays, `TypeNotPresentException.typeName`,
  wrapper `TYPE` fields, `Module` metadata).
- **No runtime class definition.** Hibernate's ByteBuddy
  `BytecodeProvider` service is omitted because a native image cannot define
  proxy classes; Hibernate falls back to its no-proxy `BytecodeProvider`, which
  is sufficient for the verified pages. Runtime missing classes and methods
  from optional paths compile to `NoClassDefFoundError`/`NoSuchMethodError`.
- **Runtime fixes** cover annotation/reflection details, missing native lambda
  targets, Module interfaces, wrapper TYPE fields and the JDK reflection
  structures encountered by ByteBuddy/Hibernate/Spring during startup.

## Scope

The gate verifies `/` and `/owners/find` as required. Other actuator JSON
endpoints still need further Jackson/reflection metadata and are outside this
gate; Hibernate runtime proxies for lazy association loading remain
unavailable by design (no runtime class definition).
