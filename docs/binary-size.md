# PetClinic binary size

> CI also enforces small executable-size budgets for `fixtures/phase4` `Ops`
> and `fixtures/core` `LangCore`; see `scripts/budgets.json` and the
> [CI budgets](compiler-performance.md#ci-budgets) section. The PetClinic
> figures below are measured outside the per-PR budget job.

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
| `__TEXT,__const` | 214,759,923 | 21.4% | mostly (213 MB) the embedded resource image; smaller generated constants |
| `__DATA_CONST,__const` | 52,791,504 | 5.3% | pointer-bearing constant tables (vtables, reflection bundles, metadata) |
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

## Second pass: internal linkage, app reflection tables, and `-O2`

### Linkage and reflection tables

The generated IR still uses cross-module symbols for Java methods, class
metadata, static fields, guards and reflection entry points, because another
module can call them. Everything that only a module itself can reference is
now local:

- vtables, lambda vtables, reflection method/constructor/field/annotation
  tables, exception arrays, annotation member arrays, proxy-call tables and
  other module-private constants are `private constant`;
- registration functions, reflection `__invoke`/`__construct` helpers,
  `<clinit>`, lambda trampolines and lambda metadata/singletons, the
  `<clinit>` state byte, and private instance/static methods of classes with
  no `NestHost`/`NestMembers` attributes are `internal`. Private constructors
  stay external because synthetic hooks can make a `ThreadGroup` in another
  module, and classes with nests keep private methods external for nestmates.

For `--reflection=app`, `prepareReflectionRegistry` now emits member and
annotation tables only for classes in the reflected set (`isReflected`),
expression classes, and annotation types (whose `@Retention` row decides
annotation visibility). Other classes still register their class modifiers
and nesting metadata, but carry no member tables and emit no reflection
helpers. Named platform classes from class literals, and JAXP providers that
`FactoryFinder` loads by name, are part of the reflected set so
`Class.newInstance()` and provider construction still find their
constructors.

On the same pinned PetClinic jar, default `-O0` with a fresh cache:

| Metric | First pass | Current `-O0` | Change |
|---|---:|---:|---:|
| File size | 813,317,040 B (775.6 MiB) | 805,162,352 B (767.9 MiB) | **-8,154,688 B (-1.0%)** |
| `__DATA_CONST,__const` | 53,090,144 B | 46,091,792 B | -6,998,352 B |
| `__TEXT,__cstring` | 66,384,267 B | 63,677,617 B | -2,706,650 B |
| `__TEXT,__text` | 447,445,124 B | 449,261,924 B | +1,816,800 B |
| `__LINKEDIT` | 7,159,808 B | 7,110,656 B | -49,152 B |
| Symbols (`nm`) | 222 | 222 | 0 |
| Clean build (stats total) | 203.5 s | 192.6 s | -10.9 s |

The full PetClinic gate passed at `-O0` (all HTTP surface checks, 0
diagnostics, 26,764 classes, 213,936 methods, 37,799 loaded), along with
`scripts/check-spring.sh` (`SPRING PASSED`, 245 ok), `check-fwprobe.sh`,
`check-serialization.sh`, `swift test` (162 tests) and the `-O0`/`-O2`
`fwprobe` comparison.

### `-O2` tradeoff on PetClinic

Fresh-cache builds of the same jar with the same release compiler and JDK
21.0.11, differing only in `-O0` versus `-O2`:

| Metric | `-O0` | `-O2` | Change |
|---|---:|---:|---:|
| File size | 805,162,352 B (767.9 MiB) | 533,669,920 B (508.9 MiB) | **-271,492,432 B (-33.7%)** |
| `__TEXT,__text` | 449,261,924 B | 187,882,228 B | -261,379,696 B (-58.2%) |
| `__TEXT,__cstring` | 63,677,617 B | 52,452,810 B | -11,224,807 B (-17.6%) |
| `__TEXT,__eh_frame` | 17,760,596 B | 21,311,744 B | +3,551,148 B |
| `__TEXT,__const` | 215,020,993 B | 215,183,473 B | +162,480 B |
| `__DATA_CONST,__const` | 46,091,792 B | 46,092,032 B | +240 B |
| `__LINKEDIT` | 7,110,656 B | 4,931,584 B | -2,179,072 B |
| Build stats total | 192.6 s | 271.0 s | +78.4 s (+40.7%) |
| Gate wall (build + HTTP checks) | 207.7 s | 281.7 s | +74.0 s (+35.6%) |
| Clang phase | 78.5 s | 163.5 s | +85.0 s (+108%) |
| Reachability phase | 62.1 s | 61.3 s | -0.8 s |
| Codegen phase | 31.0 s | 30.9 s | 0 s |

`-O2` passes the full PetClinic gate as well: all HTTP checks from `/` to
`/actuator/health` pass with the same 0-diagnostic image. It costs about
74–78 extra seconds per clean build (mostly Clang) and cuts a third of the
executable, almost all from `__text`. The `fwprobe` suite also matches
between `-O0` and `-O2`. Evidence is in
[`docs/audit/beta/evidence/27-binary-size-2026-12-27/`](audit/beta/evidence/27-binary-size-2026-12-27/).

### Why `__TEXT,__const` barely moved: a 213 MB resource blob

Before archive sharing, the launcher stored both the raw nested JARs and
their extracted entries. The resource payload occupied 213,020,096 bytes.
The previous symbol measurement includes an additional sentinel byte.

### Sharing nested archive bytes

The compiler now shares identical file contents without changing resource
names, roots or lookup order. It keeps each raw archive accessible. For
ordinary ZIP entries it checks the candidate payload against the bytes
returned by the regular loader. Stored entries can point directly into the
archive, and DEFLATE entries at the compressed stream. The runtime expands
those entries on first open and keeps the resulting buffers for the life of the
process. Memory use can grow as more files open. macOS has a library for that;
elsewhere the runtime brings its own code (`runtime/sb_inflate.h`), and the
compiler compares the size and the checksum of an entry in place of its bytes.
Unsupported layouts and failed comparisons fall back to separate storage.

On Linux x86-64 at `-O0` that takes PetClinic from 953,520,392 to
**815,587,592 bytes** and the program of `fixtures/boot` from 330,742,840 to
**297,618,488**. The latter starts as fast as before and uses 290 MB of memory
instead of 270, because it expands what it opens.

On macOS the PetClinic resource image fell to **73,283,208 bytes** (down 65.6%).
The following measurements use the same JAR and reflection flags as the
previous comparison. Startup measures one launch through the first complete
homepage response. Peak RSS covers that launch through shutdown.

| Build | Before | After | Reduction | Startup | Peak RSS |
|---|---:|---:|---:|---:|---:|
| `-O0` | 767.9 MiB | 633.9 MiB | 17.4% | 5.18 s | 506.9 MiB |
| `-O2` | 508.9 MiB | 375.0 MiB | 26.3% | 3.80 s | 368.7 MiB |

Both builds passed the PetClinic HTTP gate. See the
[measurements and reproduction steps](audit/beta/evidence/28-resource-image-2026-12-27/NOTES.md).

## Post-merge baseline and native unwind tables (2026-12-27)

A fresh baseline on the merged tree (with the runtime `StringBuilder.setLength`
API fix) measured 380.36 MiB at `-O2` and 668.99 MiB at `-O0` on the pinned
PetClinic jar: the merged main added 1,197 reachable methods and 5.57 MB of
optimized code, moving the previous 374.95 MiB figure up by 5.4 MiB.

The runtime kept its own frame records for stack traces then, and never unwinds
native frames (no C++ exceptions, `longjmp`, or `backtrace`). Generated
functions now carry LLVM's `nounwind` attribute and the C flags include
`-fno-unwind-tables -fno-asynchronous-unwind-tables`, so `__TEXT,__eh_frame`
and `__TEXT,__unwind_info` disappear from the linked image:

| PetClinic build | `2c5d712` before | `2c5d712` unwind | final (`df8e04d` + unwind) |
|---|---:|---:|---:|
| `-O0` bytes (MiB) | 701,488,368 (668.99) | 679,494,384 (648.02) | 686,247,936 (654.46) |
| `-O2` bytes (MiB) | 398,837,392 (380.36) | 373,689,616 (356.38) | 378,414,352 (360.88) |
| `-O2` `__unwind_info` + `__eh_frame` | 24,958,848 B | 0 | 0 |
| `-O2` build stats / gate wall | 288.08 s / 297.83 s | 287.00 s / 296.24 s | 289.68 s / 298.79 s |
| `-O2` startup / peak RSS | 3.063 s / 373.9 MiB | 3.069 s / 374.0 MiB | 3.018 s / 376.2 MiB |

The unwind change alone saves 20.97 MiB at `-O0` and 23.98 MiB at `-O2`.
Upstream merged the `string-literals` PR (`df8e04d`) while this audit ran; the
final tree was rebased onto it and re-verified, adding 4.5 MiB of text/literal
state, still leaving the optimized binary 14.1 MiB below the previous
374.95 MiB figure.

The final tree passed the full PetClinic HTTP gate at both levels, the complete
Swift suite and all `scripts/ci.sh` gates, and the new `scripts/check-api.sh`
gate passed all nine groups. Details, raw section sizes, GC/startup profiling
and the upstream branch review are in
[`docs/audit/beta/evidence/29-post-merge-audit-2026-12-27/`](audit/beta/evidence/29-post-merge-audit-2026-12-27/NOTES.md).

## Direct calls and shared exits (2026-12-28)

Code that nearly every method had, at the place of each call or check, now
stands once:

- **Direct calls.** The compiler knows the whole program. `invokevirtual` of a
  method that no compiled class below the type of its receiver overrides calls
  it without the table. Classes of which the runtime makes objects keep the
  table lookup, because those objects have none.
- **One function per interface method.** A call through an interface has to ask
  first whether the object is a dynamic proxy or one of the runtime. That test,
  about 40 instructions, was at every call. Now the module of the interface has
  one function for each method that does it and jumps on (`sb_vc_…`).
- **Shared exits.** A method leaves with an exception through one block, and
  places with the same handlers share one search for the handler.
- **Null checks only where a null can be.** `this`, new objects, literals and
  values that the same block already checked need none.

Linux x86-64, `7eee8e5` before and after. PetClinic's pages were the same.

| Program | Before | After | Change |
|---|---:|---:|---:|
| PetClinic `-O0` | 953,520,392 B | 774,078,728 B | **-18.8%** |
| PetClinic `-O0`, `.text` | 535,339,522 B | 369,197,970 B | -31.0% |
| PetClinic `-O0`, LLVM IR | 5,037 MB | 3,608 MB | -28.4% |
| Spring Boot program of `fixtures/boot`, `-O0` | 330,742,840 B | 259,611,704 B | **-21.5%** |
| The same at `-O2` | 207,772,192 B | 194,742,816 B | **-6.3%** |
| A clean build of it, `-O0` | 195 s | 180 s | |

A program of the benchmark that calls through an interface takes 253 ms instead
of 302 at `-O0` and 107 instead of 145 at `-O2`. Calls as such cost as much as
before, because each still writes its record for stack traces.

Functions of the generated code now have sections of their own, so the linker of
Linux leaves out those that nothing refers to, as the one of macOS does. That is
1 MB of the Spring Boot program.

## Stack traces from tables (2026-12-28)

A compiled method used to call the runtime when it started, before each call
that can throw, and when it returned, so that the runtime knew the class, the
method and the line of everything on the stack. That was a sixth of the code
and most of the time of a call.

Now it keeps nothing. As in Go, a trace is the return addresses on the stack,
and tables say which method and line each of them stands for:

- Each call names its line as debug information, in the mode that makes Clang
  write a line table and nothing else (`DebugDirectivesOnly`).
- After Clang, the driver turns the DWARF line table of each object into two or
  three bytes for each change of line, in the section `sb_lines` for which the
  module left room (`LineTableFiller`). The object cache keeps the result.
- `sb_methods` has the address of each method and of its name, as distances, so
  the loader has nothing to do for them. The runtime searches it when something
  asks for a trace.
- All code keeps frame pointers. `-O2` doesn't merge calls or turn a call at
  the end into a jump, and Clang doesn't inline methods that call something:
  the tables have no place for a method inside another.
- A method that calls something compares its frame with one thread-local limit.
  That finds a full stack, and a collection stops the threads with it.

Linux x86-64, with direct calls and without and with the tables. PetClinic's
pages were the same.

| Program | Records | Tables | Change |
|---|---:|---:|---:|
| PetClinic `-O0` | 774,078,728 B | 687,539,048 B | **-11.2%** |
| PetClinic `-O0`, `.text` | 369,197,970 B | 272,380,482 B | -26.2% |
| Spring Boot program of `fixtures/boot`, `-O0` | 259,611,704 B | 227,223,392 B | **-12.5%** |
| The same at `-O2` | 194,742,816 B | 181,716,296 B | **-6.7%** |

A clean build takes about as long as with the records, 125 to 157 s in both cases
for the Spring Boot program. A build after a change in one class compiles the
same four files as before.

The tables of PetClinic take 6.5 MB, without the names. A benchmark, in
milliseconds:

| | `-O0` records | `-O0` tables | `-O2` records | `-O2` tables |
|---|---:|---:|---:|---:|
| Recursive Fibonacci | 89 | 20 | 39 | 17 |
| Calls through an interface | 220 | 35 | 91 | 12 |
| Lists | 106 | 33 | 58 | 13 |
| Maps | 86 | 38 | 41 | 13 |
| Text | 50 | 40 | 21 | 11 |

An exception takes longer to make, because it has to follow the stack: 0.9
instead of 0.6 microseconds 10 calls deep, and 3.2 instead of 2.8 when 50 deep.

## One function that calls by reflection (2026-12-28)

Each reflected class had a function that called any of its methods for
`Method.invoke`, and one for its constructors: a `switch` with the checks, the
conversions and the call for every method. Those were a third of the code of a
Spring Boot program.

A compiled method takes each value as an integer or an address, also a `float`.
So one function of the runtime can call all of them
(`runtime/sb_reflect_call.h`). It reads the types from the descriptor. The table
of a class only says where each method is: its code, or its place in the table
of the class. The program keeps the same members as before.

Linux x86-64, both with the tables for traces:

| Program | Before | After | Change |
|---|---:|---:|---:|
| PetClinic `-O0` | 704,164,152 B | 597,262,648 B | **-15.2%** |
| Spring Boot program of `fixtures/boot`, `-O0` | 233,441,776 B | 198,953,456 B | **-14.8%** |
| The same, LLVM IR | 1,336 MB | 1,002 MB | -25.0% |

A call by reflection takes about as long as before at `-O2`, 40 to 240
nanoseconds. At `-O0`, where the runtime isn't optimized either, it takes 20 to
100 nanoseconds more.

## Measured and left out (2026-12-28)

- **Merging identical functions when linking.** `--icf=all` of lld makes the
  Spring Boot program 1.6 MB smaller, of 228. A stack trace would then name one
  of the merged methods for all of them.
- **Inlining small methods of other classes.** Getters and the like are 32,000
  of the 256,000 direct calls of the Spring Boot program. Inlining them is about
  1% of its size at `-O0`. Compiling a small benchmark as one module at `-O2`
  made it 6% smaller and between 0 and 20% faster. The object of a class would
  then depend on the bodies of methods of others, so one changed class compiles
  more of them again.

## Remaining opportunities

- General cross-module methods, class metadata, static fields and guards still
  use global linkage because another module can name them; only the symbols
  shown above were internalized. Whole-program internalization would need a
  cross-module reference pass and cache invalidation for reverse dependencies.
- Per-module Clang compilation prevents cross-module dead-code elimination
  and constant deduplication; reflection strings repeated across classes are
  emitted per module.
- A 400-module stratified sample of a retained pre-merge PetClinic IR tree
  showed `-O1`, `-Os` and `-Oz` produce the same object size as `-O2` on
  generated IR (11.38/11.38/11.35/11.35 MiB), so lowering the optimization
  level selectively does not reduce size. The remaining 361 MiB leaves
  `__text` (198 MB), the resource image (75 MB in `__TEXT,__const`),
  `__cstring` (52 MB) and `__DATA_CONST,__const` (46 MB, about 56% reflection
  tables and 34% vtables).
  Reflection-table compaction, inherited-vtable sharing, and merging IR
  modules per Clang batch (to remove per-module `cc1` startup and enable
  cross-module DCE) are the next measured opportunities.
