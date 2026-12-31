# Bugs found and fixed

"Covered by" names what fails if the bug comes back. The JDK version bugs show only when the core set runs on that
version: `SPACEBOUND_HAPPY_JDK=<home> scripts/check-happy.py`. CI runs JDK 21 only, so **CI does not guard them**.

## Reading the JDK

| Sev | Bug and cause | Fix | Covered by |
|---|---|---|---|
| P0 | `canProvide` and `isOutsideModules` used `try?`, so an unreadable class counted as absent and could be compiled into a `NoClassDefFoundError` | The catalog records load failures and the build stops | `PlatformCatalogTests.aClassThatCannotBeReadIsNotAbsent` |
| P1 | Reachability's `try?` did the same for a damaged class | The same record is checked after reachability | the same test, for the record; the path through the build has no test of its own |
| P2 | Cache identity did not cover `lib/modules` | `platformKeyParts` | `PlatformCatalogTests.aRewrittenImageChangesTheCacheKey` |
| P2 | A missing module was not named | `absentModule(of:)` and a warning | `PlatformCatalogTests.namesTheModuleThatAJDKLacks` |
| P2 | Tests returned early without `jmods` and counted as passed | They use either source and `#require` a JDK | the tests themselves |

## JDK 22 to 27

All were there with `jmods` too.

| JDK | Failure | Cause and fix |
|---|---|---|
| 22+ | `Console.istty`, `FileInputStream.isRegularFile0`, `UnixFileDispatcherImpl.available0` and `isOther0` had no implementation | New natives, now in the runtime |
| 22+ | `ReferenceQueue` failed on `Continuation.pin` or `ContinuationSupport.pinIfSupported` | Virtual-thread pinning has no meaning here; no-ops |
| 22+ | `ForkJoinPool` reached `currentCarrierThread` | A thread is its own carrier |
| 22+ | Wrong reflection message for a receiver of another class | The message follows the JDK's release |
| 22–24 | `Striped64` could not make its `VarHandle` for `Thread.threadLocalRandomProbe` | The runtime's `Thread` has a place for it |
| 24+ | `ThreadLocal` uses accessor methods of `Thread` | Added in `ThreadMethods` |
| 24+ | `ForkJoinWorkerThread` asked for field offsets of `Thread` | The runtime gives them |
| 25+ | `TerminatingThreadLocal.REGISTRY` changed type, so a replacement compiled with 21 did not link | The whole class is Spacebound's |
| 25+ | `TimeZone.getTimeZone` warns with `System.err.printf` | A formatting call of the JDK brings in the JDK's `PrintStream` |
| 25+ | Calendar names compare with `LocaleProviderAdapter.Type.FALLBACK` | Added to the replacement enum |
| 25+ | New `JavaLangAccess` methods (`countNonZeroAscii`, the `unchecked…` family) | Runtime implementations |
| 26+ | `ReflectionFactory.copyMethod`, `copyConstructor`; `Utils.checkNonNegativeArgument` | Runtime implementations |
| 26+ | `InternalError: null property: stdin.encoding` | The property is set from JDK 25 on |
| 27 | Builds that reached localized date patterns failed: they come from a new provider class | The adapter returns the JDK's own provider; `runtime/stubs` lets JDK 21 compile the reference |
| 22+ | `StackWalker.Option.DROP_METHOD_INFO` was missing, which broke TLS | A JDK 22 variant of the replacement |
| 22+ | `Character`, case mapping and combining classes answered as Unicode 15.0 | Generated changes per release, `sb_unicode_newer.h` |
| 22+ | Packages added, moved or removed had JDK 21's modules | `sb_packages_newer.h` |
| 23+ | `java.security` could not be read through `java.nio` | `java.nio` serves the JDK's own files |
| 24+ | `Currency` and time zone data were asked for by anonymous classes that are gone | The outer classes are readers too |
| 24+ | Further `JavaLangAccess` methods (`concat`, the `OrThrow` family, `countPositives`, `bytesCompatible`) | Java or runtime implementations |
| 25+ | `ScopedValue`, final in 25, did not build | Its container runs the operation; bindings and cache are per thread |
| 24+ | Interrupting a thread did not wake blocked I/O | A JDK 24 variant calls `postInterrupt` |
| 25+ | TLS failed on `DHasKEM`, on `PKCS9Attribute` and on a method reference to a native in `Net` | The provider table is scanned; the class is kept; the method is answered |
| 26+ | `AESCrypt` was renamed, so AES counter mode did not build | A JDK 26 variant |
| 27 | New `Thread` constructor, `MimeTable.getDefaultTable`, `nativeThreadID`, `CharSequence.getChars` on a `String` | Runtime implementations |
| 27 | `Parameter.toString` changed | The runtime follows the release |
| 22+ | A thread blocked reading a pipe stayed blocked when interrupted: JDK 22 made the descriptor blocking, and the runtime's read began again after a signal | Channel reads and writes report "interrupted", as the JDK's natives do |
| 24+ | `java.security` was still not found: `Security` resolves its real path first | `realpath` knows the JDK's own files |
| 24 | Packages had JDK 25's modules | The table has a step for 24 |

## Found on the way, in JDK 21 builds too

| Sev | Defect | Fix | Regression |
|---|---|---|---|
| P1 | `Files.writeString` replaced what the charset cannot encode, and `Files.readString` replaced bytes it cannot decode, where the JVM throws. It is in `main` | Both go through a new encoder or decoder, which reports | `fixtures/core/src/TextFiles.java` |

Not followed: on JDK 21, `Files.readString` with UTF-16 returns a string of the wrong length for text beyond
Latin-1. Spacebound returns the text.

Left as they are: a reflected member that is "copied" on JDK 26+ is the same object, so `setAccessible` on it
reaches every holder.
