# The C runtime

The runtime is a set of translation units that `runtime/manifest.json` lists.
Each is compiled and cached by itself, then linked with the program.

## Units

| Unit | Owns |
|---|---|
| `spacebound_runtime.c` | The core: class registry and metadata, initialization, exceptions and stack traces, allocation, threads, monitors, collector, reflection, modules, proxies |
| `strings/strings.c` | How a String is stored |
| `strings/builders.c` | `StringBuilder`, `StringBuffer` |
| `strings/unicode.c` | `Character`, case mapping, the Unicode tables and the JDK release that picks them |
| `lang/math.c`, `lang/arrays.c`, `lang/boxes.c` | `Math`, `Arrays`, the boxed numbers |
| `lang/charsets.c`, `lang/uri.c` | Charset conversion, `URI` |
| `io/files.c`, `io/nio.c`, `io/channels.c` | `java.io`, `sun.nio.fs`/`ch` files, selectors, pipes and datagrams |
| `io/image.c` | Files that the program holds |
| `io/inflate.c`, `io/zip.c` | DEFLATE for the image and languages, `java.util.zip` |
| `net/sockets.c`, `net/options.c` | `java.net`, socket options |
| `crypto/aes.c`, `crypto/bigint.c` | AES/GHASH, the RSA arithmetic |
| `system/locale.c` | The host locale, the JDK's own `Locale` fields and the language data |
| `system/properties.c`, `system/metrics.c` | System properties, the figures of the system and process |
| `system/exec.c`, `system/user.c`, `system/keychain.c` | Processes, the user, the empty keychain |

## Interfaces

- `spacebound_runtime.h` is the only interface to generated code. Its changes
  follow the ABI version in `Driver/Toolchain.swift`.
- `internal/*.h` is between units. What they declare has hidden visibility and,
  where it was once `static`, an `sb_` name.
- Small hot functions are `static inline` in those headers: the String
  accessors, appending to a builder, array length, `sb_publish` and the card
  mark of the collector. There is no link-time optimization, so a call between
  units is a real call.
- A mutable variable has one definition, in the unit that owns it.
- A public `spacebound_*` symbol must be declared outside the
  `visibility push(hidden)` block of a private header.

`sb_gc.h` is the exception to "units, not headers": the core and
`Tests/RuntimeTests/gc_test.c` include it.

## What stays in the core

- **Allocation, threads, monitors, exceptions, collector.** They share the
  thread records and the collector's tables. Splitting them would be a redesign.
- **Reflection, annotations, proxies, modules.** Fields and calls
  (`sb_fields.h`, `sb_reflect_call.h`) need the record types of the class
  registry (`reflect_reg_t`, `module_t`) and about twenty of its functions.
  Modules need the registry and its state. Moving them means defining the
  registry's interface first.
- **`sb_library.h`, `sb_process.h`, `sb_system.h`, `sb_watch.h`.** They walk
  threads, stacks or the heap.

## Locks and thread-local state in the units

| Where | State |
|---|---|
| `io/image.c` | `sb_jdk_files_lock`, and a lock local to one function |
| `net/sockets.c` | A lock local to one function |
| `system/locale.c` | One lock for each language file, and one local to a function |
| `io/nio.c` | Thread-local `sb_nio_errno` and file attributes |
| `strings/strings.c` | Thread-local UTF-8 views |

Rooting and blocking rules are in [garbage-collection.md](garbage-collection.md).

## Adding code

1. A function behind a JDK method goes to the unit of its package, with a
   `spacebound_*` name and the mapping in `Codegen/*Hooks.swift`.
2. A new file goes in `runtime/manifest.json`, with the files it embeds
   (`.incbin`) under `assets`. `RuntimeSourcesTests` fails for a `.c` or `.dat`
   file that is not listed.
3. Includes are followed to compute each unit's cache key, so use quoted
   includes relative to the file or to `runtime/`.
4. Start a unit with `#include "internal/common.h"`.
