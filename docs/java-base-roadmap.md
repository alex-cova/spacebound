# Roadmap: java.base, then a Spring Boot program

The goal is a real Spring Boot program that runs natively with no JVM. The way
there is `java.base` of OpenJDK 21, compiled from its own bytecode and compared
with the JVM, from the bottom up. A Spring Boot program is built all along, to
show which gaps matter, but nothing in the compiler or the runtime may know of
Spring Boot to get it through.

**No Beta claim yet:** the Spring Boot program does not build.

## Where it stands

| Phase | State |
|---|---|
| 1. JVM fundamentals | Done on Linux. See [below](#phase-1-jvm-fundamentals) for the exceptions |
| 2. Object model | Started: three differences found |
| 3. Core `java.lang` | Not started. Much of it works, see the inventory |
| 4. Collections and utilities | Not started |
| 5. Concurrency | Not started |
| 6. Reflection and dynamic features | Not started |
| 7. The rest of `java.base` | Not started |
| 8. Spring Boot | The program and its check exist. 548 build errors |

**Next:** let a default build load every class of `java.base`. A list in
`Sources/Driver/OpenJDK.swift` names the classes that it may load, and that
list alone holds back 23,488 methods. No other single gap comes close.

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
methods, 3,963 of them abstract. Counted on main at 2d9dac8, with #35 and #36.

| Status | Methods |
|---|---|
| `VERIFIED` | 9,493 |
| `IMPLEMENTED_UNVERIFIED` | 15,055 |
| `MISSING` | 4,121 |
| `BLOCKED` | 23,488 |
| `UNSUPPORTED_BY_DESIGN` | 11,469 |

The 24,548 methods of the first two rows come from:

| Source | Methods | Verified |
|---|---|---|
| OpenJDK's bytecode, compiled | 22,653 | 8,327 |
| The C runtime or code that the compiler writes | 1,696 | 1,090 |
| Our own version of the class, in `runtime/java` | 199 | 76 |

What holds the others back:

| Methods | Reason |
|---|---|
| 23,488 | The list of classes does not name the class |
| 2,016 | The C runtime has the class, but not the method: `Class`, `ClassLoader`, `Module`, `String`, the boxes and others |
| 1,019 | The method exists by name only, and stops the program with a message when called |
| 354 | A native method without an implementation |
| 202 | Our own version of the class lacks it |
| 530 | The compiler rejects it. Most need `Unsafe` or a `VarHandle` for `byte`, `short`, `char`, `boolean`, `float` or `double` |

What is unsupported by design:

| Methods | Reason |
|---|---|
| 5,668 | Writes class files (ASM and `jdk.internal.classfile`), and there is no JVM to load them |
| 3,036 | The JVM's machinery behind `invokedynamic`, method handles and variable handles. The compiler does this work |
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
  verifier, and an element takes four bytes in memory.
- `ldc` of a dynamic constant is a build error. `javac` 21 does not write one.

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
| Experiment before #35: any class of `java.base` may load | 454 |

The experiment is not in the repository. What is left in it: classes of other
modules (`java.desktop` for beans, `java.logging`, `java.management`,
`java.naming`, `java.xml`, `java.sql`), classes that the runtime owns, natives
of `epoll`, natives of Tomcat's optional library, assertions in libraries, and
a `VarHandle` for `boolean`.

## Next, in this order

1. Load every class of `java.base` unless there is a reason against it, and
   write the reason down. This is phase 6 work done early, because everything
   above needs it.
2. The object model (phase 2): package-private methods across packages, the
   interfaces of arrays, and errors in the start of a class.
3. `Unsafe` and `VarHandle` for all kinds of values.
4. Jars of Spring Boot as they are: `Start-Class`, nested jars, module
   descriptors, and classes for later releases.
5. The other modules that Spring Boot reaches.
