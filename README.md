# Spacebound


<p align="center"><img width="200" src="https://github.com/alex-cova/spacebound/blob/main/Spacebound-Mission-Patch.png" alt="description" /></p>

> Turn your JAR into a space bound rocket ship

Ahead-of-time compiler from JVM bytecode to native executables, written in Swift 6 with LLVM as the backend.

Spacebound takes a JAR (or a directory of `.class` files), verifies and compiles the reachable bytecode to LLVM IR, and links it with a small C runtime into a self-contained native binary — no JVM at run time.

```sh
swift build -c release
.build/release/spacebound build app.jar -o app
./app
```

## Features

- **Whole-program AOT compilation** — reachability from `Main-Class` (or `--main-class`), dataflow verification, LLVM IR codegen, objects from LLVM in process, Clang link.
- **Objects and dispatch** — allocation, fields, constructors, virtual dispatch via per-class vtables, `instanceof`/`checkcast` (including interfaces).
- **Strings** — `String` (UTF-16 semantics over UTF-8 storage), `invokedynamic` concatenation, `StringBuilder`, `String.format`, `formatted` and `StringBuffer` (limits in [docs/spring.md](docs/spring.md)).
- **Arrays** — single- and reference-type arrays with bounds, null, and store checks.
- **Exceptions** — `try`/`catch`/`finally`, `throw`, implicit throws (`NullPointerException`, `ArithmeticException`, …) with JVM-accurate messages and stack traces.
- **Garbage collection** — stop-the-world mark-sweep, cycles included, weak/phantom references, `java.lang.ref.Cleaner` and `finalize()` overrides; `SPACEBOUND_MAX_HEAP` bounds the heap and raises a catchable `OutOfMemoryError: Java heap space` when a full collection cannot satisfy an allocation; see [`docs/garbage-collection.md`](docs/garbage-collection.md).
- **Precompiled libraries** — `spacebound lib` produces a static archive plus metadata (`.sbmeta`) for the current runtime ABI (27; `spacebound version` prints the live value); apps link against it without recompiling it. Libraries chain.
- **Swift packages** — `spacebound swift` compiles Java libraries for Swift apps: Java classes are Swift classes, exceptions are Swift errors, functional interfaces take Swift closures, interfaces and concrete classes can be implemented in Swift, generic signatures become Swift generics, waiting methods have `async` counterparts, and packages can be universal macOS XCFrameworks or iOS XCFrameworks ([docs/swift.md](docs/swift.md)).
- **Fast rebuilds** — objects and parsed summaries are cached by default; body edits append small `.delta` files for the reachability and format-collection caches instead of rewriting their multi-megabyte base files (compacting at 1 MiB); a build with nothing to do stops at once; code generation and LLVM run in parallel within one worker budget (`-j`). Executables are linked without exporting private symbols, generated local tables use internal linkage, and native unwind tables are omitted, taking the PetClinic binary from 958 MiB to 654 MiB at `-O0` or 361 MiB at `-O2` ([`docs/binary-size.md`](docs/binary-size.md)).
- **On-demand OpenJDK bytecode** — compile any reachable `java.base` class from a pinned JDK with the same pipeline (withheld packages listed in `Sources/Driver/OpenJDK.swift`), plus on-demand modules such as `java.logging`, `java.sql` and `java.management`.
- **Precise diagnostics** — unsupported bytecode fails the build naming the exact class, method, and offset instead of miscompiling.

## Requirements

- macOS 26+ on arm64 with Swift 6.0+ (the release CI platform), or Linux arm64 (x86_64 also builds, and is not in the Beta) with Swift 6.2+ and Clang for `spacebound swift` packages (Swift 6.0+ builds the compiler; see [`docs/portability.md`](docs/portability.md) and `.github/workflows/linux.yml`); macOS x86_64 cross-builds and runs under Rosetta.
- LLVM 22 to build the compiler, not to run it: `brew install llvm@22 zstd` on macOS, `llvm-22-dev`, `libzstd-dev` and `zlib1g-dev` from [apt.llvm.org](https://apt.llvm.org) on Linux (`scripts/linux/install-llvm.sh`), or any other LLVM 22 in `SPACEBOUND_LLVM_PREFIX`. It is linked statically and compiles the Java code in the compiler's own process
- Clang on `PATH` (or pass `--clang <path>`), which compiles the C runtime and links
- Programs built on macOS run on macOS 26 and later, whichever macOS builds them; set `MACOSX_DEPLOYMENT_TARGET` for another minimum
- JDK 21 through 27 (`javac`/`java`) for the fixture parity scripts and default `spacebound build`. Other major versions are rejected with a clear error; pass `--jdk <JDK 21-27>`, or `--no-default-jdk` to build without the default JDK classes. Classes are read from the JDK's runtime image (`lib/modules`), so a JDK without `jmods` (JEP 493, such as Eclipse Temurin 24+) works too; `--platform-source jimage|jmod` picks one source. See [`docs/jimage/`](docs/jimage/JIMAGE_ARCHITECTURE.md) and [JDK licensing and recommended builds](#jdk-licensing-and-recommended-builds)
- Python 3 for some check scripts

## JDK licensing and recommended builds

Spacebound compiles reachable JDK classes from the JDK you build with into the output executable. The output therefore contains code derived from that JDK, not only your application. What you may do with that output depends on the license of the JDK used as the build input.

**Use an OpenJDK distribution.** Suggested builds that work with `--jdk`:

- [Amazon Corretto](https://aws.amazon.com/corretto/) 21, 25, 26, or 27
- [Azul Zulu](https://www.azul.com/downloads/) 21 or 25
- [BellSoft Liberica JDK](https://bell-sw.com/pages/downloads/) (full JDK, not Lite)
- [Oracle OpenJDK builds](https://jdk.java.net/) from jdk.java.net (GPLv2+CE)
- [Eclipse Temurin](https://adoptium.net/temurin/releases/) 21 or newer (24+ ships no `jmods`, which is fine)

Any of them can be built against: the classes come from `lib/modules`, or from `jmods/`.

- **OpenJDK builds are licensed under GPLv2 + Classpath Exception.** Building locally is fine, but if you distribute a generated binary, the JDK-derived portions remain GPLv2+CE: include the license and notices, make the corresponding OpenJDK source available, and mark changes. The Classpath Exception helps link your independent application code, but it does not relicense the compiled JDK classes under MIT or your own license.
- **Avoid Oracle JDK for builds you distribute.** Oracle JDK is licensed under the Oracle No-Fee Terms and Conditions (NFTC) or the OTN license, not GPLv2+CE. Those terms cover unmodified use and unmodified redistribution and do not clearly grant compiling Oracle JDK classes into a native binary and redistributing that output. OTN releases generally do not permit redistribution at all.
- **`--no-default-jdk`** builds without the default JDK slice where the application allows it, reducing what is compiled in from the JDK.

Internal packages such as `sun.*`, `com.sun.*`, and `jdk.*` are unsupported JDK internals, not a separate Oracle-protected codebase. Spacebound deliberately compiles the JDK's own implementations of classes such as `sun.security.ssl.*` from the JDK; they may change between JDK releases, so build against a test-covered JDK version.

This is a licensing summary, not legal advice; consult counsel before distributing production binaries.

## Install

```sh
# Build from this checkout (the binary stays in the repo)
swift build -c release
```

The binary is at `.build/release/spacebound`.

Homebrew builds its LLVM for the macOS of the machine that installs it, so a compiler linked with it may not run on an older one (the linker warns about this). For a binary that others are to run, build LLVM for macOS 26 first:

```sh
scripts/build-llvm.sh ~/llvm-22-macos26
SPACEBOUND_LLVM_PREFIX=~/llvm-22-macos26 swift build -c release
```

The compiler includes LLVM; ship [`THIRD-PARTY-NOTICES.md`](THIRD-PARTY-NOTICES.md) with it.

Check your toolchain with:

```sh
.build/release/spacebound version
```

## Quick start

Compile a “hello world” jar (or a directory of classes) to a native binary:

```sh
# Build the compiler
swift build -c release
SPACEBOUND=.build/release/spacebound

# Compile: Main-Class comes from the jar manifest,
# or pass --main-class com.example.Main
# (--no-default-jdk is the Beta path; default builds read the JDK's classes)
$SPACEBOUND build --no-default-jdk hello.jar -o hello

# Run natively — no JVM
./hello
```

`main` receives the command-line arguments as a `String[]`, and `System.out.println` (all overloads) works out of the box.

## Usage

Exit statuses: `0` success, `1` compile error, `2` usage error.

### `spacebound build` — compile to an executable

```sh
spacebound build [options] <input.jar | classes-dir>...
```

| Option | Description |
|---|---|
| `-o, --output` | Output executable path (default `a.out`) |
| `--main-class` | Entry point class (default: manifest `Main-Class`) |
| `--lib <foo.sbmeta>` | Link a precompiled library (repeatable) |
| `--pack <name\|path>` | Use a cached dependency pack (repeatable; matching input classes are shadowed while their jars still provide resources) |
| `--cache-dir <dir>` | Compilation cache directory (see [Build cache](#build-cache)) |
| `--no-cache` | Compile everything again, and keep nothing |
| `-j, --jobs <n>` | Max parallel codegen/LLVM workers (default: CPU count; capped at 2× processors) |
| `--jdk <JAVA_HOME>` | Pinned OpenJDK for `--admit` and the default JDK slice |
| `--admit <class>` | Extra `java.base` class to compile (repeatable) |
| `--no-default-jdk` | Don't admit the built-in JDK slice |
| `--inventory full\|fail-fast` | Diagnostic sweep mode (default `full`) |
| `--stats-json <file>` | Write build stats (phase timings, classes loaded/parsed) |
| `-O0`, `-O2` (`--opt-level 0\|2`) | LLVM optimization level for generated code and Clang's for the launcher (default `-O0`, or `-O2` with `--release`; an explicit `-O` always wins). The C runtime is always built at `-O2` |
| `--dev` | Development profile: native executable with heap-allocated objects and no whole-program stack-allocation pass (fast iterative rebuilds; `-O0` unless `-O` overrides) |
| `--release` | Release profile: optimized native executable for deployment (`-O2` unless `-O` overrides) |
| `--coverage` | The program adds the name of each method it runs to the file that `SPACEBOUND_COVERAGE` names |
| `--clang <path>` | Clang that compiles the C runtime and links |
| `--why <class.method>` | Print the calls that bring a method, such as `java.util.HashMap.put`, or a whole class into the program (repeatable) |
| `-v, --verbose` | Verbose progress, and for each method that cannot be compiled, the calls that lead to it |

#### Build cache

Builds keep their objects in `~/Library/Caches/spacebound`, or in `SPACEBOUND_CACHE_DIR` if that is set. All programs share it. After a change, only the classes whose generated code is new are compiled again. If no class changed since some earlier build, only the resources or `-o`, the build does not generate code at all. If the inputs, options, compiler, Clang and JDK are those of the last build to the same `-o`, the build ends without reading a class. `--stats-json` then has `"up_to_date": true`.

When a build finds more than 5 GB there, it removes the objects that were not used for the longest time. Each object is stored read-only with the SHA-256 of its bytes, and a build checks that digest on every object it takes from the cache; one that changed after it was stored is removed, compiled again, and reported as a warning. `spacebound cache` (or `spacebound cache describe`) shows the cache path, how it was chosen, whether it is usable, and the files and bytes in `objects`, `links`, `builds`, `module-index`, `reachability`, `packs`, and `layout`; add `--json` for a machine-readable report. `spacebound cache describe` does not create the directory.

`spacebound cache clean` removes all of them (`--dry-run` shows what would go, `--json` prints the result). `spacebound clean` remains as an alias. A cache directory is marked by a `CACHEDIR.TAG` file ([cache directory tag](https://bford.info/cachedir/), which backup tools also skip), which builds add to a new or empty directory and to a cache made before the marker existed. Cleaning and pruning remove nothing from a directory without the marker that also holds other files, so a `--cache-dir` that names a project directory by mistake loses nothing; `cache clean --force` cleans such a directory anyway. Explicit precompiled libraries written by `spacebound lib` (`.a` and `.sbmeta`) are outputs, not cache entries; cached dependency packs under `<cache>/packs/` are compiler cache entries and are cleaned with the rest.

With `--spring-classes`, a build that is up to date does not run Spring on the JVM either. If the program's static initializers read something other than the inputs, use `--no-cache` after that changes.

#### Optimized builds

```sh
spacebound build -O2 app.jar -o app
```

`-O2` compiles the generated modules with LLVM's `-O2` pipeline and the launcher with Clang's `-O2`. The default stays `-O0`. The C runtime, which holds the collector, is built at `-O2` with every level and profile: it is compiled once for each runtime in a cache, and at `-O0` it ran about 3 times slower. It is additionally built with `-fno-strict-aliasing -fwrapv -ffp-contract=off`, because it reads heap objects through several struct types and must keep Java's integer wrapping and floating-point rounding. Both levels can share a cache: the level is part of the cache key and the link stamp.

`spacebound lib` takes the same option. A library keeps the level it was built with, whatever level the app uses, and the two can be mixed. The level is reported as `opt_level` in `--stats-json`.

#### Development and release profiles

```sh
spacebound build --dev app.jar -o app       # iterative native development
spacebound build --release app.jar -o app   # optimized deployment binary
spacebound build --dev -O2 app.jar -o app   # profile plus explicit level
```

Both flags produce the same kind of verified, self-contained native executable as the default build: there is no JVM, interpreter, or skipped verification at run time. `--dev` skips the optional whole-program stack-allocation pass, so objects that would live in a method frame are allocated on the heap by the existing runtime. Java semantics, exceptions, class initialization, dispatch, reflection, GC, safepoints, line traces and the verifier stay intact. It only changes code generation when that pass would have placed an object or created a caller-result method variant; when it places nothing the generated IR is unchanged. `--release` selects `-O2` and keeps the stack-allocation pass.

Precedence: `--dev` and `--release` cannot be combined (a usage error, exit status 2). Without either flag the default profile is unchanged: `-O0` with stack allocation. An explicit `-O0` or `-O2` overrides a profile's default level, so `--release -O0` is the release profile at `-O0` and `--dev -O2` is the development profile at `-O2`. The selected profile is reported as `profile` (`default`, `dev` or `release`) and the level as `opt_level` in `--stats-json`; both are part of the build fingerprint, module-index context, object cache key for LLVM modules and link stamp, so cached artifacts from different profiles are never mixed. The C runtime and launcher objects stay shared between profiles when their inputs and optimization flags match.

`--dev` does not make an unchanged or edited build magically incremental: existing module-index, object and link caches reuse unchanged modules and dependency objects, and persistent reachability scan summaries (`.bin`/`.fmt` under `<cache>/reachability`) replay unchanged methods across body edits. `--verify-reachability` (or `SPACEBOUND_VERIFY_REACHABILITY=1`) compares incremental reachability against a fresh analysis and fails if they differ. `--stats-json` reports `modules_reused`, `modules_regenerated`, `changed_modules`, `objects_compiled`, `module_miss_reasons`, `stack_objects_placed`, `stack_objects_methods`, `input_bytes`, `resources_bytes`, `output_bytes`, `peak_rss_bytes`, `cache_layers` (`build_record`, `module_index`, `object`, `link`), and backend worker stats (`clang_pipeline_enabled`, `clang_ir_batches`, `clang_ir_modules`, `clang_ir_batch_max_modules`, `clang_ir_batch_max_bytes`, `clang_processes`, `clang_compile_sum_seconds`, `clang_line_table_sum_seconds`, `clang_cache_store_sum_seconds`, `pipeline_overlap_seconds`, `backend_span_seconds`) alongside phase timings (`fingerprint_before`, `load`, `reachability`, `analyze`, `layout`, `stack_objects`, `module_index`, `module_generation`, `codegen`, `resources_and_launcher`, `clang`, `clang_support_sum`, `clang_modules_sum`, `pipeline_overlap`, `link`, `fingerprint_after`, `total`). Clang batch size/bytes and pipeline mode can be tuned with `SPACEBOUND_CLANG_BATCH_MODULES`, `SPACEBOUND_CLANG_BATCH_BYTES` and `SPACEBOUND_CLANG_PIPELINE=1|0`. See [docs/development-compilation.md](docs/development-compilation.md) for the measured profile comparison, cache behavior and remaining work.

Exit status is 0 on success, 2 for command-line/validation errors (including bad output, stats or option paths), 1 for a failed build or I/O/environment error, and 128+N when interrupted by signal N. A failed build or link leaves the previous executable at `-o` untouched; a successful build publishes the new binary with an atomic rename only after linking completes; temporary files are removed on failures and interrupts. Input-keyed cached objects carry a stored SHA-256 and are atomically published; a missing, empty or corrupt entry is a miss and is rebuilt. Object files are verified before use.

### `spacebound watch` — rebuild and restart during development

```sh
spacebound watch --dev --main-class com.example.App -o app classes/ -- --port 8080
spacebound watch --dev --no-run classes/             # rebuild only
spacebound watch --dev --restart classes/            # opt-in restart after each success
```

`watch` accepts the normal `build` options before the positional inputs, then
any program arguments after `--`. The first successful build starts the native
executable by default (`--no-run` turns that off; `--once` builds once and, if
running, waits for the program to exit). File changes are polled recursively
and debounced (`--debounce-ms`, default 150 ms; `--poll-ms`, default 100 ms), so
a burst of writes causes one rebuild. The output executable, `--stats-json` and
cache directory are ignored even when they live inside a watched directory.

A failed rebuild prints its diagnostics, leaves the previous executable intact
because publication is atomic, and keeps the previous process running. After a
later successful rebuild, the running program is left alone by default; pass
`--restart` to stop it and start the new executable (SIGTERM with a short
grace period before SIGKILL). `SIGINT`/`SIGTERM` stop both the watcher and its
child. New files and deleted files under input directories are watched too;
explicit `--lib` metadata paths are watched as well.

### `spacebound lib` — precompile a library

```sh
spacebound lib --name foo classes/            # compile everything
spacebound lib --name foo --lib base.sbmeta classes/
spacebound lib --name foo --jdk "$JAVA_HOME" --admit java/util/ArrayList --root 'java/util/ArrayList.size()I' classes/
spacebound build --lib foo.sbmeta app.jar -o app
```

With `--admit` or `--default-jdk`, `--jdk` (or `JAVA_HOME`/`java` for `--default-jdk`) and at least one `--root owner.name(descriptor)` are required; the archive then contains only the reachable closure. JAR inputs additionally require `--root` so lazy indexing doesn't load the whole archive. `--reflection=minimal|app|inferred|full` (the last two are experimental and need `--experimental-reflection`), `--missing-classes=error|runtime`, `--spring-classes`, `--pack`, `--include-class` and `--default-jdk` mirror the build rules where they apply to a library. JDK admission reads any default on-demand JMOD module and Spacebound's runtime overlay, not only `java.base`; rooted `lib` compilation uses the same persistent backend workers, adaptive Clang batches and optional codegen/Clang pipeline, and writes archives in argument-size-safe chunks.

Each `.sbmeta` is validated before use: target triple and runtime ABI (currently **27**) must match, the `.a` must hash to the recorded SHA-256, vtable slot indexes must agree, and a class may come from only one library. Libraries built for earlier ABI versions must be rebuilt. Builds with `--lib` no longer disable default JDK admission, the module index or the reachability cache: library metadata is part of those cache identities, and default-JDK classes already supplied by a library are skipped rather than duplicated.

A package-private method of a library keeps one place for its name and types, so a method of the same signature in another package overrides it, which the JVM does not do.

### `spacebound pack` — dependency packs and cross-project reuse

```sh
# Precompile merge-selected dependency + JDK roots from a project probe.
spacebound pack create --name shop-deps --cache-dir /shared/cache \
  --from-project app-a/classes --main-class a.Main --reflection=app \
  --missing-classes=runtime deps/*.jar

spacebound pack list --cache-dir /shared/cache
spacebound pack show shop-deps --cache-dir /shared/cache
spacebound pack path shop-deps --cache-dir /shared/cache

# Project B uses the same pack from its own build cache. Non-class resources
# come from the pack's resources.zip; add deps/*.jar only for .class resources.
spacebound build --pack /shared/cache/packs/shop-deps/<key> \
  --cache-dir b-cache --main-class b.Main -o b app-b/classes
```

A pack is a content-addressed cache entry under `<cache>/packs/<name>/<key>/` containing a `pack.json` manifest, one or more `.sbmeta` + `.a` libraries, and `resources.zip` with the non-class resources of its dependency inputs (and of any upstream packs). Its key covers input digests, probe project inputs, options, toolchain/compiler, JDK identity and upstream libraries/packs; creating the same pack again reuses it (`pack create` prints `reused`). The resource archive is validated by manifest SHA-256 before use. `--from-project` runs the normal build reachability (including `--reflection=...`, `--spring-classes` and `--missing-classes=runtime`), takes every reached dependency/JDK method as an exact root, and compiles them into a `.sbmeta` archive with full method declarations, reflection metadata, compact shared vtable numbers, JDK data files and runtime feature flags (generic reflection, charsets, resources, proxies). For a plain JDK or library pack, pass `--root` and `--admit` (and optionally `--jdk`, `--no-default-jdk`, `--default-jdk`) instead of `--from-project`.

`--pack` accepts a pack name (resolved in the build cache) or a pack directory path. Classes supplied by the pack shadow identical classes in input jars, so the jars can stay on the command line when the program reads `.class` resource bytes; ordinary property, service and metadata resources come from the pack itself. Plain `--lib` keeps rejecting a class present in both. A probe-derived pack is a representative closure: a project that reaches a dependency method the probe did not reach needs that method added to the pack's roots or the pack recreated from a broader project. See [docs/development-compilation.md](docs/development-compilation.md#dependency-packs-phase-4) for the workflow, Spring Boot evidence and benchmark.

### `spacebound swift` — a Java library for a Swift app

```sh
spacebound swift --name TextTools --export com.example.Text --export com.example.Index text.jar
```

This makes the Swift package `TextTools`. An app that depends on it has `Text` and `Index` in Swift, with their constructors, methods and fields, and the other classes of the library that these use: `try Text.slug("Crème Brûlée!")`, `try Index().add("Pets", "A dog is a pet").find("dog")`. `--export` can also name a single method, and can be repeated. `--lib` builds against precompiled `.sbmeta` archives. `--universal` produces an XCFramework with arm64 and x86_64 macOS slices, `--ios` adds device and simulator slices, and `--target` selects explicit slices. Swift closures implement functional interfaces, generated delegate protocols implement interfaces, generic classes/methods keep their type parameters, and waiting methods get `async throws` overloads. `-o` puts the package elsewhere. See [docs/swift.md](docs/swift.md) for the types, threads and limits, and `examples/swift` for a whole app.

### Other commands

| Command | Description |
|---|---|
| `spacebound watch [build options] [inputs] [-- args]` | Rebuild on input changes, run the result, optionally `--restart`; debounced and keeps the previous process across build errors |
| `spacebound pack create\|list\|show\|path\|clean` | Create, inspect, locate or remove cached dependency packs |
| `spacebound jdk-inventory --jdk <JAVA_HOME>` | Inventory classes/methods in a pinned OpenJDK's JMODs (`--probe` codegens concrete methods to find the first blocker) |
| `spacebound cache [describe]` | Show the compilation cache: path, source, usability, and per-category file/byte counts (`--json` for JSON; `--cache-dir` to inspect another cache) |
| `spacebound cache clean` | Remove cached compilation artifacts (`--dry-run` previews, `--json` prints the result, `--cache-dir` selects another cache) |
| `spacebound clean` | Alias for `spacebound cache clean`, kept for compatibility |
| `spacebound dump <file.jar\|dir\|class>` | Dump class-file contents (small `javap` equivalent) |
| `spacebound version` | Print Spacebound, runtime ABI, Swift, Clang, and target triple versions |

## How it works

```
JAR / .class files
  → class-file parsing (Sources/ClassFile)
  → reachability + dataflow verification (Sources/Analysis)
  → LLVM IR codegen, one module per class (Sources/Codegen)
  → LLVM objects in process (Sources/CLLVMBridge) + Clang link with the C runtime (runtime/), parallel and cached
  → native executable
```

- **Name mangling** — every Java entity maps to one flat LLVM symbol: `sb_<class>_<member>_<descriptor>`, with `_` → `_u`, `/` → `_s`, `$` → `_d`, `<` → `_l`, `>` → `_g`, `(` → `_p`, `)` → `_q`, `[` → `_a`, `;` → `_e` (other non-alphanumerics become `_x<hex>`). The encoding is injective, so symbols never collide. Example: `Calc.add(II)I` → `sb_Calc_add__pII_qI`.
- **Runtime** — allocation, strings, arrays, exceptions, and traces live in [`runtime/`](runtime/) (`spacebound_runtime.c/.h`). JDK methods that are VM or platform operations (I/O, `arraycopy`, bit casts, …) are intrinsics backed by this runtime rather than compiled bytecode.
- **JDK interop** — a default build compiles any reachable `java.base` class (and the on-demand module packages listed in `Sources/Driver/OpenJDK.swift`) from a pinned OpenJDK; withheld packages are listed there with reasons. Pass `--no-default-jdk` to disable or `--admit` to add more. A class that no input provides is a build error; `--missing-classes=runtime` compiles it to the `NoClassDefFoundError` the JVM throws, for optional dependencies that are left out. `--spring-classes` runs a part of Spring on the JVM during the build, for `@Configuration` classes, aspects, scoped proxies and `@Lazy`; see [docs/spring.md](docs/spring.md#configuration-classes).

## Supported subset

Working today: `int`/`long`/`float`/`double` arithmetic (wrapping, `/ by zero` → `ArithmeticException`), locals, branches, loops, `tableswitch`/`lookupswitch`, cross-class static calls, static fields with lazy `<clinit>` guards, objects, strings, arrays, exceptions, lambdas via `LambdaMetafactory.metafactory`, `multianewarray`, and `typeSwitch` lowering. Threads (`start`/`join`, TLS identity, worker-throw containment, interruption, `wait`/`notify`), `synchronized` blocks and methods over reentrant runtime monitors, locks, executors/futures, atomics and concurrent collections, records (including record patterns in `switch`), sealed classes, thread-safe `String.intern`, loopback TCP (`ServerSocket`/`Socket`), weak/soft/phantom references, and JVM-compatible field/array layout for `Unsafe`/`VarHandle` also work. Full `java.base` classes load on demand when reachable; see the v12 freeze baseline ([`docs/beta-subset-v12.md`](docs/beta-subset-v12.md), whose top note lists post-freeze changes), [`docs/known-gaps.md`](docs/known-gaps.md), and evidence under [`docs/audit/beta/`](docs/audit/beta/). Unreachable objects are freed by a [garbage collector](docs/garbage-collection.md).

Box constructors, `Character.getName`/`codePointOf` and the `Constable`/`ConstantDesc` box methods are implemented in the runtime; class loaders answer assertion-status and package queries without a security manager, and the boot module layer exposes its empty parent layer. `Runtime.exec` and `ProcessBuilder.start` start programs, `System.setIn`, `setOut` and `setErr` put other streams in place of the first ones; `InetAddress.isReachable` uses an unprivileged ICMP echo.

What is supported, experimental, unsupported and untested is in [`docs/compatibility.md`](docs/compatibility.md).

For a program on top of a framework, `--reflection=app` compiles every member of the input that holds the main class, and elsewhere only what the program reaches and the constructors and setters of classes that it names. Members the image has no metadata for (the classes declared in a class, method handles, …) abort at run time naming the method.

`--reflection=full`, which compiles every class of the inputs, and `--reflection=inferred` are experimental: they need
`--experimental-reflection`, and [can answer other than the JVM](docs/compatibility.md#experimental).

`java.util.stream` is the JDK's own, compiled on demand like the rest of `java.util`, so all of its operations and collectors work. So is `java.time`, with the names of months, days and time zones in all languages of the JDK; see [docs/spring.md](docs/spring.md).

JDK XML baseline: the JDK's own DOM, SAX, XPath, StAX and identity Transformer classes, W3C XML Schema validation and custom `SchemaFactory` providers are compiled on demand (see `scripts/check-xml.sh`); DTD validation, catalogs and non-English XML message bundles are not verified. `ObjectInputStream`/`ObjectOutputStream` round-trip serializable objects in a Spacebound-specific wire format (not JVM- or Java-serialization-compatible; see `scripts/check-serialization.sh`): values, collections, field-by-field hierarchy data, custom `writeObject`/`readObject`/`writeReplace`/`readResolve`, `Externalizable`, records through their canonical constructor, `serialPersistentFields`, shared references/cycles, `reset`, `readLine`, protocol version 2, primitive stream methods and the basic `ObjectStreamClass` descriptor surface. `BigDecimal`, `BigInteger`, `LocalDate`, `List/Set/Map.of`, `EnumMap`, `PriorityQueue`, exceptions and records match the JVM at the object level; `TreeSet`/`TreeMap` with a serializable comparator preserve their order and comparator across a round-trip, and a non-serializable comparator throws `NotSerializableException` naming its class. Out of scope (each fails the build or traps at run time naming the call): runtime class definition from bytes (`defineClass`), `LambdaMetafactory.altMetafactory`, `ObjectStreamClass.getSerialVersionUID`/`toString`, and withheld or unloaded JDK classes. `Proxy.getProxyClass` now returns the shared proxy class for an interface list, and a program-supplied `InetAddressResolverProvider` is honored through `META-INF/services`; see [`docs/spring.md`](docs/spring.md) for the exact limits.

## Project layout

```
Sources/
  spacebound/  CLI (ArgumentParser): build, swift, lib, pack, jdk-inventory, clean, dump, version
  ClassFile/   class-file parser, constant pool, disassembler, JMOD reader
  Analysis/    reachability, dataflow verification, hierarchy, diagnostics
  Codegen/     LLVM IR emission, object layout, vtables, name mangling
  Driver/      build orchestration, LLVM and Clang backend, cache, parallelism
  Library/     .sbmeta archive format
  Cache/       compilation cache, object cache, SHA-256
runtime/       C runtime linked into every binary, and Java classes that replace some of the JDK's
fixtures/      Java parity fixtures (phase4–phase9, reflection, fwprobe, v9probe, gc, spring, https, swift, features, jdk, api, pack)
examples/      a Swift app that uses a Java library
scripts/       check-*.sh parity scripts + ci.sh
docs/          milestone findings, roadmaps, scope ledger
Tests/         Swift test suites mirroring Sources/
```

## Testing

```sh
scripts/check-happy.py     # quick check while working: a few programs against the JVM, not the full gate
swift test                 # unit tests
scripts/ci.sh              # full gate: release build + tests + the parity scripts below
scripts/check-phase4.sh    # fixture parity (needs javac/java)
scripts/check-phase5.sh    # objects, strings, arrays, exceptions parity (JDK 21+)
scripts/check-phase6.sh    # reference comparison, reflection, JDK statics parity
scripts/check-phase7.sh    # precompiled libraries
scripts/check-phase8.sh    # cache + parallelism
scripts/check-phase9.sh    # admitted OpenJDK classes (needs jmods)
scripts/check-packs.sh     # dependency packs, cross-project reuse, JDK/Spring pack workflow
scripts/check-reflection.sh # reflection parity: full, and app with a dependency jar
scripts/check-fwprobe.sh   # DI, proxy, and annotation patterns
scripts/check-v9.sh        # the probes behind the v9 contract
scripts/check-gc.sh        # collector unit test, fixtures under forced collection
scripts/check-enums.sh     # enums with the default JDK classes
scripts/check-classes.sh   # Class objects, and interface calls on built-in classes
scripts/check-core.sh      # core java.lang, collections and concurrency parity (phase 3-5)
scripts/check-xml.sh       # DOM, SAX, XPath, Transformer, StAX parity (needs jmods)
scripts/check-serialization.sh # basic ObjectInputStream/ObjectOutputStream round-trips
scripts/check-long-names.sh # class names up to the JVM 65,535-byte limit
scripts/check-streams.sh   # java.util.stream parity (needs jmods)
scripts/check-spring.sh    # what Spring needs from the JDK, exception methods, missing optional classes
scripts/check-https.sh     # https against servers on this computer (needs OpenSSL on Linux)
scripts/check-swift.sh     # Swift apps that use compiled Java libraries
scripts/check-api.sh       # calls the public methods of 200 JDK classes with sample values, on the JVM and natively
scripts/check-opt-levels.sh # all JVM parity scripts at -O0 and -O2, compared
```

Parity scripts compile each fixture with both `java` and Spacebound and diff stdout, stderr, and exit status byte-for-byte. A few cases check a native-only expectation instead, where the contract documents a divergence.

`scripts/ci.sh` needs macOS arm64 and a JDK 21 that ships `jmods`. CI pins Amazon Corretto `21.0.13.1.2` for JDK 21 jobs (from 21.0.13 the names of time zones no longer depend on which locale was asked first) (and Corretto `17.0.21.1.2` as the PetClinic Gradle toolchain), verifies the exact vendor/version with `scripts/check-jdk-pin.sh`, and fails if unit tests write to `SPACEBOUND_CACHE_DIR`. The `budgets` job runs `scripts/check-budgets.py` against `scripts/budgets.json`, which checks representative cold/warm compile-time and executable-size ceilings; the measurements and update procedure live in [`docs/compiler-performance.md`](docs/compiler-performance.md) and [`docs/binary-size.md`](docs/binary-size.md). `check-phase5.sh` runs in that same JDK 21 job: its internal-API fixtures compile against a small checked-in `JavaLangAccess` interface shim instead of requiring JDK 27. The same script runs on GitHub Actions for pull requests and pushes to `main` ([`.github/workflows/ci.yml`](.github/workflows/ci.yml)). A second job there runs `check-opt-levels.sh`, which compares `-O2` with `-O0` and with the JVM; another one runs `check-boot.sh`, which builds the Spring Boot program in `fixtures/boot` with Maven and compares its answers. A nightly PetClinic job (`.github/workflows/petclinic.yml`, pinned commit `a2a84574`, JDK 17 Gradle + JDK 21 Spacebound) runs the HTTP-surface regression gate and uploads its stats/logs; the Linux smoke job (`.github/workflows/linux.yml`) builds with Swift 6.2, runs the unit tests and the portable gates, including `check-features.sh` and `check-swift.sh`. `scripts/spring-inventory.sh` needs external pinned Spring/AspectJ jars: `scripts/fetch-spring-jars.sh` downloads and verifies them under `/tmp/spacebound-spring-jars`; it is not part of the default CI gate. `check-jdk-inventory.sh` remains a separate tooling check. Full-jar checks that need a root `test.jar` are opt-in and skipped explicitly when it is absent; unit tests that parse `test.jar` are disabled with a visible skip.

## Docs

- [`docs/java-base-roadmap.md`](docs/java-base-roadmap.md) — what of `java.base` is proven to work, what holds the rest back, and what comes next
- [`docs/compatibility.md`](docs/compatibility.md) — supported platforms and frameworks, and how each claim was checked
- [`docs/spring.md`](docs/spring.md) — a Spring dependency injection program that runs, how to build it, and the limits
- [`docs/swift.md`](docs/swift.md) — Java libraries in Swift apps: what can be exported, how it behaves, and the limits
- [`docs/garbage-collection.md`](docs/garbage-collection.md) — how the collector works, its settings, and rules for runtime code
- [`docs/compiler-performance.md`](docs/compiler-performance.md) — what the build caches, when it reuses it, and how to measure a change
- [`docs/binary-size.md`](docs/binary-size.md) — what made the PetClinic executable 962 MiB, how link-time stripping and internal linkage reduced it, and the `-O2` size/time tradeoff
- [`docs/portability.md`](docs/portability.md) — the Linux port, and the x86_64 targets that the Beta does not cover
- [`docs/beta-subset-v12.md`](docs/beta-subset-v12.md) — frozen Beta baseline (v12, 2026-12-27): ABI 15, 162 tests, JDK 21 default-build requirement, serialization hooks/records/exceptions, pinned PetClinic and explicit limits **at that freeze**. Its top note lists rows superseded by post-freeze work; current status is in [Status](#status) and [`docs/known-gaps.md`](docs/known-gaps.md). Earlier versions, [v1](docs/beta-subset.md) through [v11](docs/beta-subset-v11.md), are kept as history; v12 carried their rows forward at the freeze
- [`docs/audit/beta/`](docs/audit/beta/) — Beta readiness audit and evidence

## Status

Under active development toward Beta. The historical frozen baseline is [`docs/beta-subset-v12.md`](docs/beta-subset-v12.md) (2026-12-27), whose top note lists rows superseded by post-freeze work. `build --no-default-jdk` handles the narrow Beta path with precise diagnostics, while default builds accept JDK 21 through 27 and compile reachable `java.base` classes on demand, covering core `java.lang`/collections/concurrency, streams, the JDK XML baseline (DOM/SAX/XPath/Transformer/StAX), object serialization with hooks, records and exceptions (Spacebound wire format), JVM memory layout, weak references, class loaders/modules, `--reflection=app`, and the Spring Boot web program in `fixtures/boot`. Local verification for that freeze is in `docs/audit/beta/evidence/25-petclinic-http-surface-2026-12-27/`; work after the freeze is recorded in `docs/audit/beta/evidence/26-goals-2026-12-27/` and `docs/audit/beta/evidence/27-binary-size-2026-12-27/`, including the compiler benchmark, the PetClinic binary-size reduction (958.4 MiB to [654.5 MiB at `-O0`, 360.9 MiB at `-O2`](docs/binary-size.md#sharing-nested-archive-bytes) on macOS arm64), the nightly PetClinic workflow, `Proxy.getProxyClass`/resolver-provider/comparator compatibility, and Linux arm64 + macOS x86_64 portability. Post-freeze support also includes default builds against JDK 21 through 27, Linux x86_64 alongside arm64, class names up to the JVM's 65,535-byte limit, and JVM-matching `ObjectStreamClass.getSerialVersionUID`/`toString`. Post-freeze gap closure on 2026-12-29 added Swift closures and interface delegates, Swift generic types and async waiting methods, `--lib` Swift inputs, universal macOS and iOS XCFrameworks, Linux artifact-bundle packages without `objcopy`, JDK 21-only phase-5/features gates, visible skips for absent `test.jar`, and the pinned Spring-jar fetch script; evidence is in `docs/audit/beta/evidence/30-gap-closure-2026-12-29/NOTES.md`. Still explicitly limited: Windows, XML DTD/catalog features beyond the verified JAXP baseline, JVM-compatible serialization wire format/class evolution/lambda serialization, runtime class definition, abstract/final Java classes implemented in Swift, and overriding methods inherited only from JDK superclasses. Spring PetClinic Kotlin 4.2.0 runs natively from pinned commit `a2a84574`: `scripts/check-petclinic-kotlin.sh` builds it with JDK 21 `--missing-classes=runtime --reflection=app` with 0 diagnostics and verifies the home and owner search pages, vets views, owner search/details/forms and validation, pet/visit forms and saves, `/oups`, and `/actuator` plus `/actuator/health`; see `docs/audit/beta/evidence/25-petclinic-http-surface-2026-12-27/` (Hibernate runs with its no-proxy `BytecodeProvider`). See [`docs/known-gaps.md`](docs/known-gaps.md) for open gaps, the v12 freeze baseline and its post-freeze note, and [`docs/spring.md`](docs/spring.md).
