# 12 — Diagnostics audit

Audited commit `06b6e5d8`. Findings are in the [registry](15_FINDINGS.md). Security is in [11_SECURITY_AND_ROBUSTNESS.md](11_SECURITY_AND_ROBUSTNESS.md). Messages below are copied from [security-checks/results/](evidence/regression-tests/security-checks/results/).

## Summary

- Duplicate-class and archive errors name the input. Missing-class errors name the site and the fix, but not the input.
- Verifier errors do not name the JAR or file. Some class-file errors give offset 0 or no method ([DX-009](15_FINDINGS.md#dx-009)).
- A few failures print a raw Swift error, a wrong cause or nothing at all.
- DX-001, DX-002, DX-005 and DX-010 are fixed. DX-003, DX-004, DX-006, DX-007, DX-008, DX-009, DX-011 and DX-012 are partly fixed. [DX-013](15_FINDINGS.md#dx-013) and [DX-014](15_FINDINGS.md#dx-014) are open.

## Traps and unchecked assumptions

Counts are over `Sources/` at the audited commit.

| Construct | Count | Where |
|---|---|---|
| `fatalError` in compiler code | 1 | `Sources/Driver/Parallel.swift:59`, an internal invariant |
| `fatalError` written into generated Swift | 4 | `Sources/SwiftInterop/SwiftBindings.swift:396`, `Sources/SwiftInterop/SwiftBindings.swift:652`, `Sources/SwiftInterop/SwiftBindings.swift:713`, `Sources/SwiftInterop/SwiftBindings.swift:787` |
| `precondition` | 2 | `Sources/Codegen/IRBuffer.swift:30`, `Sources/Codegen/Codegen.swift:2254` |
| `assert`, `as!`, `try!` in compiler code | 0 | `Sources/SwiftInterop/SwiftBindings.swift:986` writes `try!` into generated code |
| Implicitly unwrapped declarations | 4 | `Sources/Analysis/Reachability.swift:168`, `Sources/Codegen/Codegen.swift:1912`, `Sources/Codegen/Codegen.swift:1913`, `Sources/Codegen/Codegen.swift:2032` |
| Lines with a force unwrap | 95 | SwiftInterop 36, Driver 22, Optimizer 10, Codegen 9, Analysis 8, ClassFile 3, BuildSupport 2, Hashing 2, SpringSupport 2, Cache 1 |

The force-unwrap count starts from this grep, which finds 118 lines:

```sh
grep -rnE '[]A-Za-z0-9_)}]!($|[^=A-Za-z0-9_!])' Sources/ --include='*.swift' \
  | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//'
```

By hand, 4 implicit declarations, 18 lines of generated Swift text and 1 string were removed. It is a heuristic.

Notable sites:

- `Sources/ClassFile/CallClasses.swift:112` and `Sources/Codegen/MissingMembers.swift:25` take `lastIndex(of: ")")!` of a descriptor. They rely on earlier descriptor validation. No malformed descriptor was run against them.
- `Sources/Driver/Lib.swift:421` looks up `universe.app[name]!` for names taken from the same set.
- `Sources/Driver/OpenJDK.swift:1191` unwraps `session.run`. It is safe, because a new session never returns nil.

Two inputs reach a trap or a crash today, with no message:

- An instance method with `max_locals` 0 indexes an empty array at `Sources/Analysis/Dataflow.swift:118`, exit 133 ([SEC-014](15_FINDINGS.md#sec-014)).
- A class with 40,000 nested annotation arrays overflows the stack, exit 139 ([SEC-015](15_FINDINGS.md#sec-015)).

Recommendation: keep force unwraps off values that come from input bytes. Throw a diagnostic with the class and method instead.

## Swallowed errors

`Sources/` has 420 lines with `try?`: Analysis 127, Driver 117, Codegen 84, ClassFile 46, SpringSupport 17, SwiftInterop 13, Cache 9, BuildSupport 6, CLI 1. About 170 of them read the constant pool. Cache reads that become a miss and best-effort cleanup are reasonable. These hide something the user should see:

| Site | What is lost | Effect |
|---|---|---|
| `Sources/Driver/Build.swift:2772` | A manifest that cannot be read | "no Main-Class in MANIFEST.MF", the wrong cause ([DX-013](15_FINDINGS.md#dx-013)) |
| `Sources/Driver/LazyClassCatalog.swift:126` | A manifest read error | The jar counts as having no manifest |
| `Sources/Codegen/Codegen.swift:13162`, `Sources/Codegen/Codegen.swift:13175` | A malformed annotation attribute | Annotations are missing at run time, on purpose per `Sources/Codegen/Codegen.swift:13157`. The JVM throws `AnnotationFormatError` |
| `Sources/Driver/Build.swift:2467` | A failed resource read | No service providers from that input. A damaged entry still fails the build later |
| `Sources/Driver/Toolchain.swift:95` | A failing `clang --version` | `unknown` goes into cache keys, visible only with `-v` or `version` |
| `Sources/BuildSupport/Clang.swift:127` | A failing `xcrun` for an iOS SDK | The `-isysroot` flag is left out |

Recommendation: where `try?` reads an input, record the error and report it once with the input name. Test each site with a damaged input.

## Silent fallbacks

| Case | What happens | Finding |
|---|---|---|
| `SPACEBOUND_MAX_HEAP=1GiB` | No heap limit, no message | [SEC-024](15_FINDINGS.md#sec-024) |
| Damaged cached object | Recompiled, no message | [SEC-021](15_FINDINGS.md#sec-021) |
| Annotation with a bad tag | The program sees 0 annotations | [DX-013](15_FINDINGS.md#dx-013) |
| Truncated `BootstrapMethods` | Cut to fit | [DX-008](15_FINDINGS.md#dx-008) |
| Reachable native method | Builds, fails at run time | [DX-014](15_FINDINGS.md#dx-014) |

Fallbacks that do warn, which is the right pattern: `-j` above the cap, an unusable default cache (`Sources/Driver/CacheDirectory.swift:161`), computed class names, missing classes with `--missing-classes=runtime`, and an `-o` inside an input folder.

## Exit codes

| Status | Compiler |
|---|---|
| 0 | Success and help |
| 1 | Build, I/O and environment errors. Also a bad `--clang`, `--jdk`, `--pack` or pack name |
| 2 | Usage errors, unusable `-o` or stats path, bare `spacebound` |
| 130, 143 | SIGINT, SIGTERM |
| 133, 139 | Crashes: [SEC-014](15_FINDINGS.md#sec-014), [SEC-015](15_FINDINGS.md#sec-015), and `watch` from a copied binary ([DX-012](15_FINDINGS.md#dx-012)) |

`README.md:160` says bad option paths exit 2. A bad `--clang` or `--jdk` path exits 1 ([DX-007](15_FINDINGS.md#dx-007)). The mapping is at `Sources/spacebound/Spacebound.swift:879`.

A generated program exits 1 for an uncaught exception and 134 when it aborts on a method missing from the image ([SEC-018](15_FINDINGS.md#sec-018)).

## Partial outputs

| Failure | What is left |
|---|---|
| Compile or link failure in `build` | The previous executable, unchanged |
| Link failure or code generation error with `--stats-json` | Stats with `linked: false` |
| Clang compile failure with `--stats-json` | No stats file |
| Unwritable stats path, `build` | Nothing. Exit 2 before compiling |
| Unwritable stats path, `lib` or `pack create` | The library or pack is written, then exit 1 ([DX-003](15_FINDINGS.md#dx-003)) |
| `ar` failure in `lib` | The old archive is gone or 8 bytes long, the old `.sbmeta` stays ([SEC-017](15_FINDINGS.md#sec-017)) |
| Interrupt or failure | No temporary directories ([SEC-009](15_FINDINGS.md#sec-009)) |

A Clang failure prints a command whose input files are already removed, so it cannot be rerun. There is no option to keep them. Recommendation: add one.

## Message matrix

Fields: **I** input (JAR, entry or file), **C** class, **M** method and descriptor, **O** offset, **L** source line, **S** stage, **R** right cause, **F** fix. "Missing" lists only fields that would help in that case.

### Inputs

| Case | Exact message | Names | Missing |
|---|---|---|---|
| Missing input | ``Error: `does-not-exist.jar` does not exist (need a .class file, directory, or .jar)`` | I R F | |
| Text named `.jar` | `Error: fake.jar: not a valid jar/zip (end of central directory not found; the file is truncated or not a zip)` | I S R | |
| Bad nested jar | `Error: nested.jar!lib/bad.jar: not a valid jar/zip (end of central directory not found; the file is truncated or not a zip)` | I S R | |
| Damaged entry | `Error: bad.jar!META-INF/services/Main$Greeter: cannot read entry: The operation couldn’t be completed. ((extension in ZIPFoundation):Foundation.Data.CompressionError error 1.)` | I S | R in plain words |
| Truncated class | `Error: cannot load class Helper: trunc.jar!Helper.class: offset 60: truncated class file (need 1 bytes, have 0)` | I C O S R | |
| Newer class version | `Error: cannot load class Helper: v72.jar!Helper.class: offset 6: class-file version 72.0 is unsupported; Java 1.1 (45) to 27 (71) only` | I C O S R F | |
| Nesting too deep | `Error: nest9.jar!lib/n9.jar!lib/n8.jar!lib/n7.jar!lib/n6.jar!lib/n5.jar!lib/n4.jar!lib/n3.jar!lib/n2.jar!lib/n1.jar: nested archive exceeds the depth limit of 8` | I S R | |
| Entry too large | `Error: big.jar!lib/huge.jar: entry is 537919488 bytes uncompressed, over the limit of 536870912 bytes` | I S R | |
| Duplicate class | `Error: duplicate class Hello: hello.jar!Hello.class and again.jar!Hello.class` | I C R | |
| Same jar twice | `Error: input hello.jar is listed more than once` | I R | |

### Main class

| Case | Exact message | Names | Missing |
|---|---|---|---|
| Unknown main class | `Error: main class not found: does.not.Exist` | C R | |
| No manifest entry | `Error: no Main-Class in MANIFEST.MF (use --main-class)` | R F | I |
| Damaged manifest | the same message | F | I R |
| Two main classes | `Error: multiple main classes found, use --main-class (A, B)` | C R F | |
| No main anywhere | ``Error: no class has a `public static void main(String[])` (use --main-class)`` | R F | |

### Bytecode

| Case | Exact message | Names | Missing |
|---|---|---|---|
| Missing class | `Error: Uses.main([Ljava/lang/String;)V @11 (Uses.java:4): cannot compile call to unloaded class Gone: hi()Ljava/lang/String;; no input provides Gone; add the jar that has it, or pass --missing-classes=runtime` | C M O L S R F | I |
| Stack underflow | `Error: Main.main([Ljava/lang/String;)V @0: operand stack underflow` | C M O R | I L S |
| Type error | `Error: Main.main([Ljava/lang/String;)V @7: receiver object("java/lang/Integer") not assignable to object("java/lang/String")` | C M O R | I L S |
| Wild branch | `Error: Main.main([Ljava/lang/String;)V @0: branch target 100 is not an instruction start` | C M O R | I L S |
| `jsr` | `Error: Main.main([Ljava/lang/String;)V @0: subroutines (jsr) are not supported` | C M O R | I L F |
| Bad constant | `Error: Main: constant pool index 999 out of range (size 7)` | C R | I M O |
| Unknown opcode | `Error: …/unknown-opcode/Main.class: offset 0: in main([Ljava/lang/String;)V: unsupported opcode 0xcb` | I M R | true O |
| Line table | `Error: …/short-line-table/Main.class: offset 0: in main([Ljava/lang/String;)V: malformed LineNumberTable attribute: count 5 needs 22 bytes, found 6` | I M R | true O |
| `max_locals` 0 | no output, exit 133 | | all |
| Deep annotation | no output, exit 139 | | all |
| Class cycle | no output, still running after 30 s | | all |

### Libraries, tools and outputs

| Case | Exact message | Names | Missing |
|---|---|---|---|
| `.sbmeta` of the wrong shape | `Error: cannot parse empty.sbmeta as .sbmeta: DecodingError.keyNotFound: Key 'format' not found in keyed decoding container. Debug description: No value associated with key CodingKeys(stringValue: "format", intValue: nil) ("format").` | I S | R in plain words, F |
| Changed archive | `Error: $SCRATCH/sec017/l.a is not the archive l.sbmeta was written with (sha256 f0a1…, expected 079b…); rebuild the library` | I R F | |
| `lib` root rule | `Error: spacebound: unrooted library build cannot use a JAR or ZIP input (1 indexed classes); pass --root owner.name(descriptor) or use a class directory` | R F | one prefix |
| `lib` without `--default-jdk` | `Error: Lists.size()I @0 (Lists.java:2): cannot compile new java.util.ArrayList: no implementation` | C M O L | F (name the flag) |
| Missing Clang | ``Error: `/nonexistent/clang` is not an executable file`` | I R | |
| Missing JDK | `Error: cannot read the JDK release file at /nonexistent/jdk/release; default builds need JDK 21 through 27; pass --jdk <JDK 21-27>` | I S R F | |
| Link failure | `Error: clang failed:` / `ld: simulated link failure` / `command: clang 23 objects ... -o app` | S R | |
| Swift link failure | the same head, then the full command, 3,655 bytes in all | S R | short command ([DX-004](15_FINDINGS.md#dx-004)) |
| Output is an input | `Error: refusing to overwrite input $SCRATCH/sec004/in.jar with -o in.jar` | I R | |
| Stats folder, `build` | `Error: cannot write stats JSON to no-dir/s.json: directory $SCRATCH/sec004/no-dir does not exist or is not writable` | I R | |
| Stats folder, `lib` | `Error: cannot write stats JSON: Error Domain=NSCocoaErrorDomain Code=4 "The folder “s.json” doesn’t exist." UserInfo={…` | S | I R in plain words |
| `-j -3` | `Error: Missing value for '-j <jobs>'` | | R ([DX-006](15_FINDINGS.md#dx-006)) |
| `watch`, copied binary | `spacebound/resource_bundle_accessor.swift:44: Fatal error: unable to find bundle named spacebound_spacebound` | | R F ([DX-012](15_FINDINGS.md#dx-012)) |

### Warnings and run time

| Case | Exact message |
|---|---|
| Missing class, opt-in | `spacebound: warning: 1 classes are not in the inputs; using them throws NoClassDefFoundError: Gone` |
| Computed class name | `spacebound: warning: 1 reflection site(s) load a class by a computed name; the class may be missing from the image. Use a constant name, add reachability metadata, or pass --reflection=full.` then `Dynamic.main([Ljava/lang/String;)V @20: Class.forName computes the class name at run time` |
| Missing class at run time | `Exception in thread "main" java.lang.NoClassDefFoundError: Gone` then `at Uses.main(Uses.java:4)` |
| Native method | `Exception in thread "main" java.lang.UnsatisfiedLinkError: 'void Native.call()'` |
| Method missing from image | `spacebound: virtual call reached a method omitted from this closed image` |

Verifier errors carry no source line, whether or not the class has a line table (`Sources/Analysis/Dataflow.swift:336`). No message names a compile stage explicitly; at best the wording implies it.

Recommendation: one diagnostic type with input, class, method, descriptor, offset, line, stage, cause and fix, used by every error. Test: assert the exact messages of this matrix in `Tests/CLITests/`.

## Unsupported bytecode and APIs

| Feature | When it shows | What the user sees |
|---|---|---|
| `jsr`, `ret` | Build | Error naming method and offset |
| Unknown opcode | Build | Error naming file and method |
| Class version above 71 or below 45 | Build | Error with the supported range |
| Missing classes | Build, or run time with `--missing-classes=runtime` | Error with a fix, or a warning |
| Custom `invokedynamic` bootstrap | Run time, as on the JVM | `BootstrapMethodError` |
| Computed class name | Build warning, then run time | `ClassNotFoundException` |
| `defineClass` | Run time only | `UnsupportedOperationException: Spacebound compiles classes ahead of time and cannot define a class while the program runs` |
| Native methods, `System.loadLibrary` | Run time only | `UnsatisfiedLinkError` ([DX-014](15_FINDINGS.md#dx-014)) |

`README.md:269` lists `altMetafactory` and `ObjectStreamClass.getSerialVersionUID` as out of scope. Both are now handled ([DX-011](15_FINDINGS.md#dx-011), source reading). Recommendation: keep one list of unsupported features and test each entry.

## Findings

| ID | Priority | Status | Finding |
|---|---|---|---|
| [DX-001](15_FINDINGS.md#dx-001) | P2 | fixed | Unreadable jar class reported as unloaded |
| [DX-002](15_FINDINGS.md#dx-002) | P2 | fixed | ZIP errors name no file |
| [DX-003](15_FINDINGS.md#dx-003) | P3 | partly fixed | Stats failure breaks the exit contract |
| [DX-004](15_FINDINGS.md#dx-004) | P3 | partly fixed | Output errors found late, huge link messages |
| [DX-005](15_FINDINGS.md#dx-005) | P3 | fixed | Nested-jar depth limit drops classes silently |
| [DX-006](15_FINDINGS.md#dx-006) | P3 | partly fixed | Invalid `-j` values accepted or misreported |
| [DX-007](15_FINDINGS.md#dx-007) | P3 | partly fixed | Exit statuses coarser than documented |
| [DX-008](15_FINDINGS.md#dx-008) | P3 | partly fixed | Lenient or undocumented class-file handling |
| [DX-009](15_FINDINGS.md#dx-009) | P3 | partly fixed | Messages omit line, cause or fix |
| [DX-010](15_FINDINGS.md#dx-010) | P3 | fixed | Duplicate-class errors name one location |
| [DX-011](15_FINDINGS.md#dx-011) | P3 | partly fixed | Documentation contradicts implementation |
| [DX-012](15_FINDINGS.md#dx-012) | P3 | partly fixed | Misplaced binary traps without a message |
| [DX-013](15_FINDINGS.md#dx-013) | P3 | open | Some damaged inputs are not reported |
| [DX-014](15_FINDINGS.md#dx-014) | P3 | open | Native methods build without a warning |
