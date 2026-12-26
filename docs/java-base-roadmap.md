# Roadmap: java.base, then a Spring Boot program

The goal is a real Spring Boot program that runs natively with no JVM. The way
there is `java.base` of OpenJDK 21, compiled from its own bytecode and compared
with the JVM, from the bottom up. A Spring Boot program is built all along, to
show which gaps matter, but nothing in the compiler or the runtime may know of
Spring Boot to get it through.

**The Spring Boot program runs** on Linux and answers as on the JVM, see
[below](#spring-boot). That is one small web program. What it does not use is
still open, and the table says how far each part is.

## Where it stands

| Phase | State |
|---|---|
| 1. JVM fundamentals | Done on Linux. See [below](#phase-1-jvm-fundamentals) for the exceptions |
| 2. Object model | Done on Linux. See [below](#phase-2-object-model) for the exceptions |
| 3. Core `java.lang` | Not started. Much of it works, see the inventory |
| 4. Collections and utilities | Not started |
| 5. Concurrency | Not started |
| 6. Reflection and dynamic features | Mostly there: any class of `java.base` loads, and method handles, proxies, generic types, class loaders and reachability metadata work. See [below](#phase-6-reflection-and-dynamic-features) |
| 7. The rest of `java.base` | Started with what Spring Boot needs: channels, mapped files, `jar:` URLs, security providers, resource bundles |
| 8. Spring Boot | The first program passes its check on Linux. PetClinic is not tried yet |

## The words

| Status | Meaning |
|---|---|
| `VERIFIED` | Ran natively, in a program whose output a passing suite compares with the JVM's |
| `IMPLEMENTED_UNVERIFIED` | A default build has it, but no suite has run it |
| `MISSING` | A default build loads the class, but this method has no code, does not compile, or only stops the program |
| `BLOCKED` | No default build loads its class |
| `UNSUPPORTED_BY_DESIGN` | Of no use in a program compiled ahead of time |
| `PARTIAL` | Of a class: its methods have more than one of these |

`VERIFIED` says that a method ran and that the program was right. It does not
say that every branch in it ran. Abstract methods have no code, so they are in
none of these numbers.

## Inventory of java.base

OpenJDK 21.0.13.1+2-LTS (Corretto) for Linux x86-64: 7,616 classes and 67,589
methods, 3,963 of them abstract. "Before" is main at 2d9dac8, "Open" is with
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

The full tables, for programs too:

- [`java-base-inventory.tsv`](java-base-inventory.tsv): each class, its status, where its code comes from, and its blockers
- [`java-base-packages.tsv`](java-base-packages.tsv): the same numbers for each package
- [`java-base-blockers.tsv`](java-base-blockers.tsv): each blocker, how many methods it holds back, and an example

`scripts/java-base-inventory.sh` renews them. `scripts/java-base-inventory.py
probe.json coverage... --methods MISSING` lists single methods.

### How it is measured

`spacebound jdk-inventory --probe` runs the verifier and the code generator on
every method. `spacebound build --coverage` makes a program that adds the name
of each method it enters, compiled or in the runtime, to the file that
`SPACEBOUND_COVERAGE` names. Without the option the generated code is the same
as before. The run behind these numbers used the suites jvm, spring, phase4,
phase5, phase6, phase9, classes, enums, fwprobe, gc, https, reflection, streams
and v9, all passing. phase7 and phase8 compile libraries and are not in it, so
the count of verified methods is a lower bound.

## Baseline

Commit a1049be of main, 2026-12-26.

| | Linux, measured here | macOS |
|---|---|---|
| System | x86-64, 4 cores, 15 GB, kernel 6.18 | arm64, the runner of CI |
| Swift | 6.4.4, in Swift 5 language mode | See the CI log |
| Clang | 18.1.3 | See the CI log |
| JDK | Corretto 21.0.13.1+2-LTS, and 27.0.1.1+4 for phase5 | See the CI log |
| Suites at `-O0` | All 15 pass | Pass in CI |
| Suites at `-O2` | Not run whole | Pass in CI |

The repository says that Linux is not supported, and it does not build there as
it is. This work used wrappers around `clang` and `swift` that supply the
missing header `xlocale.h`, define `_GNU_SOURCE` and link `-lm -ldl -lpthread`.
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

## Next, in this order

1. Phases 3 to 5: verify core `java.lang`, collections and concurrency class by
   class from the inventory. Most of it is compiled and not yet verified.
2. What still stops a program when it is called: object streams, the XML
   parsers of `java.xml`, and the details of other threads.
3. PetClinic, with its database and templates.
