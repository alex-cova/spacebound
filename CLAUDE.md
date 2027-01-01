# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

@AGENTS.md

## Commands

```sh
swift build                                  # debug compiler, which most gates use
swift build -c release                       # .build/release/spacebound
swift test --filter CodegenTests             # one test target
swift test --filter CodegenTests.SomeSuite   # one suite or test (Swift Testing, not XCTest)
scripts/check-happy.py --only gc             # one area, without the core set
SPACEBOUND=.build/release/spacebound scripts/check-gc.sh   # a gate with a given compiler
SB_CHECK_TMP=/tmp/sb-x scripts/check-gc.sh   # own scratch dir and cache, for parallel runs
scripts/build-runtime-classes.sh             # after editing Java in runtime/ (--check verifies)
```

There is no linter or formatter configuration. Building needs LLVM 22 (`brew install llvm@22 zstd`, or `SPACEBOUND_LLVM_PREFIX`); `scripts/build-llvm.sh` builds the one for distributed binaries, for macOS 26.

To try one program:

```sh
javac -d /tmp/p Hello.java
.build/debug/spacebound build --main-class Hello -o /tmp/p/hello /tmp/p
```

Useful when debugging a build: `--why <class.method>` (what brings it into the program), `-v`, `--emit-ir <dir>`, `--stats-json`, `--no-cache`, `spacebound dump`. `SPACEBOUND_GC_STRESS=<n>` with `SPACEBOUND_GC_VERIFY=1` on the built program exposes missed GC references.

## Architecture

`Sources/spacebound` is the CLI. `Driver/Build.swift` (`runBuild`, then `buildExecutable`) orchestrates one build:

1. **Load** (`ClassFile`, `Driver/Universe.swift`): input classes, `.sbmeta` libraries and JDK classes from `jmods`. Jars and the JDK are loaded on demand.
2. **Reachability and verification** (`Analysis`): a closed-world search from `main` (or a library's exports), including what reflection needs, then dataflow verification. Anything unsupported is a diagnostic naming class, method and offset, never a miscompile.
3. **Codegen** (`Codegen`): one LLVM IR module per class. `Codegen.swift` is the direct bytecode emitter. At `-O2`, methods first go through the SSA IR in `Optimizer` and are lowered by `JavaIRLowering.swift`, which hands each Java operation back to the direct emitter (see `docs/java-ir.md`). A change to semantics belongs in the direct emitter; check both `-O0` and `-O2`.
4. **Objects and link** (`Driver`): LLVM compiles the modules in this process (`Sources/CLLVMBridge`, a C++ bridge with a C interface), Clang compiles the units of `runtime/manifest.json` (see `docs/runtime-architecture.md`) and links; all in parallel and cached. When the bridge would make another object from the same IR, bump `sb_llvm_revision`.

`SwiftInterop` implements `spacebound swift`, and `SpringSupport` implements `--spring-classes`.

### How a JDK method gets its implementation

This spans several places, so check all of them when a JDK call misbehaves:

- **The JDK's own bytecode**, the default. `Driver/OpenJDK.swift` lists admitted and withheld packages.
- **A C function in `runtime/`**. The `Codegen/*Hooks.swift` files map (owner, name, descriptor) to a `spacebound_*` symbol. `isHookedJDKBody` in `Codegen/Layout.swift` tells reachability not to scan the replaced body.
- **A Java replacement in `runtime/java`**, compiled into the checked-in `runtime/classes`. See `runtime/java/README.md`, including the `<Class>Methods` convention for classes that the runtime has in C (`Analysis/RuntimeMethods.swift`).

### Invariants

- The runtime is a SwiftPM resource copied next to the compiler. Run `swift build` after editing `runtime/`, or builds use the old copy.
- Generated code, the C runtime and precompiled libraries share an ABI. When it changes incompatibly, bump `runtimeABIVersion` in `Driver/Toolchain.swift` and add to its history comment.
- Builds must be deterministic, because module bytes feed cache keys. Sort anything taken from a `Set` or `Dictionary` (see `methodRefLess`).
- Whatever can change generated code (an option, a codegen context field) must be part of the cache keys: `Driver/ModuleObjectIndex.swift`, `ReachabilityCache.swift` and `BuildRecord.swift`.
- Rules for runtime code that holds object references are in `docs/garbage-collection.md`.
- Unit tests must not write to the user's compilation cache; CI fails if they write to `SPACEBOUND_CACHE_DIR`.

## Parity and docs

The reference behavior is the JVM's: gates compare stdout, stderr and exit status byte for byte, using programs under `fixtures/`. A new behavior needs a fixture program in the matching gate; `scripts/happy.json` picks some of them for `check-happy.py`.

`docs/known-gaps.md` lists open gaps. The `docs/beta-subset*.md` files are frozen history, not current status.
