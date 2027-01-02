# Framework-aware reflection analysis

## Phase 0 baseline

The clean checkout was on main at `f9006baf990f77bd38a350bbd3511aace6b604e6`. The host ran Darwin 27.3.0 arm64, Apple Swift 6.4.4, Apple Clang 21.0.0 (clang-2100.5.3.3) and ld-27200. The default JVM was Corretto 27.0.1.1. Builds and comparisons use Corretto 21.0.11 with jmods from SDKMAN. The phase 5 regression uses Corretto 27.

The release build uses `swift build -c release`. The workspace sandbox required temporary module caches and SwiftPM's `--disable-sandbox` to avoid a nested sandbox failure. Maven's default repository lock failed under the workspace sandbox. The offline rebuild used `mvn -o -B -Daether.syncContext.named.factory=noop clean package` on a copy of the fixture. The HTTP runs require loopback access. The first PetClinic JVM run failed with a socket permission error. The retry passed the existing HTTP assertions.

| Input | SHA-256 | Verification |
| --- | --- | --- |
| Beta, original | `c447ffcf0d1d161db1861578beffd6307b33ac67fbb71e0b3d69b5614ecf7b4c` | 17 classes differed from the JDK 21 rebuild, including Greeters lambda names and generated definitions. |
| Beta, frozen | `ec001ae9e1f47f82aae998eceb715ddf12833be03e65aba87af23a0ae8d51b6c` | Built from fixtures/boot with Spring process-aot. |
| PetClinic Kotlin | `b3d797a2501f83047f95ebbfc01ea9f704904116cd1a63de34d23738c2055511` | Clean checkout at `a2a84574c73051783dbe6ef8dc02490a47ebc0c0`. All 31 classes matched the Kotlin build output and all 42 resources matched the sources. |

The application gates use `-O2 --reflection=app --missing-classes=runtime --no-cache` and separate output directories. Beta uses Spring AOT with default and formal profiles. PetClinic starts a fresh in-memory H2 database per process. The initial JVM check ran the same requests as the native script.

## Capability ledger

| Capability | Status | Evidence and limits |
| --- | --- | --- |
| Class-file annotations, parameter and type annotations, records | partial | ClassFile parsers and Analysis/AnnotationReflection.swift. Runtime coverage depends on the reflected class and reachable readers. The member probe checks a method annotation. |
| Generic reflection | partial | Analysis/GenericReflection.swift uses JDK repositories. Analysis/SignatureTypes.swift collects class names. Generic substitution needs separate verification. |
| Invocation, enumeration and field access | verified | Codegen/Codegen.swift emits member tables. scripts/check-reflection.sh and fixtures/reflection-analysis/ReflectionMembers.java exercise execution and metadata. The new probe matched JVM output at both optimization levels, including bridge and synthetic flags, inherited public lookup, overloads and initialization timing. |
| Inherited generic bean properties | missing | runtime/spacebound_runtime.c checks erased accessors. InheritedProperty.java prints java.lang.String and inherited on the JVM. Both native levels aborted in Introspector.findMethod before generic resolution. |
| Spring discovery and AOT | partial | Driver/Build.swift, Driver/SpringResources.swift and Analysis/FrameworkRules.swift cover factory resources, configuration conditions and selected callbacks. Beta passed default and formal profile comparisons with generated registrations and AOT enabled. |
| Reflection metadata import | partial | Driver/ReachabilityMetadata.swift reads class and method hints. Query and field capabilities need coverage. |
| Inferred application roots, bytecode propagation and strict diagnostics | missing | The baseline roots all code-bearing methods in the main input. |
| Linux arm64 and x86_64 application parity | unverified | No Linux runners available in this workspace. |

### Recorded results

The original compiler reported Spacebound 0.1.0, runtime ABI 19 and executable SHA-256 `acb3df3e94333d4b7484142e22756f1ae4e2d32f8f0c625c593142102820645a`. SwiftPM initially failed at dSYM generation after linking. The retry with expanded permissions completed. All 184 Swift tests passed.

| Workload | Reachable methods | Metadata modules | Executable bytes | Build seconds | Diagnostics |
| --- | ---: | ---: | ---: | ---: | ---: |
| Beta | 84,470 | 2,704 | 103,139,920 | 97.18 | 0 |
| PetClinic | 227,590 | 7,865 | 287,379,984 | 330.71 | 0 |

These are single baseline runs with concurrent CI activity. The raw stats are in `/tmp/sb-boot-base/stats.json` and `/tmp/sb-pet-base/petclinic-stats.json`. The first temporary PetClinic gate copy failed to locate the compiler after changing directories. The retry ran from the repository root.

Both Beta profiles passed `scripts/check-boot.sh` including the 30 concurrent order responses, invalid input and error paths. PetClinic passed the original assertions and the expanded JVM comparison with 25 requests, including persisted owner, pet and visit changes. The comparison checks status, redirects and bodies. It ignores the error timestamp, compares JSON objects by value and sorts validation messages inside each help span. The initial 23 raw bodies differed in actuator key order, the error timestamp and one validation message order.

The baseline CI run failed `check-spring.sh` on `AllLanguages-once`. Locale hashes differed beginning at es-419. A repeat with the original binary reproduced the mismatch. The other Spring checks, including BeanProperties, GenericTypes and TypeAnnotations, passed. Phase 6 skipped the optional fulljar check because test.jar was absent.

## Phases 1–3

The baseline passed 20 of 21 regression scripts. The locale failure is a baseline blocker for the full gate. The new Swift suites passed 188 tests with the Spring probe enabled.

| Capability | Status | Evidence and limits |
| --- | --- | --- |
| Requirement graph | partial | Analysis/ReflectionRequirement.swift and Reachability.swift queue exact member capabilities with independent origins and reuse the virtual dispatch worklist. ReflectionRequirementTests checks separate query and invocation requirements. The Driver includes requirements in module cache identity. Cache parity still needs verification. |
| Inherited bean accessors | verified | Analysis/InheritedTypes.swift resolves superclass type variables. Codegen/BeanHooks.swift and runtime/spacebound_runtime.c use the resolved descriptors for property lookup while preserving the original Method. The inherited String property and round trip matched the JVM at both levels in scripts/check-reflection-analysis.sh. |
| Structured signatures | partial | Analysis/SignatureTypes.swift preserves nested owners, bounds, arrays, wildcards and method variables. ReflectionRequirementTests checks substitution and shadowing. |
| Spring and binding | partial | Driver/SpringReflection.swift analyzes component scans, imports, callbacks and directional binding. SpringReflectionTests checks composed mappings, inherited generic DTOs, an out-of-scope dependency and removal of the unused method and its callee. The generated Spring classes have conservative coverage. Scan filters, alias resolution, mapper configuration, validation, recursive widening and unresolved type handling need further work. |
| Internal Boot comparison | verified | scripts/check-spring-reflection.sh builds the two variants and checks both profiles. The inferred configuration is internal to Driver tests. |

### Internal Boot milestone on Darwin arm64

Both builds used the frozen Beta JAR, Corretto 21, `-O2`, runtime missing classes and no cache. The app build used the release executable. The inferred build used the Driver test harness in debug configuration. These are development measurements from different builds of the compiler. They do not establish release savings.

| Measurement | App | Internal inference | Delta |
| --- | ---: | ---: | ---: |
| Distinct application reflection roots | 1,390 | 71 | −1,319 |
| Reachable methods | 84,470 | 82,956 | −1,514 |
| Compiled classes | 10,987 | 10,864 | −123 |
| Metadata-only modules | 2,704 | 2,708 | +4 |
| Executable bytes | 103,536,208 | 102,393,760 | −1,142,448 |

Both variants matched the JVM in the default and formal profiles, including invalid JSON, excessive items, missing orders, unsupported methods and the 30 concurrent order responses. The original inferred attempt kept all generated definitions and passed with 522 roots. The second build followed direct calls from the AOT initializer to registrations and suppliers, reducing the count to 71.

The count covers application seeds only. Existing framework rules, conditional hints, service providers and JDK support contribute additional edges. The root diff retained 51 method identities, removed 1,339 blanket method roots and added 20 metadata targets. The removed roots comprised 942 Boot loader methods, 357 other Spring methods and 40 Beta methods. The additions comprised 11 class tables and nine fields. Direct calls still reach methods such as OrderService.create. The independent fixture removed both Handler.unused and its Dependency class.

The 71 targets comprised 41 invocations, 10 constructors, 11 introspections and nine field accesses. The graph recorded 98 origins. The CGLIB fallback contributed 30 targets and the AOT initializer four. Other roots followed the five components, their constructors, two bean factories, five request mappings, an exception handler and binding paths. The full lists and origins are in `/tmp/sb-app2/stats.json` and `/tmp/sb-inferred2/stats.json`. Run `scripts/check-spring-reflection.sh` to regenerate the diff.

The cache test builds fresh, cold and warm images of the Spring probe and verifies reused modules. The initial byte comparison surfaced different Mach-O UUIDs and code signatures for different output names. The revised check compares linked text, constants and data and runs both images. It passed with 188 Swift tests.

### Regression investigation

The locale mismatch also reproduced with the new release compiler. A temporary copy of AllLanguages printed each locale's formatted texts instead of hashes. Of 159,055 output lines, 180 differed for UTC and four for Asia/Kolkata. For es-419 the JVM returned “tiempo universal coordinado” and the native image returned “hora universal coordinada”. A separate es-AR run matched. The JDK's time zone names depend on lookup order, as noted in scripts/GenerateLanguages.java. This mismatch predates the reflection changes and remains open.

The updated app compiler passed all 25 PetClinic comparisons with `scripts/check-petclinic-kotlin.sh -O2 --no-cache` on the frozen Kotlin JAR. The build linked with zero diagnostics, 1,088 application roots, 227,590 reachable methods, 27,695 compiled classes and 7,865 metadata modules. The executable was 288,816,544 bytes and the build took 331.83 seconds. This app image was 1,436,560 bytes larger than the original baseline. The new inherited-method descriptors add runtime data. These results cover app mode only.

The post-change `scripts/ci.sh` run passed 20 of 21 regression scripts. The only failure was the same AllLanguages-once mismatch in check-spring.sh. The optional fulljar subcheck was skipped. The phase gate is still open. Bytecode inference, strict mode, the public inferred option, inferred PetClinic, matched release measurements and Linux verification remain outstanding.

## Phases 4–5: bytecode inference, metadata hints and CLI

**Experimental:** `--reflection=inferred` needs `--experimental-reflection` and is not part of the Beta; its known wrong
behaviors are in [compatibility.md](compatibility.md#experimental).

The public `--reflection=inferred` mode now uses the requirement graph for
Spring rules, metadata hints and bounded bytecode inference. The previous
`--reflection=app` and `--reflection=full` behavior is unchanged. Inferred
builds keep every candidate target in a bounded set. An unresolved site in the
default inferred mode adds conservative application fallback roots and records
the site in stats; `--reflection-strict` rejects the same site with the caller,
descriptor, bytecode offset, uncertainty, fallback scope and a suggested hint.
`--reflection-strict` is only accepted with `--reflection=inferred`.

| Capability | Status | Evidence and limits |
| --- | --- | --- |
| Bytecode reflection inference | partial | `Analysis/ReflectionInference.swift` propagates strings, class literals, method types, constant class arrays, reflected members and Jackson type tokens through locals, stack operations, branches and short helper returns. It separates lookup from invocation for `forName`, method/constructor/field lookups, `Method.invoke`, reflective construction, `MethodHandles.Lookup`/handles, field access and `TypeReference<T>` DTO binding. Inference is limited to the main application archive and generated classes; dependency libraries rely on metadata and framework rules. Complex escaped values, programmatic helper factories beyond simple returns and full transducer budgets still fall back. |
| Metadata hints | partial | `Driver/ReachabilityMetadata.swift` imports conditional and legacy entries, query-only flags, fields, constructors, methods, top-level resources and proxies. Metadata introspection no longer initializes a class on its own; explicit hints can close owner-scoped dynamic sites. Unsupported or programmatic registrations do not yet produce dedicated diagnostics. |
| Inferred mode, strict and fallback | verified | `--reflection=inferred` and `--reflection-strict` are wired through `Driver/Build.swift` and `Spacebound.swift`. Differential probes matched JVM output at `-O0`/`-O2` for `Class.forName(..., false, ...)`, declared/inherited lookup, constructor and method invocation, field access, method handles, helper return chains and Jackson `TypeReference<Dto>`. Default dynamic fallback retained all application roots; strict rejected the same probe unless an explicit metadata hint closed it. |
| Diagnostics and cache | partial | `--why` explains classes, fields, exact overloads, metadata-only retention and removal of input members; `--stats-json` adds deterministic root counts by reason, emitted counts, reflection metadata byte estimate, fallback counts and unresolved-site records. Cache identity includes inferred requirements; fresh/cold/warm checks with `--verify-module-index` passed on the probes. Exact linker-map metadata byte accounting is still Phase 6 measurement work. |
| Phase 6 application parity and release | missing | Inferred PetClinic, Linux arm64/x86_64 runs, matched final-commit app/inferred measurements, three-build/five-start medians and raw release evidence remain to be run. The pre-existing `AllLanguages-once` locale mismatch is still an open regression gate. |

### Recorded probe results

The full `scripts/check-spring-reflection.sh` gate passed after the Phase 4–5
changes: both Beta profiles matched the JVM, inferred application roots fell
from 1,390 to 66 (with 2,816 total requirement targets including 2,752
metadata-only targets), reachable methods fell from 84,470 to 82,956, and the
deterministic reflection metadata byte estimate fell from 26,975,268 to
26,574,782. There were no unresolved sites or fallback in that run.

The smaller probes below were run on Darwin arm64 with Corretto 21.0.11 and
debug/release compilers at the current implementation commit. They are
functional probes, not release size measurements.

- `Probe`: `Class.forName("Probe$Target", false, ...)`, declared constructor and
  method lookup plus `Method.invoke` matched the JVM output. Inferred roots were
  3 distinct targets; `Probe$Target.unused()` was omitted from the image. Strict
  mode and default mode both succeeded with zero unresolved sites.
- `Dyn`: a class name supplied through `main` could not be resolved statically.
  Default inferred mode recorded three unresolved sites, applied application
  fallback and ran correctly. Strict mode failed with exit 1 and printed all
  three caller/offset diagnostics. Adding an explicit metadata entry for
  `Dyn$Target.run` closed the sites and let strict mode succeed and run.
- `MH`: `lookup.findVirtual`, `findConstructor`, `MethodType.methodType` and
  method-handle invocation matched the JVM; only the invoked method and
  constructor were required.
- `JackProbe`: Jackson 2.17.2 `readValue(..., new TypeReference<Dto>(){})`
  matched the JVM. Inferred requirements included `Dto` construction, its
  getter/setter and public fields; `Dto.unused()` was omitted. Strict mode
  succeeded with zero unresolved sites because library dependency code was not
  re-inferred and application inference covered the type token.
- `QueryProbe`: a `queryAllDeclaredMethods` metadata entry produced only type
  introspection metadata, did not run the target initializer, and strict mode
  succeeded.
- Cache: fresh/cold/warm inferred builds of `Probe` with
  `--verify-module-index` passed; the warm image matched the fresh output.

Remaining work before Phase 6 evidence can claim release gates is the same as
the approved plan: complete Spring analyzer breadth, broaden bounded bytecode
coverage for escaped values and remaining lookup shapes, add unsupported-hint
diagnostics, resolve the locale regression, then run matched app/inferred
measurements and cross-platform application parity on the final commit.
