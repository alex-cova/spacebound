# Compact resource images

`spacebound build` supports two resource retention modes:

```bash
spacebound build --release --resource-mode=compatible -o app aot.jar
spacebound build --release --resource-mode=compact    -o app aot.jar
```

`compatible` is the default. It preserves the existing resource layout,
lookup behavior, omission sentinels, archive slices and deduplication.

`compact` is an explicit opt-in closed-world mode. It keeps the logical
resource namespace separate from original archive storage:

- Application resources (resources of an input itself and of a Boot
  `BOOT-INF/classes` root) are retained.
- Metadata resource patterns and bundle requirements from reachability /
  Spring AOT metadata select resources from dependency archives.
- Service declarations, manifests, native-image metadata, Spring metadata,
  web resources, multi-release entries and legal/license files are retained
  even without an individual pattern.
- Dependency archive containers are replaced by their selected logical
  entries instead of embedding the whole original JAR/ZIP bytes.
- Signed archives and archives explicitly included as a whole-root resource
  keep their original bytes.
- Unmatched dependency resources are omitted. Requesting one returns the
  normal missing-resource result for the Java API; compact mode does not add
  a sentinel row or fabricate an entry.
- If no metadata/resource requirements are available at all, selection falls
  back conservatively to retaining every entry instead of guessing.
- Selected standalone payloads are stored raw or as raw DEFLATE ranges,
  whichever is smaller. Identical payloads are deduplicated across roots
  while each logical root/entry remains distinct.

## Source of requirements

Compact mode reads `resourcePatterns` from reachability metadata, including
Spring AOT's generated `reachability-metadata.json` and GraalVM
`resource-config.json` files under `META-INF/native-image/`, plus metadata
directories passed with `--reflection-config`. Patterns support `*`, `?` and
`**`; a pattern without wildcards matches an exact resource path, including a
directory entry, and `dir/**` includes the files below a directory. Including
an archive path (for example `BOOT-INF/lib/foo.jar`) retains the whole
archive bytes as a compatibility override.

## Diagnostics

A compact build prints one summary line. `--stats-json` contains a
`resource_mode` field and a `resources` object with:

- selected/omitted entry counts,
- full-archive and virtual-root counts,
- retained raw archive bytes,
- image payload bytes, deduplicated bytes, compression savings and compressed
  entry count,
- conservative fallback counts and reasons,
- per-root retention decisions (`kind`, `reason`, selected/omitted counts and
  retained archive bytes).

## Scope and limitations

Compact mode is intended for an application whose resource requirements are
covered by its metadata, static analysis and the retained framework rules.
It is not a promise that arbitrary runtime-computed names or raw archive
inspection of an omitted dependency archive will work. Use `compatible`, or
explicitly include the affected archive/root, when a library needs original
archive bytes or unlisted resources. Archive entry attributes, signatures,
timestamps and physical archive layout are preserved only for roots retained
as full archives; virtual roots expose logical entries and directory
enumeration.

The resource image row layout and runtime reader are shared with compatible
mode; launcher/build cache keys include the resource mode and image digest.
The runtime expansion cache for compressed entries remains process-lifetime,
so repeated reads trade memory for decompression work.
