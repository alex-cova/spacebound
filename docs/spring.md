# Spring status

Goal: build a program that uses Spring's dependency injection. It does not build yet. This page says how far it is, how to measure it, and what the work so far added.

## Measuring

The probe is [`fixtures/spring/probe/DiProbe.java`](../fixtures/spring/probe/DiProbe.java): an `AnnotationConfigApplicationContext`, one `@Configuration(proxyBeanMethods = false)` class, and two beans, one injected into the other. On the JVM it prints `Good day, Spring`.

```sh
scripts/spring-inventory.sh <directory with the jars>
```

The jars are not in the repository. The counts below used `spring-core`, `spring-beans`, `spring-context`, `spring-aop` and `spring-expression` 7.0.12, `commons-logging` 1.3.5 and `jspecify` 1.0.1, with JDK 21 on Linux.

| Step | Build errors |
|---|---|
| `main` at c4ac0a1 | 661 |
| Reflective arrays, concurrent collections, locks | 500 |
| Optional libraries (`--missing-classes=runtime`) | 430 |
| Property editors, sorted maps, linked lists, collection views | 404 |
| Weak references, bean properties | 360 |
| URIs, files, URLs | 324 |

The [v9 contract](beta-subset-v9.md) says 681. That probe was never committed, so the numbers are close but not comparable. The count is also not a distance: code behind an unsupported call is not reached, so a fix can reveal new errors. Loading the property editors alone raised the count by 31, because Spring's file and URL editors became reachable.

## Optional libraries

Spring calls Kotlin, Reactor, coroutines, CRaC and other libraries that most programs leave out. The JVM never notices, because that code does not run. By default Spacebound reports each such reference as a build error.

`--missing-classes=runtime` compiles it to what the JVM does: resolving the class throws `NoClassDefFoundError`, caused by `ClassNotFoundException`. The build prints a warning that names the classes. Only classes that no input and no JDK package provides count as missing. A JDK class Spacebound does not support, and a class in an input that it rejects, stay build errors.

Two differences from the JVM remain:

- The JVM may load a class while verifying a method, before the instruction that uses it runs. Here the error always comes from the instruction.
- `Class.forName` finds a class whose superclass or interface is missing; the JVM throws `NoClassDefFoundError`. A `catch` clause that names a missing class never matches.

## JDK classes loaded on demand

`onDemandJDKClasses` and `onDemandDesktopClasses` in [`OpenJDK.swift`](../Sources/Driver/OpenJDK.swift) list classes that a default build compiles from the JDK when reachable code first names them. A program that does not use them does not carry them. Add a class there, with a fixture in `fixtures/spring/src`, when it compiles and matches the JVM.

Known limits:

- `Unsafe` works for `int`, `long` and reference fields and arrays only.
- `String.toLowerCase(Locale)` and `toUpperCase(Locale)` abort for Turkish, Azeri and Lithuanian, which have their own case rules.
- `Condition.await()` needs `ForkJoinPool` and is a build error.
- `PropertyDescriptor` works out property types from erased types. When a bean inherits an accessor from a generic superclass, the program aborts and names the method. `Introspector.getBeanInfo` does not compile. The accessors of a bean are found by reflection, so they need `--reflection=full` unless the program also calls them.
- URLs of the `file` and `jar` protocols can be parsed, resolved and compared, but not opened: `openStream` and `openConnection` abort. So does creating an `http`, `https`, `ftp`, `mailto` or `jmod` URL, and comparing URLs with a host. The property `java.protocol.handler.pkgs` is not read.
- `URI.toASCIIString` aborts for characters from U+0300 on, which may need normalizing.
- A `java.io.File` path holds up to 511 bytes; a longer one aborts. `list`, `listFiles`, `toPath` and `File(URI)` are build errors.

## What is left

The largest groups: `String.formatted` and `String.format` with a format that is not constant; reading files and URLs as streams; `java.nio.file`; `java.lang.reflect` (`Executable`, `Parameter`, `Proxy.isProxyClass`, `InvocationTargetException.getTargetException`); and class literals of classes that are not loaded, such as `BigDecimal`.
