# Roadmap: java.base, then a Spring Boot program

> **Contract:** the historical frozen baseline is [`docs/beta-subset-v12.md`](beta-subset-v12.md) (v12, 2026-12-27); its post-freeze note lists superseded rows. Current status and open gaps are in the [README Status](../README.md#status) and [`docs/known-gaps.md`](known-gaps.md).
>
> **Platform note:** the release target and primary CI are macOS 14+ arm64; Linux x86_64/arm64 and macOS x86_64 are also supported (see [`docs/portability.md`](portability.md)). The Linux runs in this file are historical measurements made with local wrappers that are not checked into the repository (see [Baseline](#baseline)); they document compiler logic, not current performance.

The goal is a real Spring Boot program that runs natively with no JVM. The way
there is `java.base` of OpenJDK 21, compiled from its own bytecode and compared
with the JVM, from the bottom up. A Spring Boot program is built all along, to
show which gaps matter. The compiler does have explicit framework rules: the
Spring, Thymeleaf and Jackson reflection conventions live in
[`Sources/Analysis/FrameworkRules.swift`](../Sources/Analysis/FrameworkRules.swift),
and `--spring-classes` runs part of Spring on the JVM at build time for its
generated subclasses. Beyond those named rules, nothing in the compiler or the
runtime knows of Spring Boot to get it through.

**The Spring Boot program runs** on Linux and answers as on the JVM, see
[below](#spring-boot). That is one small web program. What it does not use is
still open, and the table says how far each part is.

## Where it stands

| Phase | State |
|---|---|
| 1. JVM fundamentals | Done (historical Linux evidence; current gates are `scripts/check-jvm.sh` in CI). See [below](#phase-1-jvm-fundamentals) for the exceptions |
| 2. Object model | Done (historical Linux evidence; current gate is `scripts/check-jvm.sh` in CI). See [below](#phase-2-object-model) for the exceptions |
| 3. Core `java.lang` | The public methods of its values, strings, boxes and exceptions give the JVM's answers, see [below](#phases-3-to-5-calls-with-sample-values), and `scripts/check-core.sh` (`LangCore`, GC-stress variant) matches. `Thread` and `Process` are compared by programs only |
| 4. Collections and utilities | The public methods of the collections, `java.math`, `java.time`, `java.text`, regular expressions and streams give the JVM's answers, and `check-core.sh` (`CollectionsCore`) matches. `java.util.regex` is the JDK's own, and `RandomPatterns` compares it on random expressions |
| 5. Concurrency | The atomics, locks, queues and futures give the JVM's answers for calls of one thread, and `check-core.sh` (`ConcurrencyCore`) matches. Programs of many threads are fewer |
| 6. Reflection and dynamic features | Mostly there: any class of `java.base` loads, and method handles, proxies, generic types, class loaders and reachability metadata work. See [below](#phase-6-reflection-and-dynamic-features) |
| 7. The rest of `java.base` | Started with what Spring Boot needs: channels, mapped files, `jar:` URLs, security providers, resource bundles; `java.xml` has a verified DOM/SAX/XPath/Transformer/StAX and W3C XML Schema validation baseline (`scripts/check-xml.sh`) |
| 8. Spring Boot | The fixture web program passes in CI. PetClinic Kotlin 4.2.0 at pinned commit `a2a84574` runs natively on macOS arm64: with JDK 21 `--missing-classes=runtime --reflection=app`, Spacebound compiles and links it with 0 diagnostics (37,799 classes loaded, 212,571 reachable methods) and serves the home/search pages, vets views, owner/pet/visit forms and validation, `/oups`, and actuator endpoints; `scripts/check-petclinic-kotlin.sh` is the gate and `.github/workflows/petclinic.yml` runs nightly and on manual dispatch (JDK 17 Gradle, JDK 21 Spacebound), evidence in `docs/audit/beta/evidence/25-petclinic-http-surface-2026-12-27/`; historical frozen baseline [`docs/beta-subset-v12.md`](beta-subset-v12.md) |

## The words

| Status | Meaning |
|---|---|
| `VERIFIED` | Ran natively, in a program whose output a passing suite compares with the JVM's |
| `IMPLEMENTED_UNVERIFIED` | A default build has it, but no suite has run it |
| `MISSING` | A default build loads the class, but this method has no code, does not compile, or only stops the program |
| `BLOCKED` | No default build loads its class |
| `UNSUPPORTED_BY_DESIGN` | Of no use in a program compiled ahead of time |
| `WITHHELD` | Deliberately left out of the catalog: a withheld package, or a nested class of a runtime-replaced class |
| `PARTIAL` | Of a class: its methods have more than one of these |

`VERIFIED` says that a method ran and that the program was right. It does not
say that every branch in it ran. Abstract methods have no code, so they are in
none of these numbers.

## Inventory of java.base

Historical pre-freeze inventory (OpenJDK 21.0.13.1+2-LTS for Linux x86-64):
7,616 classes and 67,589 methods, 3,963 of them abstract. These counts come
from the local-wrapper Linux run and are not current supported-platform
evidence. "Before" is main at 2d9dac8, "Open" is with
every class of `java.base` open to a default build, "Memory" has memory laid out
as on the JVM too, and "Now" is with what Spring Boot needed.

| Status | Before | Open | Memory | Now |
|---|---|---|---|---|
| `VERIFIED` | 9,493 | 10,387 | 10,499 | 12,716 |
| `IMPLEMENTED_UNVERIFIED` | 15,055 | 35,477 | 35,732 | 34,165 |
| `MISSING` | 4,121 | 3,227 | 2,782 | 2,390 |
| `BLOCKED` | 23,488 | 3,066 | 3,144 | 2,887 |
| `UNSUPPORTED_BY_DESIGN` | 11,469 | 11,469 | 11,469 | 11,468 |

The 46,881 methods of the first two rows come from:

| Source | Methods | Verified |
|---|---|---|
| OpenJDK's bytecode, compiled | 44,528 | 11,348 |
| The C runtime or code that the compiler writes | 2,004 | 1,212 |
| Our own version of the class, in `runtime/java` | 349 | 156 |

What holds the others back:

| Methods | Reason |
|---|---|
| 2,887 | `withheldJDKPackages` or `runtimeJDKClasses` leaves the class out |
| 890 | The C runtime has the class, but not the method: `Class`, `ClassLoader`, `Module`, the boxes and others |
| 622 | The method exists by name only, and stops the program with a message when called |
| 199 | A native method without an implementation |
| 495 | Our own version of the class lacks it |
| 184 | The compiler rejects it, mostly for a call of one of the methods above |

What is unsupported by design:

| Methods | Reason |
|---|---|
| 5,668 | Writes class files (ASM and `jdk.internal.classfile`), and there is no JVM to load them |
| 3,035 | The JVM's machinery behind `invokedynamic`, method handles and variable handles. The compiler does this work |
| 1,951 | `java.lang.foreign`, a preview feature in Java 21 |
| 586 | Reads the JDK's runtime image, which a native program does not have |
| 191 | Starts or serves a JVM |
| 37 | The vector incubator |

A class whose name with its package is longer than 65,535 bytes stops the build,
matching the JVM's Modified UTF-8 limit (`scripts/check-long-names.sh` covers
names up to 65,520 bytes in jar entries).

The full tables, for programs too:

- [`java-base-inventory.tsv`](java-base-inventory.tsv): each class, its status, where its code comes from, and its blockers
- [`java-base-packages.tsv`](java-base-packages.tsv): the same numbers for each package
- [`java-base-blockers.tsv`](java-base-blockers.tsv): each blocker, how many methods it holds back, and an example

`scripts/java-base-inventory.sh` renews them. `scripts/java-base-inventory.py
probe.json coverage... --methods MISSING` lists single methods.

### Regenerated inventory (2026-12-26, top blocker buckets, full 18-suite run)

A fresh local run on macOS arm64 with OpenJDK 21.0.11-amzn regenerated
`docs/java-base-*.tsv` with all 18 suites: `jvm`, `core`, `javabase`, `xml`,
`serialization`, `spring`, `reflection`, `phase9`, `classes`, `streams`, `gc`,
`v9`, `fwprobe`, `phase6`, `enums`, `https`, `phase4` and `phase5` (with JDK
27), plus the JDK inventory probe. The `javabase` suite now covers 9 programs,
including the new `RuntimeApis` fixture (box constructors/constables,
`Character.getName`/`codePointOf`, class-loader state, `ModuleLayer.empty`,
reflection parameter types and `Runtime.gc`) alongside Class metadata, host
locale adapter, Thread carrier, Optional/reflection, method handles,
`ApiGaps`, `VirtualThreadPaths`, `ModuleAccess` and `ConstantPoolProbe`; XML
Schema validation/custom providers and serialization variants are included in
the coverage.

| Status | Methods (18 suites) |
|---|---|
| `VERIFIED` | 13,645 |
| `IMPLEMENTED_UNVERIFIED` | 33,553 |
| `MISSING` | 3 |
| `BLOCKED` | 0 |
| `WITHHELD` | 3,006 |
| `UNSUPPORTED_BY_DESIGN` | 12,770 |
| Abstract | 3,942 |

Built from compiled 44,304 (11,918 verified), runtime 2,412 (1,510 verified),
and substituted 482 (217 verified). Compared with the previous 18-suite run
(evidence `22-roadmap-followup-2026-12-26`), `MISSING` fell from 346 to 3 and
`BLOCKED` from 65 to 0; the top blocker rows shrank from 44 to 2:

| Blocker | Previous | Now |
|---|---:|---:|
| Stops the program when called | 112 | 1 |
| Not in our version of the class | 73 | 2 |
| Class not in the catalog | 65 | 0 |
| The runtime owns the class and lacks the method | 62 | 0 |
| Native method without an implementation | 59 | 0 |

The three remaining methods are `Formatter.getDecimalFormatSymbols` (held back
by the expected runtime-hook test) and the two `MethodHandle` version gaps
(`MethodHandle$1.apply(LambdaForm)` and the preview
`MethodHandles.memorySegmentViewVarHandle(ValueLayout)` descriptor).
`WITHHELD` is 3,006 and `UNSUPPORTED_BY_DESIGN` is 12,770; non-API members of
runtime-replaced classes are accounted as `UNSUPPORTED_BY_DESIGN`. Evidence and
suite logs are in
[`docs/audit/beta/evidence/23-java-base-blocker-buckets-2026-12-26/`](audit/beta/evidence/23-java-base-blocker-buckets-2026-12-26/);
the previous 18-suite baseline is kept in
`22-roadmap-followup-2026-12-26/` and the old Module/ConstantPool baseline in
`21-java-base-blockers-2026-12-26/`.

## Historical baseline (pre-freeze, local wrappers)

Commit a1049be of main, 2026-12-26, before the v12 freeze. The Linux column is
historical only: it was measured with local wrappers not in the repository and
is not reproducible from this checkout. Current supported-platform evidence is
the macOS arm64 CI and the post-freeze audit evidence linked below.

| | Historical Linux (local wrappers, not in repo) | macOS CI |
|---|---|---|
| System | x86-64, 4 cores, 15 GB, kernel 6.18 | arm64, the runner of CI |
| Swift | 6.4.4, in Swift 5 language mode | See the CI log |
| Clang | 18.1.3 | See the CI log |
| JDK | Corretto 21.0.13.1+2-LTS, and 27.0.1.1+4 for phase5 | See the CI log |
| Suites at `-O0` | All 15 pass | Pass in CI |
| Suites at `-O2` | Not run whole | Pass in CI |

At that baseline (2026-12-26), the repository said Linux was not supported and
it did not build there as it was. This work used wrappers around `clang` and
`swift` that supply the missing header `xlocale.h`, define `_GNU_SOURCE` and
link `-lm -ldl -lpthread`.
They are not in the repository. So evidence from Linux is about the compiler's
logic and the shared runtime, and CI is the evidence for macOS.

### Program size

A program that prints one `String.format` is 7.7 MB at a1049be and 15.9 MB with
dates as text (#35), at `-O0` on Linux.

### Build times

`shop.Shop` of [spring.md](spring.md) at `-O0` with `scripts/benchmark-compiler.py`,
median of three, Linux:

| Build | main at a1049be | After phase 1 |
|---|---|---|
| Clean | 33.8 s | 33.6 s |
| Nothing changed | 0.17 s | 0.16 s |
| One class changed | 10.8 s | 10.4 s |
| Another `-o` | 7.1 s | 7.2 s |

## Phase 1: JVM fundamentals

`scripts/check-jvm.sh` compares with the JVM: arithmetic, conversions, shifts,
comparisons and constants (`Numbers`), arrays (`Arrays1`, `ArrayClasses`),
control flow, exceptions, monitors and calls (`Flow`), the instructions that
`javac` never writes (`RawCode`), and more than 130 random methods of valid
instructions in each run (`RandomCode`). `BadCode` has 27 classes that the JVM
refuses to load.

What differed, now fixed:

| Defect | Effect |
|---|---|
| `dup2_x2` and its relatives with `long` and `double` | Values swapped or lost |
| `boolean`, `byte`, `char` and `short` not narrowed on return and store | Values outside of the type's range |
| `%` with a NaN divisor at `-O2` with LLVM 21 | The whole method returned 0 |
| Array classes made twice under load | `a.getClass() == b.getClass()` false, at random |
| The verifier let wrong types through | 23 of the 27 bad classes are now build errors |
| The verifier rejected classes with a superclass that is not loaded | The Spring Boot libraries did not get past it |

The array fix also made `ArrayClasses` faster: 0.283 s before, 0.183 s after.

Exceptions that remain:

- **Trusted bytecode.** Four of the 27 bad classes still build. The verifier
  does not track whether an object is initialized exactly once and before use,
  and it accepts a final class of the JDK that it has not loaded, such as
  `String`, where it cannot see that the class does not fit: in `athrow` and as
  the receiver of a field. `javac` cannot produce such code, and a class file
  from another source is trusted not to have it.
- Arrays of `byte`, `boolean`, `char`, `short` and `int` are one kind to the
  verifier.
- `ldc` of a dynamic constant is a build error. `javac` 21 does not write one.

## Phase 2: object model

Four programs of `fixtures/jvm` compare with the JVM: which method a call runs
(`Dispatch`, `one.Leaf`), types, arrays and identity (`Identity`), and when
initializers run (`Startup`).

What differed, now fixed:

| Defect | Effect |
|---|---|
| Package-private methods of two packages were one method | A call could run the wrong one |
| `Class.forName` with a constant name did not initialize the class | Its static block ran later or never |
| Interfaces with default methods were never initialized | Their constants could be null |
| Every cast to `Serializable` or `Cloneable` succeeded | No `ClassCastException` |
| A lambda with a second interface did not have it | A cast to it failed |
| The second use of a class that failed to start | Wrong exception text |

Exceptions that remain: a library that was compiled before (`spacebound lib`)
keeps one place for a package-private method's name and types, and a lambda
with bridge methods is a build error.

## Every class of java.base

This is phase 6 work done early, because the phases above it need it. A
default build used to name each class of the JDK that it may load. Now it
loads any class of `java.base` that reachable code names, and
`withheldJDKPackages` and `runtimeJDKClasses` in `Sources/Driver/OpenJDK.swift`
name the exceptions with their reasons.

That alone would make programs large, so the compiler also learned to leave
more out: methods of classes that never have an object, branches on constants,
and conversions that no format string of the program uses. Together:

| Program, `-O0`, Linux | Before | After |
|---|---|---|
| Prints a line | 0.33 MB | 0.39 MB |
| One `String.format` | 6.4 MB | 3.3 MB |
| A map, a stream and a collector | 13.2 MB | 3.9 MB |

Later the program with `String.format` was at 1.3 MB, and it is at 2.7 MB with
the JDK's own `Locale`, which brings `ConcurrentHashMap` and the system
properties with it.

## Memory as the JVM has it

Elements of arrays and fields take the bytes of their type: one for `byte` and
`boolean`, two for `char` and `short`. Before, each took at least four. The
JDK's own classes for buffers, texts and hashes work on the bytes of an array,
so they expect that layout. With it the JDK's `Unsafe` is compiled as it is,
and `VarHandle` and `sun.misc.Unsafe` work for every type. `FieldAccess`,
`VariableHandles` and `RawMemory` in `fixtures/spring` compare with the JVM.

Reflection now reads and writes a field at its address instead of through code
made for each class. That follows the JVM's rules for conversions, final fields
and messages, and works without `--reflection`.

## Spring Boot

[`fixtures/boot`](../fixtures/boot) is a web program of Spring Boot 4.0.11:
beans, a properties class, profiles, JSON, errors, concurrent requests and
graceful shutdown. Maven builds the same jar each time. It includes what
Spring's own ahead-of-time step writes. `scripts/check-boot.sh` asks it the same
questions on the JVM and natively, with two profiles, and compares.

| Step | Build errors |
|---|---|
| The jar as it is | The compiler does not find the main class: `Start-Class` |
| Unpacked | Every library has a `module-info`, taken for one class twice |
| Without those, main at a1049be | 5, all from the verifier, before it looks further |
| After phase 1 | 682 |
| With dates as text (#35) | 548 |
| Any class of `java.base` loads | 0, but it stopped at its start |
| Method handles, channels and what the metadata of the libraries names | 0, and it answers as on the JVM |

The check asks for greetings, settings, orders as JSON, what validation and
unknown pages answer, and thirty orders at once, then ends the program with
`SIGTERM`. The answers and the exit status are those of the JVM, at `-O0` and
at `-O2`. The program links the C library and nothing of Java.

Measured on Linux with four cores, from the start to the first answer:

| | JVM 21, with Spring's ahead-of-time classes | `-O0` | `-O2` |
|---|---|---|---|
| Start | 1.9 s | 0.7 s | 0.3 s |
| Memory after it | 170 to 220 MB | 245 MB | 158 MB |
| Program | 20 MB, and a JVM | 330 MB | 224 MB |
| Build | | 55 s | 280 s |

The build reads the jar of Spring Boot as it is, with its `Start-Class`, nested
jars and classes for later releases. The classes that reflection needs come
from the files that Spring and the libraries write for any ahead-of-time
compiler (`reflect-config.json` and `reachability-metadata.json`). Nothing in
the compiler or the runtime was made for this program. The hooks in
`SpringHooks.swift`, for Spring without Boot, are older than it.

One difference is by design: the JVM gets `spring.aot.enabled` as an option,
and the native program reads it from `spring.properties`.

## Phase 6: reflection and dynamic features

Each has a program in `fixtures/spring` that compares with the JVM.

| Part | Programs |
|---|---|
| Method handles and variable handles, with the conversions of a call | `MethodHandleCalls`, `VariableHandles` |
| Generic types, also ones that only a signature names | `SignatureTypes`, `GenericTexts` |
| Methods that a program finds by comparing names | `NamedMethods` |
| Sealed classes, module layers, interfaces of the runtime's classes | `ClassObjects`, `ModuleLayers`, `Interfaces` |
| Class loaders with packages, resources and `jar:` URLs | `ClassLoading`, `LoaderPackages`, `JarConnections` |
| Resource bundles, also as classes | `Bundles` |
| Files that say what reflection reaches | `Packages`, and the Spring Boot program |

A class that a program makes while it runs, from bytes, is not possible in an
ahead-of-time compiler without an interpreter. `defineClass` throws an
`UnsupportedOperationException` that names the class.

## Phases 3 to 5: calls with sample values

`scripts/check-api.sh` calls the public methods and constructors of the JDK's
classes with sample values, on the JVM and natively, and compares each answer,
exceptions and their messages included. `fixtures/api/samples.txt` has the
classes, in ten groups, and the values. A generator writes a call for each
member with several combinations of them.

| Group | Calls | Members |
|---|---|---|
| `lang` | 4,979 | 946 |
| `math` | 755 | 146 |
| `util` | 1,890 | 431 |
| `collections` | 4,523 | 1,005 |
| `text`, with regular expressions | 1,657 | 413 |
| `time` | 4,115 | 882 |
| `streams` | 908 | 325 |
| `concurrency` | 2,398 | 591 |
| `io`, with buffers, charsets, paths and URLs | 2,255 | 553 |
| `reflection`, with annotations and modules | 3,492 | 313 |

All 26,972 answers are the JVM's, except for those of four members.
`fixtures/api/differences.txt` lists them with the reason. The comparison found
what programs written by hand had missed: `Arrays.compare` of bytes, ranges of
`copyOfRange`, `String` methods in a case or two each, the symbols of
currencies, the names of lambda classes, `StrictMath` and others.

The script leaves out methods whose answer changes from run to run or that wait
for another thread, and `samples.txt` names the few that it avoids. It says
nothing about programs in which many threads work at once.

## Next, in this order

1. Phases 3 to 5: verify core `java.lang`, collections and concurrency class by
   class from the inventory. `scripts/check-core.sh` now gates representative
   core programs for all three phases (`LangCore`, `CollectionsCore`,
   `ConcurrencyCore`), and `scripts/check-api.sh` the public methods of about
   200 classes. What is left are the classes that `samples.txt` does not have
   yet, and more programs of many threads.
2. Remaining limits in the inventory and runtime: the three JDK 21 probe
   gaps above, the details of other threads, runtime class definition, and the
   remaining object-stream surface (JVM wire compatibility, comparator
   preservation, class evolution). The JDK's DOM, SAX, XPath, Transformer and StAX baseline
   plus W3C XML Schema validation and custom `SchemaFactory` providers are
   verified by `scripts/check-xml.sh`, and basic
   `ObjectInputStream`/`ObjectOutputStream` round-trips (including reset,
   `readLine`, protocol 2 and basic `ObjectStreamClass` descriptors) are
   verified by `scripts/check-serialization.sh`; DTD/XInclude, catalogs and
   localized messages remain open.
3. PetClinic, with its database and templates, passes its native gate at
   pinned commit `a2a84574`: `scripts/check-petclinic-kotlin.sh` builds the
   Kotlin jar with JDK 21 `--missing-classes=runtime --reflection=app` with 0
   diagnostics (37,799 classes loaded, 212,571 reachable methods) and verifies
   the home/search pages, vets views, owner/pet/visit forms and validation,
   `/oups` and actuator endpoints; see
   `docs/audit/beta/evidence/25-petclinic-http-surface-2026-12-27/`. The
   scheduled nightly `.github/workflows/petclinic.yml` also supports manual
   runs, using JDK 17 for Gradle and JDK 21 for Spacebound. Framework
   reflection rules live in `Sources/Analysis/FrameworkRules.swift`.
   The build keeps Spring metadata resource classes narrowly by reachable
   factory/auto-config conditions and Hibernate runs with its no-proxy
   `BytecodeProvider` (runtime class definition is not supported).

Three larger programs of Spring Boot 4.0.11 follow, none of them written for
Spacebound. `scripts/check-app.sh`, which `check-boot.sh` runs too, asks each of
them twenty to thirty questions on the JVM and natively and compares the answers:

| Program | Uses |
|---|---|
| [`fixtures/clinic`](../fixtures/clinic) | pages from templates (Thymeleaf), forms and their messages in two languages, a database (Hibernate over H2) |
| [`fixtures/office`](../fixtures/office) | sign-in and roles, health, metrics and thread dumps (Actuator), a cache, aspects, events, scheduled tasks, server-sent events, a REST client over `java.net.http` |
| [`fixtures/post`](../fixtures/post) | SQL with migrations (Flyway) and transactions, signed tokens (OAuth 2, RSA), uploads, compressed streams, templates (Mustache), web sockets |
