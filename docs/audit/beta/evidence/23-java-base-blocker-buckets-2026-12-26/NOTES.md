# Top java.base blocker buckets — 2026-12-26

Host: Darwin 27.3 arm64, Swift 6.4.4, Apple Clang 21.0.0.
Parity JDK: Corretto/Amazon 21.0.11 (`~/.sdkman/candidates/java/21.0.11-amzn`).
Phase 5 JDK 27: Corretto 27.0.1.1.4 (`SPACEBOUND_JDK27_HOME`).
Runtime ABI: 15; `scripts/build-runtime-classes.sh --check` reports `runtime/classes matches its sources` (`runtime-classes-check.txt`).
`swift test`: 151 tests in 34 suites passed (`swift-test.txt`). `version.txt` records the toolchain.

## What changed

- **Runtime-owned classes (the top MISSING bucket)**:
  - box constructors (`new Byte/Short/Integer/Long/Float/Double/Character`, including the String and Float(double) forms) allocate a fresh box and fill its value; the value/constable methods `describeConstable`/`resolveConstantDesc` match the JDK, with the JDK's `DynamicConstantDesc` forms for `Byte`/`Short`/`Character`.
  - `Character.getName` and `Character.codePointOf` use the JDK's `CharacterName` and `Character.UnicodeBlock` classes over the embedded `uniName.dat`.
  - `Object.<init>`, `InvocationTargetException(Throwable, String)`, `Runtime.gc`, and explicit-process `Runtime.exec` overloads (throwing `UnsupportedOperationException`) are wired.
- **Classloader and module layer**: assertion-status queries/setters, package-certificate/signers hooks, `retrieveDirectives`, parallel-capability reporting, `getNamedPackage`, `initSystemClassLoader`, and native library hooks; `ClassLoader.defineClass*` throw explicit `UnsupportedOperationException`. `ModuleLayer.parents`, `toString`, `empty` (including its empty configuration) now work; `defineModules*` throws explicitly. Class files in `apple/security` and previously left-out privileged actions are admitted; `JarURLConnection` uses the JDK class.
- **Native methods and platform hooks**: macOS mount table (`getfsstat`/`fsstatEntry`/`endfsstat`/`getmntonname`), Unix directory/xattr/dup/openat helpers, `Files.getFileStores`, `InetAddress.isReachable` via unprivileged ICMP, `jdk.net.hosts.file`, `UTIFileTypeDetector`, macOS path normalization, `IOUtil.randomBytes`, poll selectors, socket OOB, SDP explicit rejection, port range fallbacks, `Perf` direct-buffer replacement, `SystemProps$Raw` replacement, shutdown/security/finalizer/reference/stack-internal hooks, and macOS Keychain native stubs backed by an empty keychain view.
- **Compiled JDK paths**: `PlatformLogger` no longer stops; `sun/reflect/annotation` classes compile and run; Currency validation and `Formatter` symbol handling remain as before (`Formatter.getDecimalFormatSymbols` is still held back by the expected runtime-hook test).
- **Deliberate limits**: `Runtime.exec`/`ProcessBuilder.start`, `System.setIn/setOut/setErr`, JDK `StackStreamFactory`/`StackFrameInfo` internals, module service providers (`ServiceLoader.load(ModuleLayer, ...)` yields an empty iterator), and Keychain backends fail explicitly or return empty results; `ProcessHandle.info` has no process details. These are documented in `docs/spring.md` and `README.md`.

## Gates and probes

- `scripts/java-base-inventory.sh` ran all 18 suites with JDK 21 parity (`JAVA_HOME` explicitly the 21.0.11 JDK) and JDK 27 phase 5, then probed `java.base`: **VERIFIED 13,645, IMPLEMENTED_UNVERIFIED 33,553, MISSING 3, BLOCKED 0, WITHHELD 3,006, UNSUPPORTED_BY_DESIGN 12,770, abstract 3,942** (`inventory-summary.txt`; built from compiled 44,304 [11,918 verified], runtime 2,412 [1,510 verified], substituted 482 [217 verified]). The prior missing baseline was 227 methods on the same JDK; the 18-suite baseline in evidence 22 had 346 MISSING and 65 BLOCKED. Top blocker rows shrank from 44 to 2: stops 112→1, version gap 73→2, class-not-in-catalog 65→0, runtime-owned missing 62→0, native-unimplemented 59→0. See `probe.log`, `inventory-run.log`, `suites-run.txt`, and the individual suite logs.
- `scripts/check-javabase.sh` passes 9/9 programs (`ClassMetadata`, `HostLocale`, `OptionalReflection`, `ThreadCarrier`, `ApiGaps`, `VirtualThreadPaths`, the new `RuntimeApis`, `ModuleAccess`, `ConstantPoolProbe`) — see `check-javabase.txt`.
- Core, classes, streams, XML, serialization and Spring suites passed in the inventory run (suite logs copied beside this note); dedicated `check-javabase.txt` is preserved.
- Manual differential probes (`manual-probes.txt`): `ServiceLoader.load(ModuleLayer, ...)` empty iterator matches; `FileSystems.getDefault().getFileStores()` output matches; `jdk.net.hosts.file` resolution matches; native `Runtime.exec`/`ProcessBuilder.start` throw explicit `UnsupportedOperationException`.
- `scripts/check-opt-levels.sh javabase` passed at both `-O0` and `-O2` (`check-opt-levels-javabase.txt`).

## Remaining explicit gaps

- The inventory still shows the three remaining JDK 21 probe gaps: `Formatter.getDecimalFormatSymbols`, `MethodHandle$1.apply(LambdaForm)` (numbered anonymous-class collision with the compiler's replacement `MethodHandle`), and the preview descriptor `MethodHandles.memorySegmentViewVarHandle(ValueLayout)`.
- Runtime class generation from bytes, custom serialization hooks/`Externalizable`/JVM wire compatibility, XML DTD/XInclude/catalogs/localized XML, process execution/stream redirection, and PetClinic native startup (`SpringFactoriesLoader` naming `WebMvcWebApplicationTypeDeducer`) remain open as recorded in the v11 contract and earlier evidence.
