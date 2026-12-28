Java classes of Spacebound. Most replace JDK classes with the same names.

- The runtime has some classes in C, such as `String`, `Double` and `Matcher`,
  without all of their methods. A call of one that is missing goes to the static
  method of the same name in `StringMethods`, `DoubleMethods` and so on, which
  takes the object first. To add a method, declare it there; a new class also
  needs its name in `Sources/Analysis/RuntimeMethods.swift`.
- `javax/net/ssl` and the classes `System…` of `sun/security/ssl` put the TLS
  library of the system in place of the JDK's own implementation of TLS, for
  contexts without keys. `SystemContext` hands the others to the JDK's code.
- `java/util/concurrent/ThreadLocalRandom` keeps a generator for each thread
  without the fields of the JDK's `Thread`.
- `sun/util/resources/DateTexts` and `ZoneTexts` hold the names of dates and
  time zones, which `scripts/GenerateDateTexts.java` copies from a JDK. The
  classes next to them, and those in `sun/util/locale/provider`, give them to
  the JDK's own classes that format dates.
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

`runtime/classes` has them compiled. After a change, compile them again with
`scripts/build-runtime-classes.sh`.
