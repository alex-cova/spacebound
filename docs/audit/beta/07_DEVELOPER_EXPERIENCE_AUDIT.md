# 07 — Developer experience audit

Evidence: `evidence/06-dx/dx-run.txt`, `evidence/00-environment/`.

## README install

```
git clone https://github.com/alex-cova/spacebound-compiler.git
```

HTTP 404 on 2026-12-23. This tree is not a git checkout.

`swift build -c release` works here (27 s cold). README says Java is only needed for fixture scripts; default `spacebound build` needs a JDK with `jmods`.

## Quick start on this host

Default `JAVA_HOME` Temurin 25.0.5.1, no jmods:

```
spacebound build hello.jar -o hello
```

Exit 1: `--jdk did not contain jmods/java.base.jmod`.

`--no-default-jdk`: build 0, prints `hello-dx`, run 0. Native binary links only `libSystem`; no JVM at run time.

`--jdk` pointing at 21.0.11-oracle: build 0, run 0.

JDK is required at compile time for default admit. Not required at run time for the Hello binary.

## CLI

- Help matches the implemented subcommands.
- Exit 2: missing subcommand, `build` with no inputs, unknown command.
- Exit 1: compile/jmod errors, unsupported bootstrap.
- Exit 0: success. `--jobs 0` also exited 0 on Hello `--no-default-jdk` (accepted).
- Unsupported bytecode diagnostic names class, method, descriptor, offset (`LambdaAltProbe` @0).

## Docs

README links four missing files under `docs/`. This audit created `docs/audit/beta/` only.

## Getting-started defects

1. Install URL 404.
2. Quick-start fails on the host default JDK.
3. Default admit does not deliver working `ArrayList` on JDK 21.
4. `swift test` fails without `test.jar`.
5. No LICENSE.
