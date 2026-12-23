# 03 — Compiler correctness audit

Silent miscompilation of supported behavior is a release blocker. Reproduction commands use `.build/release/spacebound` and JDK 21 unless noted. Full logs: `evidence/03-differential/`.

## Differential method

1. `javac --release 17|21|25`
2. Run on the matching JVM; capture stdout/stderr/exit
3. `spacebound build` (`--no-default-jdk` unless the probe needs admit)
4. Run native binary
5. Diff. Identity hashes were not normalized because intern probes matched.

## Silent mismatches (compiled and ran)

### B1 `bastore` narrowing
Patched `BastoreInspect.class` (`i2b` → `nop`) so the stack value is 256.

```
java -cp /tmp/sb-audit-rt/BastoreRaw BastoreInspect   # prints 0
spacebound build ... --no-default-jdk
./bastore.native                                      # prints 256
```

Codegen stores truncated `i32` with no 8-bit narrow (`Codegen.swift` ~4411). Runtime comment says bastore truncates into an i32 slot.

### B2 `String.concat(null)`
JVM: `concat-npe`. Native: `concat=xnull`. Runtime `spacebound_string_concat` substitutes `"null"`.

### B3 `String.format`
JVM: `fmt=x` / `fmt2=a-7`. Native: `fmt=%s` / `fmt2=%s-%d`. `spacebound_string_format0` returns the format object.

### B4 `System.err`
JVM stderr `on-err`. Native stdout includes `on-err`, stderr empty. `System.out`/`err`/`in` all push 0; println writes stdout.

### B5 `synchronized`
JVM `counter=200000`. Native `counter=100000`. `monitorenter`/`monitorexit` only pop.

### B6 Worker `currentThread`
JVM `sameAsMain=false`. Native `sameAsMain=true`. `spacebound_current_thread` returns the main thread object.

### B7 `ServerSocket` port
`new ServerSocket(18081).getLocalPort()`: JVM `18081`, native `60261`. Ephemeral ports assigned.

### B8 User exception messages
`AppEx extends RuntimeException` with `"user-msg"`: native `getMessage()` is `null`. Builtin `RuntimeException("rt-msg")` kept the message. `spacebound_exception_get_message` returns pending message for non-builtin metas.

### Assertions
`java -ea`: JVM `desired=true` / `assert-failed=boom`. Native `desired=false` / `assert-passed`.

### features.jar thread id
`--no-default-jdk` build of `feature.Main`: only stdout diff `thr:tid 1` vs `3`.

### Float/double formatting
`println(1.0f/3.0f)`: JVM `0.33333334`, native `0.333333343`.

## Crashes

| Program | JVM | Native |
|---|---|---|
| `Recursion` infinite recurse | `StackOverflowError`, exit 0 after catch | exit -11 after `fib=55` |
| `ConcatFloat` / `FloatDivPrint` | prints values | exit 139, empty or partial stdout |
| `Modern` records | prints record | abort: `virtual call reached a method omitted from this closed image`, exit -6 |
| `AtomicCas` | `ai=200000` then prints AtomicLong class | `ai=109503` then NPE at `al.getClass()` |

## Rejects that are acceptable if documented

Explicit diagnostics (exit 1): `altMetafactory`, MethodHandle lookup, `new String`, `Integer.valueOf` on app builds, `ArrayList` without a complete admit closure, `wait`/`notify`, truncated inputs, missing main, missing dep.

Unacceptable rejects relative to README: default admit of `ArrayList`/`HashMap`/`Thread` on current JDKs; `File.exists`; `new RuntimeException` in some programs.

## Driver / JDK probes

| Probe | Result |
|---|---|
| Hello `--no-default-jdk` | MATCH |
| Hello default admit + `--jdk` 21 | MATCH; stats show 18 JDK classes compiled for Hello |
| Hello default admit + Temurin 25 | REJECT no jmods |
| `--lib` + `CollectionsApp` | REJECT `new ArrayList` no implementation |
| `--admit java.util.logging.Logger` | REJECT not in `java.base.jmod` |
| `--admit java.lang.String` + Hello | build exit 0 |
| `Objects.equals` `--no-default-jdk` | MATCH |
| Static app `<clinit>` | MATCH |
| Duplicate class dirs | build succeeds, keeps first, prints `two` was not used (`native` printed `one`) |

## Phase scripts vs independent probes

Phase4/5/7 can pass on a suitable JDK while independent probes still find silent bugs those fixtures do not cover (`concat(null)`, `format`, `err`, bastore, sockets, records, float concat).

## Correctness conclusion

The compiler is not correct enough for Beta. Several failures are silent wrong answers, not diagnostics.
