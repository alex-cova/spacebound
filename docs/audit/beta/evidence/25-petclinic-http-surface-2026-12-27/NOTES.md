# PetClinic Kotlin HTTP surface — 2026-12-27 (macOS arm64)

Source: Spring PetClinic Kotlin 4.2.0, commit
`a2a84574c73051783dbe6ef8dc02490a47ebc0c0`, Spring Boot 4.2.1, Kotlin 2.5.0.
Built with JDK 21 (`--missing-classes=runtime --reflection=app`), native server
on port 18083. JVM baseline: the same Boot jar run with JDK 21 on port 18091.
Host: Darwin 27.3 arm64. Build JDK: Amazon Corretto 21.0.11; Gradle JDK 17.

## Surface verified

`scripts/check-petclinic-kotlin.sh` now checks all of these on the native
server and compares the status, redirect location and content:

- `/` and `/owners/find` (200, PetClinic title)
- `/vets.html` (200), `/vets.json` (200), `/vets.xml` (200)
- owner search submit via the Kotlin app's form mapping
  `GET /owners?lastName=...` (single owner 302 -> `/owners/1`, multiple
  owners 200 list, no match 200 with "has not been found")
- owner details `/owners/1` and `/owners/6` (200; pets, visits and dates)
- owner create/edit forms `/owners/new`, `/owners/1/edit` (200)
- validation errors on create and edit POSTs (200 with `must not be empty`
  and the `@Digits` error), and valid create/edit POSTs (302 redirects)
- pet create/edit forms, validation and save; visit form and save
- `/oups` (500 JSON error)
- `/actuator` and `/actuator/health` (200 JSON; `_links` and `UP`)

`POST /owners/find/search` is not a route of PetClinic Kotlin 4.2.0; the search
form submits `GET /owners`. It returns the same 404 as the JVM (verified in the
comparison probe).

## JVM comparison

`http-surface-report.txt` (native) and `jvm-surface-report.txt` (JVM) show
identical status codes, redirect locations and byte lengths for all tested
routes except `/actuator/metrics` (the JVM has extra JVM-specific meters) and
`/actuator/mappings` (3 bytes; map iteration order). Deterministic HTML/JSON
bodies (root, owner search/details/forms, vet pages including `vets.json` and
`vets.xml`, pet/visit forms, saved owner/pet/visit render, health, actuator
links, error bodies with timestamps normalized) are identical. Two ordering
differences are expected: actuator `_links` key order follows map iteration,
and constraint violation order on one field (`telephone`) can swap between
`@NotEmpty` and `@Digits`.

## Hibernate without runtime proxies

Hibernate still uses its no-proxy `BytecodeProvider` (its ByteBuddy service
registration is omitted at build time). The tested pages exercise the
associations that PetClinic loads without a runtime proxy:

- `/owners/6` renders `owner.pets`, `Pet.type` and `visit` rows
  (`Samantha`, `Max`, `rabies shot`, `neutered`);
- `/owners/1/pets/1/edit` renders `Pet.type`; the visit form renders
  `Pet.owner` (`George Franklin`);
- `/vets.html` renders EAGER `Vet.specialties` (`radiology`).

A lazy association that Hibernate would have to initialize through a generated
proxy remains unsupported and is documented as an explicit limit in
`docs/spring.md`.

## Rules and fixes that made it work

- **Stable framework reflection rules** in `Sources/Analysis/Reachability.swift`:
  - Thymeleaf expression objects (`org.thymeleaf.expression/*` and the Spring 6
    `Fields`, `Mvc`, `RequestDataValues`, `Themes` objects) keep their public
    methods, and `Mvc` keeps its delegate constructors.
  - Calls on Spring Data repository interfaces keep the matching public methods
    on concrete repository implementations (`SimpleJpaRepository`) and their
    non-platform superclasses; unmatched methods stay out.
  - Spring Boot actuator/health response DTOs keep their public zero-argument
    accessors for Jackson (`Link.getHref`, `CompositeHealthDescriptor.getComponents`,
    metrics/caches/mappings descriptors, health `Status.getDescription`).
  - `noteMemberTypes` and `keepNamedMethod` are memoized so repeated reflection
    lookups do not re-parse signatures.
- **Runtime reflection annotations:** `JavaLangAccessMethods` returns null for
  raw class/executable type annotations and constant pools, so Kotlin
  reflection/Jackson no longer aborts on `TypeVariable.getAnnotations` when
  serializing entities (`/vets.json`).
- **Check-spring regressions fixed:** `DeadBranches` knows
  `VM.isModuleSystemInited()` is false, so `StackTraceElement$HashedModules`
  no longer reaches withheld `ModuleReferenceImpl`; `SharedSecrets`
  stream/writer access getters are null hooks and all setter registrations are
  no-ops.

## Gates

- `swift test`: exit 0, 159 tests in 35 suites (`swift-test.txt`).
- `scripts/check-spring.sh` with JDK 21 and the release binary: exit 0,
  241 `ok` lines, `SPRING PASSED` (`check-spring.log`).
- Release PetClinic gate (`SPACEBOUND=.build/release/spacebound`): exit 0,
  `methods_reachable=212571`, `diagnostics=0`, `linked=True`,
  37,799 classes loaded, 26,666 classes, 34,660 codegen modules, 962 MiB
  binary (`petclinic-release-gate.log`, `petclinic-stats.json`).
- Debug PetClinic gate (`SPACEBOUND=.build/debug/spacebound`): exit 0,
  `methods_reachable=212571`, `diagnostics=0`, `linked=True`,
  37,799 classes loaded, 26,666 classes, 34,660 codegen modules, 962 MiB
  binary; all surface checks passed (`petclinic-debug-gate.log`).
