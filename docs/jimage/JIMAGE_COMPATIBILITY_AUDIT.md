# JIMAGE compatibility audit

State before the work, at commit 11728b3, on macOS arm64. "Read" means found by reading the code; "run" means
reproduced.

## Where the compiler needed JMODs

| Place | Use |
|---|---|
| `ClassFile/Jmod.swift` | The only loader of platform classes |
| `Driver/OpenJDK.swift` | On-demand classes, admission, hierarchy shells, data files, class resources |
| `Driver/Inventory.swift` | `jdk-inventory` |
| `BuildRecord.swift`, `Pack.swift`, `ReachabilityCache.swift`, `Build.swift` | Cache identity of the JDK |
| Gate scripts, `check-happy.py`, unit-test helpers, README | Required `jmods/java.base.jmod` |

The compiler reads no `module-info.class`. The runtime has its own package-to-module table in C.

## JMODs against the runtime image

Measured on Oracle 21 and 26 and Corretto 27:

- Every `classes/` entry of the JMODs is in the image.
- Bytes differ only in the four `java/lang/invoke/*$Holder` classes, `jdk/internal/module/SystemModulesMap`, on 27
  the `module-info` files, and on 27 the native launcher resource of `jdk.jpackage`. `jlink` makes these anew or
  signs them again.
- Only the image has the generated `BoundMethodHandle$Species_*` and `SystemModules$*` classes, in withheld packages.
- The `conf/` and `lib/` data files that the compiler reads are in the JDK's directory with the same bytes.
- Images of JDK 21 to 26 are format 1.0; JDK 27 is 1.1, which adds preview flags.

## Findings

| Severity | Finding | How found |
|---|---|---|
| P0 | A JDK class that failed to read counted as absent (`try?` in `canProvide` and `isOutsideModules`) | read |
| P1 | Reachability took a class that failed to load for a missing one | read |
| P1 | No build against a JDK without `jmods` | run |
| P1 | Default builds failed on JDK 22 to 27, with `jmods` too, although the README claimed 21 to 27 | run |
| P2 | Cache identity did not cover `lib/modules` | read |
| P2 | Tests that needed `jmods` passed without running when the JDK had none | read |
| P2 | A module that the JDK did not have was not named | read |
| Risk | The JDK's `OS_NAME` was never compared with `--target` | read |

Baseline of the core set of `check-happy.py` (17 programs) before any change:

| JDK | Result |
|---|---|
| 21 | passed |
| 22 | 2 failed |
| 24, 25, 26, 27 | 7 failed each |
