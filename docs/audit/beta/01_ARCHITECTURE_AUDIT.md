# 01 — Architecture audit

Status labels: **VERIFIED** = executed; **SOURCE** = read from tree, not executed; **HYPOTHESIS** = source-backed, execution incomplete.

## Actual pipeline (from implementation)

```mermaid
flowchart LR
  inputs["JAR / class dir / .class"] --> parse[ClassFile parser]
  parse --> admit["Optional JDK admit from java.base.jmod"]
  admit --> reach[Reachability]
  reach --> verify[Dataflow verifier]
  verify --> ir["Textual LLVM IR, one module per class"]
  ir --> clang["Clang -O0 -x ir"]
  runtimeC["runtime/spacebound_runtime.c"] --> clang
  clang --> link[Native executable]
```

- CLI: `Sources/spacebound/Spacebound.swift` — `build`, `lib`, `jdk-inventory`, `clean`, `dump`, `version`. **VERIFIED** `--help`.
- Driver: `Sources/Driver/Build.swift`. Default admit unless `--no-default-jdk` or non-empty `--lib`. **VERIFIED**.
- Analysis: `Sources/Analysis`. Sequential. **SOURCE**.
- Codegen: `Sources/Codegen/Codegen.swift` emits textual LLVM; locals/stack in `i64` slots; no `phi`. Clang `-O0`. **SOURCE** + generated binaries ran.
- Runtime: `runtime/spacebound_runtime.c/.h`. Header still says phase-5 single-threaded; source has pthreads, sockets, files. **SOURCE** + runtime probes.
- No Java lexer/parser/typechecker. `StackMapTable` is not parsed. **SOURCE**.
- Version `0.1.0`, ABI 2. **VERIFIED** `spacebound version`.
- Package platforms: macOS 14+ only. **SOURCE** `Package.swift`.

## Modules

| Module | Role | Notes |
|---|---|---|
| ClassFile | Parser, disassembler, JMOD reader | Lenient truncation of some attributes (**SOURCE**) |
| Analysis | Reachability, dataflow, hierarchy | Not JVMS; unused-variable warnings in `Dataflow.swift` |
| Codegen | IR, layout, mangling `sb_` | `jsr`/`ret` rejected; unreachable case warning |
| Cache | Object cache | `Cache.swift` is an empty enum; real code in `ObjectCache.swift` |
| Driver | Build/lib/inventory | `Build.swift` calls `isIntrinsic(..., isStatic: false)` |
| Library | Package target | `Library.swift` empty enum; CLI depends on it but does not import it |
| Runtime | C | Linked into every binary |

## Technical debt (verified or source)

- Empty placeholder enums: `Library.swift`, `Cache.swift`, `Analysis.swift`. **SOURCE**.
- Default admit list in `OpenJDK.swift` names `ArrayList`/`HashMap`/`Thread`/`WeakReference` but JDK 21 compilation of those classes fails on missing inner classes / VM hooks. **VERIFIED**.
- `--lib` disables default admit. **VERIFIED** (`collections-with-lib`).
- `--admit` loads only `java.base.jmod`. **VERIFIED** (`java.util.logging.Logger` rejected).
- Static calls into `java/`/`jdk/`/`sun/` skip owner `<clinit>`. **SOURCE** `Reachability.staticCallInitializes`. App-class `<clinit>` order **VERIFIED** (`Clinit`).
- `isIntrinsic` static flag hardcoded false in `runBuild`. **VERIFIED** effect: `Integer.valueOf` rejected on app builds (`IntValueOf`); `Lib.swift`/`Inventory.swift` pass the real flag.
- Duplicate class names keep the first definition; warning only with `-v`. **VERIFIED**.
- Class-file major version 99 accepted and ran Hello. **VERIFIED**.
- Stats JSON reported `methods_analyzed: 0` on successful builds. **VERIFIED** (`evidence/05-performance/*.json`).
- No `.git`, LICENSE, `.github`. README GitHub URL HTTP 404. **VERIFIED**.

## Diagram vs README

README “How it works” matches the real stages. README “Supported subset” and “reflection out of scope” do not match execution: closed-image reflection fixtures ran; several supported-subset items miscompiled.
