# Spring status

Goal: build and run a program that uses Spring's dependency injection. Eight small ones do: the programs below print the same as on the JVM. This page says how to run it, how it got there, and what is not supported.

**PetClinic Kotlin:** on 2026-12-27 the Spring PetClinic Kotlin 4.2.0 jar (commit `a2a84574c73051783dbe6ef8dc02490a47ebc0c0`) runs natively. With JDK 21 `--missing-classes=runtime --reflection=app`, Spacebound compiles and links it with **0 diagnostics** (37,799 classes loaded, 212,571 reachable methods, a 962 MiB binary) and the server serves `/`, `/owners/find`, `/vets.html`, `/vets.json`, `/vets.xml`, owner search (`GET /owners?lastName=...`), owner details `/owners/{id}`, owner/pet create and edit forms with validation errors, pet and visit forms and saves, `/oups` (HTTP 500 JSON), `/actuator` and `/actuator/health`. The tested responses match the JVM in status, redirect location and HTML/JSON bodies; actuator link order and the order of constraint errors on one field can differ. The Kotlin 4.2.0 owner search form submits `GET /owners`; `POST /owners/find/search` is unmapped (404 on both the JVM and natively). `scripts/check-petclinic-kotlin.sh` is the gate; logs, stats and comparison notes are in [`audit/beta/evidence/25-petclinic-http-surface-2026-12-27/`](audit/beta/evidence/25-petclinic-http-surface-2026-12-27/), with the earlier first-run evidence in [`24-petclinic-native-2026-12-27/`](audit/beta/evidence/24-petclinic-native-2026-12-27/). Hibernate runs with its no-proxy `BytecodeProvider`: PetClinic's query-fetched `owner._pets` and its EAGER `Pet.type`, `Pet.owner` and `Vet.specialties` associations load and render on those pages. A lazy association that would need a runtime Hibernate proxy remains unsupported, because a native image cannot define proxy classes. The 2026-12-26 attempts are history: first the 87-diagnostic rejection ([`18-petclinic-2026-12-26/`](audit/beta/evidence/18-petclinic-2026-12-26/)), then a 0-diagnostic link whose startup stopped in `SpringFactoriesLoader` naming `WebMvcWebApplicationTypeDeducer` ([`22-roadmap-followup-2026-12-26/`](audit/beta/evidence/22-roadmap-followup-2026-12-26/)).

**Platform and evidence:** the repository and CI support macOS 14+ arm64 (CI runs `scripts/check-boot.sh` on the Spring Boot web program in `fixtures/boot`). The build-error counts and timings below are historical measurements on Linux x86-64 made with local wrapper tooling that is not in the repository; Linux is not a supported out-of-the-box target. The frozen contract is [`beta-subset-v12.md`](beta-subset-v12.md).

## Measuring

```sh
scripts/spring-inventory.sh <directory with the jars>
```

The script builds eight programs with `--missing-classes=runtime` and `--reflection=app`, runs them, and fails if one prints something else than on the JVM:

- [`DiProbe`](../fixtures/spring/probe/DiProbe.java): one configuration class and two beans, one injected into the other. The counts below are for this one.
- [`Shop`](../fixtures/spring/probe/shop/Shop.java): component scanning, `@Autowired` fields, qualifiers, lists and maps of beans, `@Value`, scopes, lazy beans, events, profiles, and methods that run at the start and the end.
- [`Cafe`](../fixtures/spring/probe/cafe/Cafe.java): imports, a properties file, injection by generic type, `@EventListener`, factory beans, a bean post-processor, messages, and beans that are missing.
- [`Bakery`](../fixtures/spring/probe/bakery/Bakery.java): plain `@Configuration` classes whose methods call each other, built with `--spring-classes`.
- [`Gym`](../fixtures/spring/probe/gym/Gym.java): an aspect on an interface, a `@Lazy` parameter and a scoped proxy, all with the JVM's dynamic proxies.
- [`Lab`](../fixtures/spring/probe/lab/Lab.java): the same on classes without an interface, and `@Lookup` methods, built with `--spring-classes`.
- [`Studio`](../fixtures/spring/probe/studio/Studio.java): aspects written with `@Aspect`: every kind of advice, named pointcuts, bound arguments and annotations, and two aspects in order. Built with `--spring-classes`, and skipped without the jar of `aspectjweaver`.
- [`Depot`](../fixtures/spring/probe/depot/Depot.java): aspects on beans whose interfaces are the JDK's, such as `Supplier`, `Runnable`, `Comparator` and `List`, one of them a lambda. It is skipped without that jar too.

The jars are not in the repository, so `scripts/spring-inventory.sh` is not part of CI. The counts below used `spring-core`, `spring-beans`, `spring-context`, `spring-aop` and `spring-expression` 7.0.12, `commons-logging` 1.3.5 and `jspecify` 1.0.1, with JDK 21 on Linux (historical local wrappers; see the platform note above). `Studio` and `Depot` use `aspectjweaver` 1.9.25.

| Step | Build errors |
|---|---|
| `main` at c4ac0a1 | 661 |
| Reflective arrays, concurrent collections, locks | 500 |
| Optional libraries (`--missing-classes=runtime`) | 430 |
| Property editors, sorted maps, linked lists, collection views | 404 |
| Weak references, bean properties | 360 |
| URIs, files, URLs | 324 |
| String formatting | 304 |
| `Executable`, `Parameter`, proxy classes, atomics | 252 |
| Streams, charsets, `ThreadLocal`, method references | 197 |
| `java.io.File`, `java.nio.file`, file URLs, `EnumSet`, `EnumMap`, `BigInteger`, `Number` | 166 |
| `BigDecimal` | 150 |
| Dates, time zones, currencies, `UUID`, `Base64`, locales, regular expressions | 135 |
| `System.exit`, shutdown hooks, `System.getProperties`, `System.getenv` | 122 |
| Class loaders, modules | 94 |
| `URLClassLoader`, classes that are only named | 74 |
| `VarHandle`, `CompletableFuture`, concurrent queues | 44 |
| Stream arrays, iterators and spliterators | 30 |
| Modules, reflection, text formats, Java 8 class files | 0 |

The [v9 contract](beta-subset-v9.md) says 681. That probe was never committed, so the numbers are close but not comparable. The count is also not a distance: code behind an unsupported call is not reached, so a fix can reveal new errors. Loading the property editors alone raised the count by 31, because Spring's file and URL editors became reachable.

## Class files

The build accepts class files of Java 8 to 21. Libraries often still compile for Java 8: `commons-logging`, `jspecify` and the copy of Objenesis in `spring-core` do. The frozen contracts name 17 and 21 only.

## Subclasses made at build time

Spring makes subclasses of a program's classes at run time, with its copy of CGLIB:

- of a plain `@Configuration` class, so that a `@Bean` method that calls another one gets the bean and not a new object
- of the class of a bean, for an aspect on a class without an interface, a scoped proxy (`ScopedProxyMode.TARGET_CLASS`) or a `@Lazy` injection point
- of a class with `@Lookup` methods

A native image cannot load new classes. **`--spring-classes` runs a part of Spring on the JVM during the build.** It finds the annotated classes in the inputs, lets Spring make the subclasses, and compiles those with the program. The JVM is the one of `--jdk` or `JAVA_HOME`. It runs the static initializers of the classes that get a subclass, so a build then runs code of the inputs. It does not call `main`, a constructor of a bean or any `@Bean` method, and starts no application context.

Hibernate makes subclasses of entities at run time too, for a single association with `fetch = FetchType.LAZY` and for `EntityManager.getReference`. A native program stops there with Hibernate's message that its `BytecodeProvider` is `none`. Hibernate's own Maven or Gradle plugin prepares the entities during the build instead: with `org.hibernate.orm:hibernate-maven-plugin`, its goal `enhance` and `enableLazyInitialization`, such a program answers as on the JVM. Lazy collections need nothing.

Which beans an aspect applies to is known only when the program runs, so every bean's class gets a subclass that is ready for one. Each adds about 300 KB to the program at `-O0`. They are left out if no class of the inputs, apart from Spring itself, names a class of Spring's or AspectJ's aspects or an annotation of Spring that starts with `Enable`. A bean's class is found if

- it has `@Component` or an annotation based on it, or
- a `@Bean` method returns it or creates it with `new`, or
- an `@Import` names it.

A `@Configuration` class whose `@Bean` methods are all static, or that has none, gets two such subclasses. Spring 7 puts an aspect on the class itself, and older versions on the subclass that they made before.

Other beans, such as those that a program registers by hand, work without aspects. Asking for a subclass that was not made throws `UnsupportedOperationException`, whose message names the class. A proxy factory that is frozen, or adds interfaces of its own, asks for one that is not made.

The number at the end of a subclass's name can differ from the JVM, where it depends on the order in which Spring needs them.

Without the option, Spring throws `UnsupportedOperationException` when it needs a subclass, and its message says that a class made ahead of time is missing. `@Configuration(proxyBeanMethods = false)` needs none: the methods of such a class take the beans they need as parameters. Neither does an aspect on an interface.

## Aspects

Aspects work as objects that a program gives to Spring, as in `Lab`, and as classes with `@Aspect`. The second kind needs `aspectjweaver` in the inputs. Spring only asks AspectJ which methods a pointcut names, so weaving by AspectJ itself is not supported.

- A pointcut with a syntax error, or a name that does not exist, throws the same exception as on the JVM. For rarer mistakes AspectJ takes the text from a `ResourceBundle`, and `ResourceBundle.getBundle` aborts.
- `assert` statements in AspectJ's classes are off, as on a JVM without `-ea`. Those of the program are still a build error.
- An aspect can apply to an interface of the JDK, such as `Supplier`. This needs `--reflection=app`, which keeps the data of these interfaces if the program makes proxies: those of its own classes, of what its methods return, and the ones it names with a class literal or implements with a lambda. A bean that has another one stops the program when the aspect runs.

## Optional libraries

Spring calls Kotlin, Reactor, coroutines, CRaC and other libraries that most programs leave out. The JVM never notices, because that code does not run. By default Spacebound reports each such reference as a build error.

`--missing-classes=runtime` compiles it to what the JVM does: resolving the class throws `NoClassDefFoundError`, caused by `ClassNotFoundException`. The build prints a warning that names the classes. Only classes that no input and no JDK package provides count as missing. A JDK class Spacebound does not support, and a class in an input that it rejects, stay build errors.

Two differences from the JVM remain:

- The JVM may load a class while verifying a method, before the instruction that uses it runs. Here the error always comes from the instruction.
- `Class.forName` finds a class whose superclass or interface is missing; the JVM throws `NoClassDefFoundError`. A `catch` clause that names a missing class never matches.

## JDK classes loaded on demand

A default build compiles any class of `java.base` from the JDK when reachable code first names it. A program that does not use a class does not carry it. `withheldJDKPackages` and `runtimeJDKClasses` in [`OpenJDK.swift`](../Sources/Driver/OpenJDK.swift) name the ones it leaves out, and why. `onDemandJDKModules` lists the packages of other modules that load the same way: logging, naming with DNS, management, SQL, XML, beans, more charsets and socket options, and the file system of zip files. If a build fails in a class of the JDK, `--verbose` prints which calls lead there.

`java.util.stream` is the JDK's own, compiled on demand the same way; `scripts/check-streams.sh` compares `Stream`, primitive streams, collectors, parallel pipelines and spliterators with the JVM. A class written by the program that implements `Stream`/`Collector` itself is not covered by that check.

Known limits:

- `VarHandle` works for fields and array elements of every type, and converts the values of a call as the JVM does. For an element of an array, the types of the call must be those of the array. `MethodHandles.byteArrayViewVarHandle` and `byteBufferViewVarHandle` lead to the numbers in a `byte[]` and in a `ByteBuffer`, with all operations.
- The compiler does the work of a lambda expression in a class file. A program can also call `LambdaMetafactory` itself, or `MethodHandleProxies`, and gets a proxy of the interface. The proxy calls the handle through its arguments in an array, so it is slower than a lambda expression. Call sites that a program makes itself (`ConstantCallSite`, `MutableCallSite`, `VolatileCallSite`) work too. A build stops with an error at an `invokedynamic` instruction with a bootstrap method that is not the JDK's.
- `ForkJoinPool` and its common pool are the JDK's own. `ForkJoinTask.get` and `join` throw a new exception with the original as its cause, as on the JVM, but the trace of the new one has no lines for the reflection that makes it.
- `java.beans` is the JDK's own. The accessors of a bean are found by reflection, so they need `--reflection=full` or `app` unless the program also calls them.
- URLs of the `file`, `jar`, `http` and `https` protocols can be parsed, resolved and compared. `file` and `jar` URLs open as on the JVM, with the JDK's own `JarURLConnection`. Creating an `ftp` URL aborts. The property `java.protocol.handler.pkgs` is not read.
- JNDI finds its DNS and LDAP contexts (`com.sun.jndi.dns.DnsContextFactory`) if the program names the class in a constant. Otherwise it throws the `NoInitialContextException` of a JVM without that class.
- `HttpURLConnection` is the JDK's own client for `http`, with its proxies, redirects, kept connections and passwords (`Authenticator`, the schemes `Basic` and `Digest`). The NTLM and Kerberos schemes are ignored. The JDK's `net.properties` is part of the program. The client is part of a program only if a class outside the JDK makes a URL.
- `https` is the JDK's own client over the TLS library of the system: OpenSSL 3 or 1.1.1 on Linux (`libssl.so`), and Secure Transport on macOS, which has TLS 1.2 but not 1.3. The library is opened at the first connection, so a program that makes none runs without it. The system decides which certificates it trusts, not the file of a JDK, and the variable `SSL_CERT_FILE` can name a file with more of them. The properties `javax.net.ssl.trustStore` and `javax.net.ssl.keyStore` make a client's connection of the default context fail, because it does not support them; `SSLServerSocketFactory.getDefault` reads them. `SSLSocketFactory`, `SSLSocket` and `SSLContext` work for clients, also with an `X509TrustManager` or a `HostnameVerifier` of the program. `SSLEngine` does too, with protocols for the time after the handshake (ALPN). It runs the checks in `wrap` and `unwrap`, so it never asks for a task. `TrustManagerFactory` gives the JDK's own trust managers, for a `KeyStore` of the program or, without one, for the certificates of the system (`SSL_CERT_FILE`, and the file that macOS and most distributions of Linux have), or for the file that `javax.net.ssl.trustStore` names. The classes behind this are in `runtime/java`. A context with a `KeyManager` is the JDK's own instead, for clients that show a certificate and for servers: `SSLServerSocket`, `SSLEngine` and `HttpsServer` work as on the JVM, with TLS 1.3 on macOS too. The build adds the JDK's TLS if the program uses `KeyManagerFactory`, `X509ExtendedKeyManager` or a server's sockets.
- `java.security` and `javax.crypto` are the JDK's own, with its providers `SUN`, `SunRsaSign`, `SunEC`, `SunJSSE` and `SunJCE`: digests, authentication codes, ciphers, signatures, key agreement, elliptic curves, X.509 certificates and the stores `PKCS12` and `JKS`. The build keeps the classes for the kinds of service that a program names, such as `Cipher`, and those of the program's own providers. Of the JDK's providers in other modules, a program has `SunSASL` if it uses `javax.security.sasl.Sasl`, and `XMLDSig` if it signs XML; `Security.getProviders` does not list the others, such as `SunPKCS11`. All lengths of keys are allowed; another `crypto.policy` than `unlimited` makes the first use of a cipher fail, because its files are not in the program. `SecureRandom` takes its numbers from the system, except for `SHA1PRNG`. For AES, GCM, digests and the arithmetic of RSA the runtime has fast code, as the JVM does, which uses the processor's instructions for AES (`runtime/sb_fast.h`). Elliptic curves, ChaCha20 and SHA-3 run as the JDK's bytecode.
- `java.net.http.HttpClient` is the JDK's own, for `http` and `https`, with HTTP/1.1, HTTP/2 and web sockets. It is part of a program only if the program uses it.
- `javax.security.sasl`, `javax.xml.crypto` and `javax.sql.rowset` are the JDK's own.
- `com.sun.net.httpserver` is the JDK's own web server, with `SimpleFileServer` and `HttpsServer`.
- `InetAddress`, `Socket` and `ServerSocket` are the JDK's own classes over the system calls of macOS and Linux. `isReachable` sends an ICMP echo through the system's unprivileged ICMP socket and returns false when the socket cannot be opened. Listing network interfaces by name, index or address, `DatagramSocket`, `DatagramChannel` and `NetworkInterfaceMethods` are covered by `fixtures/spring/src/Networks.java`. A program can supply a `java.net.spi.InetAddressResolverProvider` through `META-INF/services`; when it does, the build compiles the JDK's resolver path and uses the provider for forward and reverse lookups (`fixtures/spring/resolver-src/Resolvers.java`). Otherwise the built-in resolver is used without compiling `ServiceLoader`. The property `jdk.net.hosts.file` reads a hosts file through the JDK's `HostsFileResolver`.
- `java.io.File` and `java.nio.file` are the JDK's own classes over the system calls of macOS and Linux. File stores (including the macOS mount table) work, and file names are read and written as UTF-8. So do extended attributes, `SecureDirectoryStream` and `WatchService`, which is `inotify` on Linux and polls on macOS, both as in the JDK. `Files.probeContentType` has no macOS UTI table and returns no type, and `ExtendedCopyOption.INTERRUPTIBLE` still runs its copy through the JDK's cancellable path.
- `FileChannel` reads, writes, copies, truncates, locks and maps files. `ExtendedOpenOption.DIRECT` aborts. An interrupt does not close a channel that a thread is blocked on.
- `Object.clone` copies objects of compiled classes. It aborts for objects that the runtime implements in C.
- `Date`, `Calendar`, `TimeZone` and `Currency` are the JDK's own classes. The image holds the JDK's files with the rules of time zones and currencies when it uses them. Changes to the table of currencies in a file or property are not read.
- `java.time`, `DateTimeFormatter` included, `DateFormat`, `SimpleDateFormat` and `DateFormatSymbols` are the JDK's own classes too. A JDK finds the names and patterns of a locale in classes that it loads by name. `scripts/GenerateLanguages.java` copies them from JDK 21 to `runtime/languages`, for all its 227 languages, and compresses them. A language that the JDK doesn't know has the texts of the root locale, as on the JVM. A program that uses them or `Instant.toString` holds the texts of all languages, 0.7 MB with the names of time zones. One that calls `String.format` or `printf` does too, unless the compiler can see all the format strings that reach them and none has a `%t`. It sees constants, also when a method passes its parameter on, but not a string from a field or a method reference, nor an argument of a method that reflection may call. For `zh_SG`, `DateFormat` has the patterns of `DateTimeFormatter`, where the JDK has older ones. The text of a time zone, such as `IST`, can stand for several, and which one a formatter reads can depend on the locales used before, as in the JDK.
- `Locale` is the JDK's own, and the user's language comes from the system. `getAvailableLocales` lists those of the JDK. The names of languages, countries and currencies (`getDisplayName`) are the JDK's, for a reader of any of its languages. A program that asks for them holds all of them, 1.5 MB.
- `Pattern` aborts for `CANON_EQ`. A pattern can have 63 groups; `group` throws `IndexOutOfBoundsException` for those after them.
- `java.home` is a fixed text, because there may be no JDK where the program runs.
- A `ClassLoader` that the program defines asks its parent, and `Class.forName` asks the loader it gets. Defining a class from bytes throws an `UnsupportedOperationException` that names the class. Assertion-status setters and queries are accepted but assertions stay disabled; the system and platform loaders report themselves parallel capable, and other loaders report false. `loadLibrary` throws `UnsatisfiedLinkError` and `findNative` returns 0. A `URLClassLoader` finds the files at its own URLs. When it finds a class file there that its parent does not have, defining the class throws the same. The packages of a loader are those of all classes in the program, also before it uses them.
- A program that looks for resources holds the files of all its inputs. Class loaders and `Class.getResource` find them in the order of the inputs. Their URLs start with `file:/spacebound-image/` and the name of the input, for a jar too, where the JVM gives a `jar:` URL. `File`, `Files` and the streams read below that path and cannot write there. The `.class` file of a class that is not in the program and the files of the JDK's own packages abort. A class loader without a parent finds the same files as the others.
- `setAccessible` opens members of the program, and of the JDK only where the module allows it: public ones of an exported package, and all in a package that is open, such as `sun.misc`. For others it throws `InaccessibleObjectException`, and a call through reflection checks the class and its package too, not just the member. `--add-opens` and `--add-exports` are options of the build, written as for `java`, and the attributes `Add-Opens` and `Add-Exports` in the manifest of the program's jar have the same effect.
- `Class.getModule` gives the module of the JDK a class is in, or the unnamed module of the program. `isExported` and `isOpen` answer for code outside the JDK. `ModuleFinder.ofSystem` and the boot layer list the JDK's modules by name only: reading a module's contents aborts. `ModuleLayer.boot().parents()` contains the empty layer; `ModuleLayer.empty()` has no modules, parents or configuration modules, while `ModuleLayer.defineModules*` throws `UnsupportedOperationException`. `ServiceLoader.load(ModuleLayer, Class)` finds no module providers (`ServiceLoader.load(Class)` still finds class-path providers).
- `Class.getPackage` gives the annotations of a package and the versions that the manifest of its jar names. It does not say whether the package is sealed. The code source of a class is the executable.
- `ServiceLoader` is the JDK's own. It finds the providers that files below `META-INF/services` in the inputs name, and the build keeps the constructors of those whose service the program names. Of the services that have providers in modules of the JDK, `FileSystemProvider` finds the one of zip files if the program asks for its installed providers, as `FileSystems.newFileSystem` does, but not the one of the JDK's image (`jrt`), and `java.security.Provider` the one of elliptic curves. `RandomGenerator` has all of them. The others, such as `javax.tools.ToolProvider`, abort. `load` does not check whether the caller has access to the service.
- `ObjectInputStream`/`ObjectOutputStream` round-trip serializable objects in a Spacebound-specific wire format (`scripts/check-serialization.sh`): values, boxes, strings, enums, arrays, common collections, Serializable object fields, shared references and cycles, `reset`, `readLine`, protocol version 2, primitive stream methods, custom/default field APIs, `writeObject`/`readObject`, `writeReplace`/`readResolve`, `Externalizable`, records through their canonical constructor, `serialPersistentFields` and exceptions match the JVM at the object level (including `BigDecimal`, `BigInteger`, `LocalDate`, `List/Set/Map.of`, `EnumMap` and `PriorityQueue`). `TreeSet` and `TreeMap` with a serializable comparator write the comparator and round-trip preserving order and the comparator; a comparator that is not serializable throws `NotSerializableException` naming its class, as on the JVM. Wire bytes differ from the JVM and JVM-produced streams are rejected with `StreamCorruptedException`; `ObjectStreamClass.getSerialVersionUID`/`toString`, class evolution and serializing lambdas are not supported (see [`beta-subset-v12.md`](beta-subset-v12.md)).
- `String.format` and `formatted` run the JDK's own `Formatter`, compiled on demand. Numbers have the symbols, digits and patterns that the JDK has for each locale, also those that a locale names with `-u-nu-`. A build with `--no-default-jdk` still rejects both methods.
- The JDK's own classes read generic signatures. A program that asks for generic types keeps the ones that only a signature names. If the inputs do not have such a type, asking for it throws a `TypeNotPresentException`. Type-use annotations of classes, executables and type variables are not kept; asking for them returns no annotations instead of aborting.
- `Class.getEnclosingMethod` and `getEnclosingConstructor` need metadata of the method.
- A framework makes the objects of a program by reflection, so it needs `--reflection=app` or `--reflection=full`. `app` keeps the classes that annotations name, and one that a constant in a call of `Class.forName` names, or a text constant that is the name of a class in the inputs, but not one that only another text names, such as the class name in a properties file. With `--reflection=app`, member and annotation tables are emitted only for the classes reflection can reach in that mode (the reflected classes, expression classes and annotation types); other classes keep their modifiers and nesting metadata but no member tables. A method that code finds by comparing its name with a constant, or looks up by a constant name on an object, stays in every class with objects. In a library it keeps the constructors and public setters of the classes that reachable code names. Stable framework rules keep Spring's metadata resources (`META-INF/spring.factories`, `META-INF/spring/*.imports`, and auto-configuration conditions), component-scan directories in jars, annotated handler and configuration entry points, `@ConfigurationProperties` types, Thymeleaf expression-object methods (`org.thymeleaf.expression/*` and the Spring 6 `Mvc`/`Fields`/`Themes`/`RequestDataValues` objects, plus `Mvc` delegate constructors), Spring Data repository target methods named by calls on repository interfaces, and public accessors of Spring Boot actuator/health response DTOs. `Class.getMethod` names on same-archive classes and Hibernate's validation-integrator lookup are kept by method name; the JDK's `MBeanServerBuilder` constructor remains a narrow one-off for `Class.newInstance`. Hibernate's ByteBuddy runtime-proxy provider is omitted because a native image cannot define classes, so Hibernate uses its no-proxy `BytecodeProvider`.
- A Spring expression, as in `@Value("#{user.name.toUpperCase()}")`, can call the methods of the JDK. The build reads the names in the expressions of a program, and keeps the methods and properties with these names on the public classes of the JDK that the program has, and the classes in `T(...)` and after `new`. It finds expressions in annotations, in the strings of a class that uses `org.springframework.expression`, and between `#{` and `}` in the `.properties`, `.yml`, `.yaml` and `.xml` files of the inputs. One that the program puts together, or that comes from outside, such as an environment variable, may name a method that is not kept. A method of the JDK that Spacebound cannot compile throws `UnsupportedOperationException` when an expression calls it.
- The value of `@Target` or `@Retention` can be read only if the program uses `ElementType` or `RetentionPolicy` itself. An annotation value that names a class outside the program throws `TypeNotPresentException` when it is read.
- The JDK's `java.xml` stack supports the verified baseline from [`beta-subset-v12.md`](beta-subset-v12.md): DOM parsing, SAX, XPath, identity Transformer, StAX and W3C XML Schema validation (`SchemaFactory`/`Schema`/`Validator`) with default and custom providers, plus English message resources (`scripts/check-xml.sh`). DTD validation, XInclude, catalogs, non-English XML messages and other XML APIs are not verified and may trap naming the method; `--no-default-jdk` rejects XML classes as unloaded.
- `java.util.logging` is the JDK's own. Its configuration comes from the properties that name one, or from the defaults of the JDK's `logging.properties`.
- `StackWalker` and `Throwable.getStackTrace` read the trace that the program keeps. They give no lambda or reflection frames, and `StackFrame.getMethodType` throws `UnsupportedOperationException`.
- The properties of the system describe the machine that the program runs on and the JDK it was built with.
- `Constructor.getParameterAnnotations` of an enum or a local class can have a different length than on the JVM.
- `getAnnotatedType` and its relatives are the JDK's own, and know every annotation on a type. A field or parameter whose class nothing else in the program uses throws `NoClassDefFoundError` when its type is asked for.
- `Proxy.getProxyClass` returns the shared proxy class for an interface list and rejects non-interfaces and repeated interfaces with `IllegalArgumentException`, like the JVM. Proxies with the same interfaces share a class, as on the JVM, but the number in its name can differ, and the class lists no declared methods or constructors.
- `MessageFormat`, `DecimalFormat`, `NumberFormat` and `ChoiceFormat` are the JDK's own classes, compact numbers such as `12K` included.
- The classes of `java.io` and the heap buffers of `java.nio` are the JDK's own. A program that asks for a charset by a name other than those of `StandardCharsets` has all of `java.base`: Windows, ISO, KOI8, UTF-32 and, on Linux, the common ones of East Asia. The others of the JDK, in `jdk.charsets`, come with them, and those that a `CharsetProvider` of the program brings. All of them add about 9 MB to a program at `-O0`.
- `System.out` and `System.err` are objects of the runtime. They can be compared, locked and passed on, as in `list.forEach(System.out::println)`. A call that takes an `OutputStream` accepts them, but they cannot be kept in a field of that type. The JDK's `PrintStream` is part of a program that makes one, or that calls a method such as `System.out.printf`.
- A file that the program does not close stays open until it exits. The JVM closes it when the stream or channel is collected.
- `StringBuffer` is a `StringBuilder` that locks its own monitor.
- `String`, the boxes and `Character` have the public methods of JDK 21, including the deprecated box constructors such as `new Integer(5)`, `Character.getName` and `Character.codePointOf` (over the JDK's `uniName.dat`), and `describeConstable`/`resolveConstantDesc`; `String` also has the legacy high-byte constructor and builder `compareTo`. `Matcher.hitEnd` and `requireEnd` can differ from the JVM where the JDK takes a shortcut.
- A serializable lambda compiles, but cannot be serialized.
- Virtual threads run on a thread of the system each, so a million of them need as much memory as a million threads. `Thread.getStackTrace` of another thread has no frames for native methods.
- `ResourceBundle` finds properties files, and the classes whose names start with a constant that the program passes to `getBundle`.
- `ManagementFactory` answers for the program itself: its uptime, properties, processors, threads and heap. Its heap is one pool with one collector, whose collections are counted but not timed; the most that the heap had is not known. The operating system's bean is the one of `com.sun.management`, with the memory, the files and the load of the processors. `HotSpotDiagnosticMXBean` has no options and writes no dumps. It measures the processor time of threads, but says that the times of their waiting and their memory are not supported. `getThreadInfo` and `dumpAllThreads` tell what a thread waits for and what it has locked, but not in which frame.
- A program ends when its last thread that is not a daemon does. Signals run the shutdown hooks, and `sun.misc.Signal` works, but `SIGQUIT` prints no threads.
- JDK `StackStreamFactory`/`StackFrameInfo` internals throw `UnsupportedOperationException` instead of walking JVM frames; the public `StackWalker` uses the runtime's trace instead.

## What is left

Historical Linux x86-64 measurement with local wrappers (not a supported target): at `-O0` each of the programs builds in about 25 seconds with 4 cores to an executable of about 73 MB, and in about 7 after a change to one class. The first runs in 0.13 seconds, against 0.4 on the JVM, and the second in 0.24, against 1.05. Current macOS arm64 verification is the `spring-boot` CI job running `scripts/check-boot.sh`.

- Aspects, `@Lazy` parameters and scoped proxies on interfaces of the JDK.
- `Package.getImplementationVersion`.

An abort of the runtime prints the calls that led to it, so a program that stops names what is missing.
