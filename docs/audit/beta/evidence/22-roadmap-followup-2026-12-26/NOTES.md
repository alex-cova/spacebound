# Roadmap follow-up — 2026-12-26 (macOS arm64)

Host: Darwin 27.3 arm64, Swift 6.4.4, Apple Clang 21.0.0.
Parity JDK: Corretto/Amazon 21.0.11 (`~/.sdkman/candidates/java/21.0.11-amzn`, with jmods).
Phase 5 JDK 27: Corretto 27.0.1.1 (`SPACEBOUND_JDK27_HOME`).
Runtime ABI: 15 (`version.txt`); `swift test`: 151 tests in 34 suites, exit 0
(`swift-test.txt`); `scripts/build-runtime-classes.sh --check` reports
`runtime/classes matches its sources`.

## What changed

- **Runtime Module state and Thread state**: `Module` reads/exports/opens
  grants, packages, descriptor and caller-module hooks with `ModuleMethods`
  public APIs; `Thread` sleep/join/state/dump/validation and virtual-thread
  overrides (`VirtualThreadPaths`, `ModuleAccess`).
- **Runtime-owned public APIs**: `String.describeConstable` /
  `resolveConstantDesc` / bridge `compareTo` / legacy high-byte constructor,
  builder `compareTo`/append, `Pattern`/`Matcher` stream/function methods,
  method-handle `loop`/`iteratedLoop`, dynamic `byteArrayViewVarHandle`, and
  explicit `UnsupportedOperationException` for `ConstantPool` natives,
  runtime class definition (`MethodHandles.Lookup.defineClass`) and unsupported
  handle operations.
- **Reflection/inventory**: `ObjectStreamClass` replaced by a Java runtime
  descriptor implementation; serialization `reset`, `readLine`, protocol
  version 2 and nested `GetField`/`PutField` paths; inventory now separates
  `WITHHELD` intentional omissions and non-API helpers from `MISSING`
  methods, and class files major 49–65 (Java 5–21, including Kotlin's major 50
  reflection classes) are accepted.
- **XML**: `SchemaDVFactory`/`ObjectFactory` provider discovery and custom
  `SchemaFactory` providers are reachable; W3C XML Schema validation now
  matches the JVM (`XmlCore`), while DTD/catalogs/XInclude remain open.

## Gate results

`scripts/java-base-inventory.sh` ran all suites with coverage and passed
before writing the probe/report (`suites-run.txt`). All gate logs were copied
from that run (`check-core.txt`, `check-javabase.txt`, `check-xml.txt`,
`check-serialization.txt`, `check-classes.txt`, `check-streams.txt`,
`check-spring.txt`). In particular:

- `check-javabase.sh`: 8/8 ok (`ClassMetadata`, `HostLocale`,
  `OptionalReflection`, `ThreadCarrier`, `ApiGaps`, `VirtualThreadPaths`,
  `ModuleAccess`, `ConstantPoolProbe`) — `JAVABASE PASSED`.
- `check-xml.sh`: 3/3 ok (`XmlCore`, `XmlCore-documents`,
  `XmlCore-no-default-jdk`) — `XML PASSED`; includes W3C XML Schema validation
  and the custom `SchemaFactory` provider.
- `check-serialization.sh`: `ok ObjectStreams` — `SERIALIZATION PASSED`;
  includes reset, `readLine`, protocol version 2 and `ObjectStreamClass`
  descriptors.
- Existing gates rerun: core 6/6, classes 13/13, streams 6/6, spring all ok.
- `scripts/check-opt-levels.sh javabase` (`check-opt-levels-javabase.txt`):
  `-O0` 8 ok / 0 failed, `-O2` 8 ok / 0 failed, `same javabase`, exit 0.
- Inventory summary (`inventory-summary.txt`, 60,248 probed concrete
  methods, 3,942 abstract): **VERIFIED 13,572** (old 21 run: 13,494),
  **IMPLEMENTED_UNVERIFIED 33,191** (33,203), **MISSING 346** (2,058, −1,712),
  **BLOCKED 65** (2,754, −2,689), **WITHHELD 3,023** (new status),
  **UNSUPPORTED_BY_DESIGN 12,780** (11,468; 1,312 runtime-replaced non-API
  members reclassified). Built from compiled 44,106 (11,883 verified),
  runtime 2,255 (1,483 verified), substituted 402 (206 verified);
  `docs/java-base-blockers.tsv` shrank from 93 to 44 rows. Withheld reasons:
  1,058 reflection internals, 834 module-internal classes, 423 other
  runtime-replacement internals, 272 method-handle/JVM machinery, 255 loader
  internals, 181 stack/thread internals.
- `docs/java-base-inventory.tsv`, `docs/java-base-blockers.tsv` and
  `docs/java-base-packages.tsv` were regenerated with the `WITHHELD` status,
  `non_api` classification and new `javabase` coverage. The earlier
  Module/ModuleLayer/ConstantPool/Thread/String blocker lines disappeared or
  moved to `WITHHELD`/`UNSUPPORTED_BY_DESIGN` as appropriate.

## PetClinic Kotlin 4.2.0 follow-up

Same jar and JVM baseline as `../18-petclinic-2026-12-26/` (commit
`a2a84574c73051783dbe6ef8dc02490a47ebc0c0`; JVM `/` and `/owners/find` HTTP
200). Command:

```sh
export JAVA_HOME=$HOME/.sdkman/candidates/java/21.0.11-amzn
.build/debug/spacebound build \
  /tmp/spring-petclinic-kotlin/build/libs/spring-petclinic-kotlin-4.2.0.jar \
  -o /tmp/spacebound-petclinic5/petclinic --jdk "$JAVA_HOME" \
  --missing-classes=runtime --reflection=app \
  --stats-json /tmp/spacebound-petclinic5/stats.json
```

Result: **exit 0, linked=true, diagnostics=0** (was 87 diagnostics, linked=false):
37,799 classes loaded, 11,641 parsed, 9,264 compiled, 66,450 reachable methods,
11,632 codegen modules, 339 MB binary (`petclinic-stats.json`,
`petclinic-build.log`, `petclinic-summary.txt`). Class-file majors 49–65 let
Kotlin 2.5 reflection classes load; optional classes absent from the jar are
named in the 368-class `--missing-classes=runtime` warning and compile to
`NoClassDefFoundError` if used.

Native startup (`SERVER_PORT=18083`) stops at:
`SpringFactoriesLoader` cannot instantiate
`org.springframework.boot.webmvc.WebMvcWebApplicationTypeDeducer` (from
`META-INF/spring.factories`) with `ClassNotFoundException`
(`petclinic-startup.log`). `/` and `/owners/find` do not serve natively yet.

Two local experiments that rooted Spring resource-named classes are recorded
for the next step, not as the verified build: rooting every factory class and
method produced 61 diagnostics / 201,848 reachable methods
(`petclinic-broad-factory-experiment.log`); rooting only constructors still
produced 56 diagnostics / 196,691 reachable methods
(`petclinic-constructor-hints-experiment.log`) because keeping all
auto-configuration classes as objects pulls optional framework paths into the
closure. Follow-up needs narrower framework metadata (or
on-demand handling for those optional modules) rather than blanket rooting.

## Remaining explicit limits

- VarHandle coordinate transforms, `ByteBuffer` views and memory-segment
  invokers remain explicit `UnsupportedOperationException`.
- Serialization custom `writeObject`/`readObject`/`writeReplace`/`readResolve`,
  `Externalizable`, `ObjectStreamClass.getSerialVersionUID`/`toString`, and
  JVM wire compatibility remain unsupported.
- XML DTD/XInclude, catalogs, non-English message bundles and other XML APIs
  remain unverified; localized messages stay open.
- PetClinic native startup blocker above; `scripts/check-petclinic-kotlin.sh`
  now builds with JDK 21 and the two options and checks `/` + `/owners/find`,
  reporting this startup failure clearly.
