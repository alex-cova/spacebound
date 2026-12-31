Java classes of Spacebound. Most replace JDK classes with the same names.

- The runtime has some classes in C, such as `String`, `Double` and `Thread`,
  without all of their methods. A call of one that is missing goes to the static
  method of the same name in `StringMethods`, `DoubleMethods` and so on, which
  takes the object first. To add a method, declare it there; a new class also
  needs its name in `Sources/Analysis/RuntimeMethods.swift`.
- `sun/security/ssl/TrustStoreManager` trusts the certificates that the program holds, those of the
  `cacerts` of the JDK that built it. The rest of TLS is the JDK's own.
- `com/sun/crypto/provider/CounterModeMethods` hands the loop of AES in counter mode to the runtime.
- `java/util/concurrent/ThreadLocalRandom` keeps a generator for each thread
  without the fields of the JDK's `Thread`.
- The classes in `sun/util/resources` and `sun/util/locale/provider` give the
  JDK's own classes the texts of a language, such as the names of months, time
  zones and currencies. `scripts/GenerateLanguages.java` copies these from a JDK
  to `runtime/languages`.
- `java/lang/StackWalker` walks over the trace of an exception, because there
  are no frames of a JVM.
- `jdk/internal/misc/InnocuousThread` is a thread of the runtime, for the helpers
  of the JDK.
- `java/lang/invoke/MethodHandle` and `MethodHandles` call members through
  reflection and combine calls with objects. The JDK makes classes for that.
- `java/lang/VirtualThread`, `jdk/internal/vm/ThreadContainer` and
  `jdk/internal/misc/Signal` stand for parts of the JVM.
- `java/time/chrono/HijrahChronologyMethods` replaces a method of the JDK's
  class of that name without the suffix.
- The others are small versions of classes that need security providers, tables
  of Unicode or files of a JDK. They hold what reading a certificate needs.

`runtime/stubs` declares classes of newer JDKs that these sources name. They are
only compiled against.

`runtime/classes` has them compiled. After a change, compile them again with
`scripts/build-runtime-classes.sh`.

A class that newer JDKs need another way goes to `runtime/classes/jdk<release>`,
which `replacementClass` reads for that release and newer. `runtime/java26` holds
such sources for JDK 26, and the build script makes JDK 22's `StackWalker` from
the one here.
