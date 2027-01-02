# Compact resource image audit

This audit records the resource storage/access inventory and the measured
compatible vs compact resource results before changing any default.

## Storage inventory (current checkout)

- **Discovery:** `Sources/ClassFile/ClassSource.swift` and
  `Sources/ClassFile/ClassIndex.swift` walk input directories and ZIP/JAR
  files, including nested Spring Boot libraries and multi-release entries.
  `inputs` normally use the input basename as the resource root; Boot
  `BOOT-INF/classes/` resources use `<root>/BOOT-INF/classes`, and nested
  archives use `<root>/<archive path>` as their own root namespace.
- **Ordering:** archive entries are emitted in archive order, then nested
  archive resources; `versionedEntries` replaces a logical entry with the
  latest eligible `META-INF/versions/<n>/` entry for the effective Java
  release while retaining versioned entries as their own paths. Service files
  suppressed by `suppressedServiceResources` are still filtered.
- **Build packaging:** `Sources/Driver/Build.swift` builds `ResourceImage`
  rows. The image collapses repeated `root/name` rows, deduplicates identical
  `Data` bytes, reuses slices from embedded JAR/ZIP central directories, and
  marks class bytes absent from the reachability class set with the `-2`
  sentinel. Directory entries are `-1`; ordinary empty files are size `0`.
- **Index/row cost:** each retained row is a
  `spacebound_resource_t` (`root`, `name`, offset, size, compressed size),
  encoded as 40 bytes in the launcher's C table. Names and roots remain
  separate C strings in the executable.
- **Runtime reader:** `runtime/io/image.c` registers the table and checks
  rows in order. Lookup matches resource names rather than roots for
  class-loader lookups; filesystem-style paths use `IMAGE_HOME` plus root and
  name. Concurrent first reads of a compressed row are locked and expanded
  into a process-lifetime per-row buffer. The runtime already supports raw
  DEFLATE rows, but the builder previously did not compress separately
  stored payloads.
- **Revision/cache keys:** the launcher source contains the full row table;
  the launcher object key includes that source and the payload digest. The
  link stamp includes the launcher identity, and the build-record fingerprint
  includes the build options and input contents. Resource mode now
  participates in the requesting fingerprint, launcher key and link stamp.

## Runtime access surface

Supported resource observations in this checkout include:

- `Class.getResource` / `getResourceAsStream` with absolute and package-relative
  names, and `ClassLoader.getResource` / `getResources` / `resources` /
  `getResourceAsStream`, resolved by the generated resource hooks.
- URL creation for image files and read-only filesystem paths under
  `IMAGE_HOME`; directory stat/listing/access and image file reads.
- ServiceLoader declarations and Spring/classpath resource scanning by the
  compiled application, reachability metadata resources and generated AOT
  resources.
- Resource bundles and locale/JDK resources supplied through the resource
  table or JDK resource files.

Operations that need original archive identity/structure/bytes are distinct
from logical entry reads. No dedicated runtime implementation of
`JarURLConnection`/`JarFile` archive semantics was found in the native
runtime's resource/image layer; archive-dependent behavior therefore requires
retaining the original archive bytes (and is conservatively preserved for
signed roots and explicit whole-root overrides). A root whose entries are
virtualized by compact mode is exposed as logical files and directories, not
as an original ZIP/JAR file.

## Retention and compact policy

- `compatible` keeps the existing behavior and layout. It emits no new
  storage decisions and remains the default.
- `compact` keeps application roots whole (all resources of each input and of
  `BOOT-INF/classes`), selects dependency-root resources from effective
  reachability/Spring metadata resource patterns, and always retains
  framework/service/manifest/native-image/Spring/web/multi-release/legal
  files. It omits unmatched dependency resources and class sentinel rows.
- Signed archives and archives matched explicitly as a whole-root resource
  retain original bytes. With no requirements at all, compact falls back to
  retaining every entry with a recorded reason.
- Selected standalone payloads are compressed with raw DEFLATE only when the
  compressed representation is smaller. Archive containers are never
  recompressed, preserving slice reuse and original bytes when retained.
- The image row layout and runtime reader are shared with compatible mode;
  compact mode is defined by its selection contract and payload encoding
  (the reader already supported compressed rows).

## Measured result

Measurements are repeated on JDK 27 with the release compiler and the fixture
`fixtures/aot/target/aot.jar`; compatible and compact builds use the same
options (`--spring-aot=enabled --reflection=app --missing-classes=runtime`)
and isolated caches. See
[`docs/development-evidence/compact-resource-image/`](development-evidence/compact-resource-image/).

Measured on JDK 27.0.1, release profile, fixture `fixtures/aot/target/aot.jar`
(58 MB input), with `--spring-aot=enabled --reflection=app
--missing-classes=runtime` and isolated caches:

| Measurement | compatible | compact | change |
| --- | ---: | ---: | ---: |
| Executable bytes | 257,036,480 | 187,207,064 | **-69,829,416** |
| Resource image payload bytes | 68,073,000 | 2,537,705 | -65,535,295 |
| Resource entries retained | 37,694 | 3,407 | -34,287 |
| Full archive roots | 0 | 1 | +1 |
| Virtual logical roots | 0 | 74 | +74 |
| Raw archive bytes retained | 60,781,513 (inside payload) | 688,559 | — |
| Deduplicated bytes reported | 104,699,117 | 1,621,906 | — |
| Compressed entries / bytes saved | 0 / 0 | 975 / 6,925,516 | — |
| `resources_and_launcher` seconds | 1.59 | 16.51 | +14.92 |
| Total build seconds | 106.49 | 121.11 | +14.62 |
| Peak RSS bytes | 8,179,761,152 | 7,503,970,304 | — |

The omitted bytes are mainly embedded dependency archive containers and
unmatched dependency entries. The single retained full archive is
`BOOT-INF/lib/h2-2.4.240.jar/org/h2/util/data.zip`, named explicitly by H2's
resource metadata. Two roots remain complete application roots; two are
runtime/JDK class-resource roots retained conservatively.

A standard-profile compact build passed the existing `scripts/check-app.sh`
AOT fixture comparison against the JDK 27 JVM: 48 answers matched, including
`/words`, `/units`, profiles, YAML/properties configuration, validation
message bundles, service loading, JPA/H2 and reflection. Values are in
[`docs/development-evidence/compact-resource-image/aot-java27.json`](development-evidence/compact-resource-image/aot-java27.json).
This single fixture does not establish universal equivalence; the compact
contract and its retained framework rules are the scope.

The compact executable is still 187.2 MB, not under 100 MB. Resource storage
is no longer its dominant size; the remaining instructions, text constants,
metadata tables and runtime dominate as in the earlier binary-size audit.

## Known limitations and follow-ups

- The process-lifetime expansion cache can retain all expanded compressed
  entries; streaming/eviction were not changed without a separate memory
  measurement.
- Virtual roots expose logical entries and directory enumeration but not
  physical archive layout, per-entry timestamps/attributes, or signature
  verification of an omitted archive. Use compatible mode or a whole-root
  include for those roots.
- Compact mode’s pattern-based dependency selection is a closed-world
  contract. The representative Spring fixture keeps application resources
  whole because metadata alone does not name every runtime resource access
  (for example application files read through framework classpath helpers).
- The binary image format is trusted static data generated by the compiler;
  runtime payload bounds/CRC validation and corruption recovery remain a
  follow-up rather than a new general archive subsystem.
- Tests were run on the requested JDK 27 only; gates that hard-code JDK 21
  were not substituted with another JDK.
