# Checking a change

Spacebound compiles Java to native programs. The gates in `scripts/` compare
those programs with the JVM. `scripts/ci.sh` runs them all and takes more than
half an hour, so do not use it to check each edit.

1. **After each edit** to the compiler or the runtime, run
   `scripts/check-happy.py`, with the area you are changing:
   `scripts/check-happy.py gc`. It builds the compiler and compares a few
   ordinary programs with the JVM, in well under a minute for most edits.
   `--list` shows the areas, and `--changed` picks them from the changed
   files. That narrows this check only, not the gates below.
2. **Before calling work finished**, run `swift test` and the gates of what you
   changed:

   | Change | Gates |
   |---|---|
   | Bytecode, arithmetic, verifier | `check-jvm.sh`, `check-phase4.sh`, `check-phase5.sh` |
   | `java.lang`, collections, concurrency | `check-core.sh`, `check-javabase.sh` |
   | Reflection, annotations, proxies | `check-reflection.sh`, `check-fwprobe.sh`, `check-phase6.sh` |
   | Garbage collector, `runtime/` | `check-gc.sh`, `check-core.sh` |
   | Caches, parallel builds, `watch` | `check-phase8.sh`, `check-watch.sh` |
   | Libraries, packs, Swift | `check-phase7.sh`, `check-packs.sh`, `check-swift.sh` |
   | Spring AOT, reachability metadata | `check-spring-aot.sh`, `check-boot.sh`, `check-nested-jars.sh` |
   | Streams, XML, serialization, enums, `Class` | `check-streams.sh`, `check-xml.sh`, `check-serialization.sh`, `check-enums.sh`, `check-classes.sh` |

3. Leave `scripts/ci.sh`, `check-spring.sh` and `check-opt-levels.sh` to CI
   unless asked, or unless the change is about what they test.

The gates need `java` and `javac` of a JDK 21 with `jmods` on `PATH`;
`check-happy.py` finds one itself.

Report what ran. A pass of `check-happy.py` is a happy-path pass, not "all tests
pass".
