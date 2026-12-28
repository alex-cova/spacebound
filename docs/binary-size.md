# Binary size: the 962 MiB PetClinic executable

## What was measured

Spring PetClinic Kotlin 4.2.0 (pinned commit `a2a84574`) built with JDK 21
`--missing-classes=runtime --reflection=app` produced a
**1,004,911,344-byte** (958.4 MiB; reported as about 962 MiB by filesystem
accounting in the v12 evidence) Mach-O arm64 executable. The image contained
37,799 loaded classes, 26,666 classes in the binary and 212,571 reachable
methods from 34,660 codegen modules. Raw measurements are in
[`docs/audit/beta/evidence/26-goals-2026-12-27/`](audit/beta/evidence/26-goals-2026-12-27/).

## Where the bytes went

`size -m` and `otool -l` on the preserved binary broke the file down as
follows:

| Region | Bytes | Share | Contents |
|---|---:|---:|---|
| `__TEXT,__text` | 443,140,536 | 44.1% | unoptimized (`-O0`) machine code, one module per class |
| `__TEXT,__const` | 214,759,923 | 21.4% | vtables, reflection bundles, generated constant tables |
| `__DATA_CONST,__const` | 52,791,504 | 5.3% | class metadata and constant data |
| `__TEXT,__cstring` | 65,987,047 | 6.6% | Java string literals, method/field names, class names |
| `__TEXT,__unwind_info` + `__eh_frame` | 21,467,956 | 2.1% | unwind tables for every compiled function |
| `__LINKEDIT` | 202,948,608 | 20.2% | symbols, export trie, chained fixups, code signature |
| other `__DATA` / headers | ~7.3 MB | 0.7% | globals, headers, page padding |

The `__LINKEDIT` segment alone was 193.5 MiB. It held:

- `LC_SYMTAB`: **927,012** symbols, with a **101,429,352-byte** string table;
- `LC_DYLD_EXPORTS_TRIE`: **48,104,784 bytes**;
- `LC_DYLD_CHAINED_FIXUPS`: **29,206,872 bytes**;
- `LC_CODE_SIGNATURE`: 7,790,144 bytes.

`nm -gU` showed **916,431 external defined symbols**. The largest groups were
266,419 ordinary methods/fields and runtime symbols, 188,372 proxy-call
wrapper methods, 115,637 reflection annotation member arrays, 95,604
reflection tables, 86,980 field symbols, 43,761 reflection invoke/construct
helpers, 42,581 class metadata globals, 42,459 vtables and 34,618
registration functions. Every Java method, table and helper was a global
export because cross-module calls need a link name, and nothing told the
linker that the symbols were not part of the executable's public ABI.

The rest of the size is the expected cost of a whole-program `-O0` image:
all 212k reachable methods are emitted as separate unoptimized functions,
with no LTO or cross-module inlining, and each class carries its reflection
and metadata tables. That portion is dominated by real code and data, not
symbol-table bookkeeping.

## Fix: stop exporting an executable's private symbols

An AOT executable has no plugins, dylibs or runtime symbol lookups into its
own image. `unusedCodeFlags` in `Sources/Driver/OptimizationLevel.swift` now
adds, for Apple targets:

```text
-Wl,-dead_strip -Wl,-no_exported_symbols -Wl,-x
```

`-no_exported_symbols` removes the export trie and chained fixups for
program symbols; `-x` omits non-global symbols from the output symbol table.
The linker keeps code reachable from the entry point. On Linux the
equivalent flags are `-Wl,--gc-sections -Wl,-s` (plus `-lm`, which is needed
for `BigInteger`/`HashMap` math on glibc). Link flags are part of the link
stamp, so a cached executable is relinked when they change.

### Result on the same PetClinic jar

| Metric | Before | After | Change |
|---|---:|---:|---:|
| File size | 1,004,911,344 B (958.4 MiB) | 813,317,040 B (775.6 MiB) | **-191,594,304 B (-19.1%)** |
| `__LINKEDIT` | 202,948,608 B | 7,159,808 B | -195,788,800 B |
| Symbols (`nm`) | 927,012 | 222 | -99.98% |
| Export trie | 48,104,784 B | 8 B | effectively removed |
| Chained fixups | 29,206,872 B | 9,976 B | -99.97% |
| Symbol string table | 101,429,352 B | not present | removed |

The new binary still contains the slightly larger compatibility image
(26,764 classes, 213,936 reachable methods versus 26,666/212,571), so the
saving is purely from removing link-level overhead. The full PetClinic gate
passed against the new binary: all HTTP surface checks from `/` through
`/actuator/health` matched, and the release build used
`--missing-classes=runtime --reflection=app` with the pinned JDK 21.
A clean build of the pinned jar took 203.5 s with the release compiler
(reachability 62.3 s, codegen 31.1 s, Clang 91.2 s, link 6.7 s).

A smaller check shows the same effect at every size: Hello World went from
276,704 to 235,136 bytes (-15.0%) and its symbol table from 870 to 57
entries; a small network program dropped from 37.5 MB to 31.8 MB.

## What is left (not done here)

The remaining bytes are code and data, not exports:

- `-O0` is the default and accounts for most of `__text`; `-O2` trades compile
  time for smaller/faster code, but changes nothing about correctness.
- Codegen still marks methods, vtables and reflection tables as global. The
  linker now hides them, but marking module-private tables (`internal`,
  `private`) would also let LLVM/Clang drop more metadata and could reduce
  `__TEXT,__const` and `__TEXT,__cstring` further. This was left out to avoid
  changing generated IR/cache identities further in the same change.
- Per-module Clang compilation prevents cross-module dead-code elimination
  and LTO. A fused/LTO link or section-level LLVM module could remove
  unreachable methods and deduplicate constants, at a large compile-time
  cost.
- Reflection tables for classes that are never reflected on are created
  because a class is reachable; filtering them by reflection mode would
  shrink `__TEXT,__const` for `--reflection=app` images.
