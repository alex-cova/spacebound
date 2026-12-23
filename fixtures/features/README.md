# `features.jar` — Java language / bytecode catalogue

Purpose-built input for exercising the Spacebound compiler against a broad slice of JVM bytecode produced by modern Java, without the 57k-class Spring Boot `test.jar`.

## Build

```sh
scripts/build-features-jar.sh
```

Produces `features.jar` at the repo root (`Main-Class: feature.Main`).

Parity gate (JVM vs native for `feature.Main`):

```sh
scripts/check-features.sh
```

## Entry points

| Main class | What it stresses |
|---|---|
| `feature.Main` | Full catalogue including float/double parity, cast conversions, wide returns, `pop2` stack drops, nestmate private calls, lambda edge refs, multi-dimensional and jagged arrays, every integer/long bitwise operator, full boolean operators (short-circuit and eager), `final` / `volatile` fields, if-else ladders, switches (incl. fall-through), heavy try/catch/finally, `System.arraycopy` + `clone`, `Thread` spawn/join, `java.util.concurrent.atomic`, file I/O (`java.io` + `java.nio.file`), loopback TCP sockets, plus the earlier language coverage |
| `feature.probe.JdkIoProbe` | Minimal socket connect smoke test as a separate entry root |
| `feature.probe.LambdaAltProbe` | `LambdaMetafactory.altMetafactory` via `Runnable & Serializable` |
| `feature.probe.MultiDimProbe` | `multianewarray` / multidimensional `new` |
| `feature.probe.WideLocalsProbe` | Many locals forcing `wide` load/store forms |
| `feature.probe.LongSwitchProbe` | `tableswitch` / `lookupswitch` on `long` in a dedicated method |

Run probes on the JVM:

```sh
java -cp features.jar feature.Main
java -cp features.jar feature.probe.MultiDimProbe
```

Spacebound may reject probe classes until those bytecode forms are implemented; they stay in the jar so ingestion and diagnostics can see them without pulling them in from `feature.Main`.

Spacebound now lowers `features.jar` end-to-end for `feature.Main`: `multianewarray`, `Integer`/`Objects`, record `ObjectMethods` + `SwitchBootstraps.typeSwitch`, enum/record bases, extended exception types, pthread `Thread`, atomics, `/tmp` file I/O, and loopback sockets.

**Still deferred or approximate:** `LambdaMetafactory.altMetafactory` (see `feature.probe.LambdaAltProbe`), reflection / class literals on application types, full JDK I/O (`java.nio.channels`, encodings beyond UTF-8 name), and parity on rare record vtable methods not reached from `feature.Main`.

## JVM options

- Compiled with `--release 21`.
- Assertions: `feature.Main` prints `assert-ok` when `-ea` is set (`java -ea -cp features.jar feature.Main`).