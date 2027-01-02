# Portability

The Beta supports macOS 26+ arm64 and Linux arm64 ([compatibility.md](compatibility.md)). The
compiler and generated binaries also build on Linux x86_64 and macOS x86_64, which the Beta does
not cover. The records below describe earlier ports to them. The release CI platform is macOS arm64; Linux CI
runs the same unit tests and portable parity gates on both architectures. The
Linux CI image uses Swift 6.2 because `spacebound swift` emits SwiftPM
static-library artifact bundles (SE-0482); the compiler itself still builds on
Swift 6.0+.

`spacebound swift` also builds universal macOS packages (`--universal`, arm64
and x86_64 XCFramework slices) and iOS packages (`--ios`, arm64 device plus
arm64/x86_64 simulator slices). Linux libraries are self-contained artifact
bundles: they need no `objcopy` on `PATH`, no linker-path `unsafeFlags`, and
work as path or versioned package dependencies.

## Linux arm64 and x86_64

The compiler and generated binaries build and run on Linux x86_64 and arm64.
The initial port was verified on Ubuntu 24.04 with a Swift 6.0 toolchain, Clang
17 and OpenJDK 21; current CI runs `swift:6.2-noble` for both runners (see
[Linux CI](#linux-ci)). Fixes needed for Linux were:

- `runtime/spacebound_runtime.c` (now several units, which get `_GNU_SOURCE` from
  `runtime/internal/common.h`): define `_GNU_SOURCE` before headers; include
  `<xlocale.h>` only on Apple; use glibc's 4/2/3-argument `fgetxattr`/
  `fsetxattr`/`fremovexattr`/`flistxattr` signatures on Linux; obtain the
  current thread stack with `pthread_getattr_np`/`pthread_attr_getstack`
  instead of the macOS-only `pthread_get_stackaddr_np`/
  `pthread_get_stacksize_np`; avoid identifier collisions with the predefined
  `unix`/`linux` macros; match header prototypes for `long long` box helpers.
- Linker flags: Linux needs `-lm` for generated `BigInteger`/`HashMap` math
  and uses `--gc-sections -s` instead of the Mach-O flags.
- Swift 6.0 compatibility: `Sources/Analysis/FrameworkRules.swift` builds an
  array from `superclassChain(...).dropFirst()` explicitly, and diagnostics
  write through a small POSIX `write(2)` helper (`Sources/Driver/
  StandardError.swift`) instead of the concurrency-unsafe imported `stderr`
  global.

Verified in the Apple-container Linux arm64 environment. This record is from
the original port (runtime ABI 15 and 162 tests at that time; the current suite
has 227 tests and the current ABI is printed by `spacebound version`):

```text
spacebound 0.1.0 (runtime ABI 15, target aarch64-unknown-linux-gnu)
hello --no-default-jdk: prints "hi", exit 0
scripts/check-phase4.sh: 7/7 ok
scripts/check-phase8.sh: all cache/parity checks ok
scripts/check-serialization.sh: ObjectStreams, SerializationHooks,
  SerializationLimits ok, SERIALIZATION PASSED
scripts/check-fwprobe.sh: 14/14 ok including proxyclass, FWPROBE PASSED
fixtures/spring Resolvers + Networks: native output matches the JVM
  (linux/compat.log)
```

The full `scripts/check-spring.sh` suite is not a Linux CI gate yet: an
earlier run before these fixes had macOS/Linux differences in `Cleaners` and
`Interfaces`; the resolver and network fixtures were rechecked on Linux after
the networking changes. Evidence for the checks above is in
[`docs/audit/beta/evidence/26-goals-2026-12-27/linux/`](audit/beta/evidence/26-goals-2026-12-27/linux/).

Linux tests use `LANG=C.UTF-8` so JVM `stdout.encoding` matches the UTF-8
output of the runtime; on a POSIX/C locale the JVM replaces non-ASCII text
with `?` while the native runtime writes UTF-8. At the time of that port, a
clean copy of the tree without macOS `.build` artifacts passed `swift test` on
Linux: **162 tests, status 0** (log in
[`docs/audit/beta/evidence/26-goals-2026-12-27/linux/swift-test.log`](audit/beta/evidence/26-goals-2026-12-27/linux/swift-test.log)).
Tests that shell out to `.build/debug/spacebound` skip when that path is not
built, which is the normal fresh-checkout case.

## macOS x86_64

The Swift package cross-builds for `x86_64-apple-macosx26.0`:

```sh
swift build --triple x86_64-apple-macosx26.0 -c release
```

The resulting `spacebound` binary is Mach-O x86_64, reports the same ABI and
versions, and runs under Rosetta 2 (`arch -x86_64`). Building a Java program
with an x86_64-targeting Clang wrapper produced a Mach-O x86_64 executable
that runs under Rosetta and prints the same output (`hi`, exit 0). The C
runtime's GC spill code already has an x86_64 implementation in
`runtime/sb_gc.h`.

## Linux CI

A Linux CI job (`.github/workflows/linux.yml`) builds and tests Ubuntu 24.04
with the `swift:6.2-noble` image and OpenJDK 21 on x86_64 and arm64, running
the unit tests plus `check-phase4.sh`, `check-phase8.sh`,
`check-serialization.sh`, `check-fwprobe.sh`, `check-long-names.sh`,
`check-features.sh` and `check-swift.sh`. The macOS workflows remain the
release gates.
