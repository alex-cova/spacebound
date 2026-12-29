# Post-freeze gap closure — 2026-12-29

Scope: the Swift interop and tooling/coverage gaps listed after v12. No frozen
contract file was edited.

## Tooling and coverage

- `scripts/check-features.sh` now passes on the contract JDK 21 (`ok features
  (exit 0)`), checks that JDK 21 is the active JDK, and is part of `scripts/ci.sh`
  and the Linux portable gates. The old statement that it still fails is gone
  from README; the frozen v7/v10/v11/v12 files remain historical.
- Tests that read the absent root `test.jar` use Swift Testing's visible
  `.enabled(if:)` trait instead of silently returning. `check-phase6.sh` still
  reports `SKIP fulljar` when the file is absent; full-jar runs remain opt-in.
- `scripts/fetch-spring-jars.sh` downloads the pinned Maven Central Spring
  7.0.12, commons-logging 1.3.5, jspecify 1.0.1 and AspectJ 1.9.25 jars and
  verifies their published SHA-1. `scripts/spring-inventory.sh` reports the
  fetch command when invoked with no jar directory.
- `scripts/check-phase5.sh` now runs on JDK 21 (and newer). The internal-API
  AccessHook fixture compiles against `fixtures/phase5/access-stub`, so JDK 27
  is no longer required. `ci.sh`, `check-opt-levels.sh`, `java-base-inventory.sh`
  and the GitHub workflow no longer require/skip JDK 27.
- Historical Linux-wrapper numbers in `docs/compiler-performance.md` and
  `docs/java-base-roadmap.md` are explicitly labelled pre-freeze historical,
  not current supported-platform measurements.

## Swift packaging

- `spacebound swift` accepts `--lib` (`spacebound lib` metadata) and resolves
  exported classes/types from precompiled archives; combined Swift archives
  include dependency archives. `--target` is also accepted by `spacebound lib`
  and `spacebound build`.
- Linux internal symbols are marked hidden in generated LLVM modules and the
  runtime/launcher; the supporting C symbols are default-visible, and
  `linkLibrary` uses `ld -r --localize-hidden` instead of `objcopy`. The Linux
  package is a self-contained SwiftPM static-library `.artifactbundle`
  (SE-0482) with no `.unsafeFlags` linker paths.
- `--universal` emits a `macos-arm64_x86_64` XCFramework slice built with
  `lipo`; both arm64 and x86_64 slices compile and link.
- `--ios` emits `ios-arm64` and `ios-arm64_x86_64-simulator` slices. The iOS
  simulator app built and linked with the generated package. Runtime C gained
  iOS guards for `getentropy`/`arc4random_buf`, `libproc`, and `/proc`/sysctl
  process introspection.

## Swift interop

- Functional interfaces accept Swift closures (overloads generated for SAM
  methods) through a native callback proxy.
- Multi-method interfaces can be implemented by a Swift object conforming to a
  generated `...ProtocolDelegate`; Java calls arrive through the same native
  callback path. Interface default methods are requirements of the delegate
  protocol in this increment, so Swift supplies their behavior.
- Generic signatures are parsed from class/method/field `Signature` attributes
  and rendered as Swift generic classes/methods where sound (`Box<T>`,
  `Box<String>`, generic methods). Raw/JDK generic uses remain erased to avoid
  unsound JVM/Swift type constraints; method type parameters that shadow class
  parameters are renamed; variables repeated across parameters fall back to the
  erased signature so raw Java calls still compile.
- Waiting methods generate `async throws` overloads that run the sync call on a
  GCD worker thread and resume a checked continuation. (Call `await` from an
  async Swift context; top-level script code in Swift 5 mode prefers the sync
  overload.)

- Concrete non-final, non-abstract Java classes can be implemented in Swift: a
  generated Java subclass overrides the class's declared public/protected
  methods and forwards to a native handler proxy backed by a Swift
  `...SubclassDelegate`. Static `withDelegate` factories mirror public
  constructors.
- Native callback contexts are allocated as GC-managed native objects and
  released when the Java proxy is collected; verified by a Swift `deinit`
  counter with forced Java collections.

## Verified in this workspace

- `swift test` — all test targets passed (227 tests across the test runs; visible skips for absent test.jar).
- `scripts/check-features.sh` — passed under JDK 21.
- Release `swift build -c release` and `SPACEBOUND=.build/release/spacebound scripts/check-swift.sh` — passed.
- `scripts/check-phase5.sh` — passed under JDK 21.
- `scripts/check-swift.sh` — passed: existing JVM parity/gc/threads/example plus
  advanced closures/delegates/generics/async, `--lib`, universal macOS package,
  iOS simulator package build, and full iOS device+simulator XCFramework shape.
- Linux consumer package execution was not run in this macOS workspace (Docker
  daemon unavailable); the code path is exercised by SwiftPM on Linux CI with
  Swift 6.2 in `.github/workflows/linux.yml`.

## Known remaining limits

- Abstract and final Java classes implemented in Swift are not supported.
- Overriding methods inherited only from JDK superclasses (including
  `Object`) is not supported yet; methods from input superclasses are included.
