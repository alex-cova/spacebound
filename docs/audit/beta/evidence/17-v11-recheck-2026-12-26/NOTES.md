# v11 recheck — 2026-12-26, commit 33cd2fb, macOS arm64

Host: Darwin 27.3.0 arm64 (Apple M1 Pro), Swift 6.4.4, Apple Clang 21.0.0.
Parity JDK: Corretto/Amazon 21.0.11 (`~/.sdkman/candidates/java/21.0.11-amzn`, has jmods).
Release host JDK: Corretto 27.0.1.1 (jmods). Evidence was collected after the
contract/docs edits; only the `failKeepingTemp` warning cleanup and one
redundant `try` changed in `Sources/Driver/` during this pass.

## Commands and results

- `swift build -c release` — succeeded (release binary built; remaining Swift
  warnings are pre-existing unused/deprecated warnings outside `Lib.swift`).
- `.build/release/spacebound version` — `0.1.0`, **runtime ABI 15** (`version.txt`).
- `swift test` — all suites pass, **151 tests in 34 suites** (27+35+21+8+60),
  exit 0 (`swift-test.txt`).
- `git`/CI: GitHub Actions run 51983661909 on `33cd2fb` succeeded 32m07s
  (`ci-run.json`); includes all `scripts/ci.sh` gates, `check-opt-levels.sh`
  and the `spring-boot` job running `scripts/check-boot.sh`.

## v10 "still must-fix" interface-call probes

v10 said calls through interfaces on built-in classes could crash:
`Comparable.compareTo/toString/equals/hashCode` (generic max on `Integer`,
`String`, …), `CharSequence.equals/hashCode`, and `Type.getTypeName()` on a
`Class`.

- `InterfaceCalls.java` exercises those cases; `InterfaceCalls.jvm.out` vs
  `InterfaceCalls.native.out` are byte-identical (`InterfaceCalls.diff.txt`:
  `INTERFACE PROBE MATCH`), exit 0 both, no stderr.
- `scripts/check-classes.sh` (`check-classes.txt`) — all 13 checks `ok`,
  including `BuiltinInterfaces`, `BuiltinInterfaces-reflection`,
  `BuiltinInterfaces-gc-stress`, then `CLASSES PASSED`. This fixture covers
  generic `max`/`cmp` on boxes, String, File, enums, records, raw
  `Comparable` casts, `CharSequence.equals/hashCode`, `Type.getTypeName`, and
  lambda method references.
- Result: the v10 must-fix item is resolved on current main (macOS arm64).

## Streams and core roadmap phases 3–5

- `scripts/check-streams.sh` (`check-streams.txt`) — all six fixtures ok:
  `StreamOps`, `StreamOrder`, `StreamTypes`, `OwnSpliterator`, `OwnCollector`,
  `StreamCalls` (parallel pipelines, primitive streams, collectors, etc.).
- New `scripts/check-core.sh` + `fixtures/core/src/`
  (`check-core.txt` / `check-core-local.txt`): `LangCore`, `CollectionsCore`,
  `ConcurrencyCore` plus GC-stress variants all match JVM stdout/stderr/exit;
  `CORE PASSED`.
- `scripts/check-opt-levels.sh core` (`check-opt-levels-core.txt`): `-O0` and
  `-O2` both exit 0 with 6 ok, 0 failed; `same core`.
- Added `check-core.sh` to `scripts/ci.sh`, `check-opt-levels.sh`, and the
  default suite list of `scripts/java-base-inventory.sh`; added
  `fixtures/core/build/` to `.gitignore`.

## Java XML baseline implemented and verified (2026-12-26 follow-up)

The former blocker is now fixed on this tree. Sources changed for it:

- `Sources/Driver/OpenJDK.swift`: added the `com/sun/xml/internal/` package to
  the on-demand `java.xml` module, and embedded non-class `java.xml` module
  resources (message/entity `.properties` files) in the image when XML classes
  are present.
- `Sources/Analysis/Reachability.swift`: load superclass/interface shells when
  a class is loaded for method resolution; keep JAXP provider classes named by
  `FactoryFinder` (with their no-arg constructors and initializer); follow XML
  message bundles via `SecuritySupport.getResourceBundle` and the serializer's
  `Messages(String)`; keep XPath function constructors and `ObjectPool(Class)`
  reflected constructors.
- `Sources/Codegen/Codegen.swift`: register instance sizes for every emitted
  class so reflection constructor fallback allocates the real object size.
- `runtime/spacebound_runtime.c`: use the registered size in
  `spacebound_reflect_ctor_newInstance` when no generated `__construct` is
  available.
- `Sources/Codegen/LoaderHooks.swift`: removed the name-only gate on
  `org/w3c/dom/` and `javax/xml/parsers/`; `Sources/ClassFile/ClassSource.swift`
  exposes `Resource.init` to the driver.

Evidence:

- New `fixtures/xml/src/XmlCore.java` and `scripts/check-xml.sh` compare DOM,
  SAX, XPath, identity Transformer and StAX plus malformed-XML stderr with the
  JVM: `ok XmlCore`, `ok XmlCore-documents` (`--reflection=app`),
  `ok XmlCore-no-default-jdk (rejected)`, `XML PASSED` (`check-xml.txt`).
- `scripts/check-opt-levels.sh xml` (`check-opt-levels-xml.txt`): `-O0` and
  `-O2` both 3 ok / 0 failed, `same xml`.
- Existing gates rerun after the changes: `swift test`, `check-jvm`,
  `check-core`, `check-classes`, `check-streams` all pass.
- `limits-probes.txt` now records `XmlParse` matching the JVM output and
  exit 0.

## Basic object serialization implemented (2026-12-26 follow-up 2)

- Added runtime replacements `runtime/java/java/io/ObjectOutputStream.java` and
  `ObjectInputStream.java` (compiled into `runtime/classes` by
  `scripts/build-runtime-classes.sh`) and allowed those two classes to load
  instead of trapping as name-only (`runtimeJDKClasses` / `isNameOnlyClass`).
- The format is explicitly Spacebound-specific: header `0x53425231`, typed
  values, primitive/reference arrays, common collections, enums, Serializable
  field graphs with shared-reference/cycle handles, and primitive stream
  methods. `ObjectStreamClass` remains a loud trap, and JVM wire bytes are
  rejected with `StreamCorruptedException`.
- Added the runtime allocation hook
  `spacebound_serialization_allocate` (via `ObjectInputStream.allocateInstance`)
  so Serializable classes without a retained constructor can be restored from
  their registered instance layout.
- New `fixtures/serialization/src/ObjectStreams.java` +
  `scripts/check-serialization.sh`: `ok ObjectStreams`, `SERIALIZATION PASSED`
  (`check-serialization.txt`). `scripts/check-opt-levels.sh serialization`
  runs the same fixture at `-O0` and `-O2`.
- `ObjectRoundTrip` now round-trips the HashMap correctly; its byte count
  differs (JVM 181, Spacebound 79) because of the documented wire-format
  divergence (`limits-probes.txt`).

Remaining limits for this slice: schema/DTD validation, XInclude, catalogs,
custom factory providers, non-English XML message bundles and other `java.xml`
APIs are not verified. Object serialization beyond the basic subset (custom
hooks, Externalizable, ObjectStreamClass, JVM wire format/class evolution)
remains out; PetClinic was not attempted (needs database/template coverage
beyond the verified Spring Boot program, covered by the green `spring-boot`
CI job `check-boot.sh`).

## Platform evidence

Only macOS arm64 was tested locally. Linux is unsupported out of the repo;
the roadmap/performance Linux numbers are historical measurements with local
wrappers not checked in, now labelled as such in `README.md`,
`docs/spring.md`, `docs/java-base-roadmap.md`, and
`docs/compiler-performance.md`.

## Earlier exploratory java.xml blocker (fixed in the follow-up above)

For the roadmap's "java.xml next" item, a local experiment removed the
name-only gate on `org/w3c/dom/` and `javax/xml/parsers/` in
`Sources/Codegen/LoaderHooks.swift` (reverted; no source change landed):

- `DocumentBuilderFactory.newInstance` then builds, but at run time
  `FactoryFinder` throws `FactoryConfigurationError: Provider
  com.sun.org.apache.xerces.internal.jaxp.DocumentBuilderFactoryImpl not
  found` — the JDK provider class is named from a service/property string and
  is not pulled into the image.
- Naming the provider class directly with a Java 21 `--add-exports` probe gave
  a build failure in `com/sun/xml/internal/stream/...` classes (for example
  `Entity$ScannedEntity`, `ThreadLocalBufferAllocator`) because the on-demand
  `java.xml` package list lacks `com/sun/xml/internal/` and related internals.
  Log: `xml-direct-blocker.txt`.
- The gates were restored before this follow-up; the follow-up above then
  implemented provider discovery and resources, and `limits-probes.txt` now
  records `XmlParse` passing.

## Local regression sweep note

After the `java.xml` changes, local `scripts/check-spring.sh` (JDK 21 Amazon) had
only `Interfaces` and `Management` mismatches; both are host/JDK-specific and
unchanged by this work (runtime `getHardwareAddress` returns the loopback-ish
MAC record on this macOS 27.3 host, and the local JDK 21 MemoryMXBean reports
`heap.used == 0` early). A `Bundles` regression from the new bundle-name guard
was found and fixed by keeping unqualified `$`-nested app bundle names, and
`Bundles` then passed. CI (macOS arm64, Corretto 21) remains the full
`check-spring.sh` gate to rerun after committing.

Final serialization checks after the `ObjectInputFilter` compatibility
methods: `check-serialization.txt` (`SERIALIZATION PASSED`, exit 0),
`check-opt-levels-serialization.txt` (`-O0` and `-O2` both 1 ok / 0 failed,
same serialization), `check-xml.txt` (`XML PASSED`), `check-classes.txt`,
`check-core.txt`, and `swift test` (151 tests, exit 0). `limits-probes.txt`
was refreshed: `ObjectRoundTrip` round-trips the HashMap (JVM byte count 181
vs Spacebound 79, documented wire-format divergence); `XmlParse` matches the
JVM.
