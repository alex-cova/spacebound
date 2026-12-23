# Environment snapshot notes

Captured 2026-12-23T02:31Z on the audit host. Raw logs: `snapshot.txt`, `pre-rebuild-and-integrity.txt`, `github-url.txt`.

## Host

- Darwin 27.3.0, macOS 27.3 (26C62), arm64, Apple M5 Max, 18 CPUs, 64 GiB RAM
- Swift 6.4.4, Apple clang 21.0.0
- PATH `java`/`javac`: Temurin 25.0.5.1 (`/usr/bin/java` → java.home `/Users/alex/.sdkman/candidates/java/25.0.5.1+2-tem`)
- `JAVA_HOME=/Users/alex/.sdkman/candidates/java/current` resolves to the same Temurin 25.0.5.1
- Temurin 25.0.5.1 has **no** `jmods/` directory
- `/usr/libexec/java_home` cannot locate a Java Runtime (exit 1)

## JDKs with jmods (sdkman)

- 21.0.11-oracle
- 26.0.1-oracle
- 27.0.0.0-amzn
- 27.0.1.0+10-amzn

## JDKs without jmods

- 25.0.4.1+1-tem, 25.0.5.0+8-tem, 25.0.5.1+2-tem, `current`

## Other tools

- GraalVM / `native-image`: not installed
- Maven: not installed
- Gradle 9.9.4: present
- Python 3.15.3, git 2.54.0, otool, nm, `/usr/bin/time`

## Checkout gaps

- No `.git`, no LICENSE, no `.github`
- `test.jar` absent
- `features.jar` present
- README-linked docs absent: `docs/fixture-analysis.md`, `docs/roadmap-test-jar.md`, `docs/spring-boot-execution.md`, `docs/jdk-scope-ledger.md`
- `docs/` did not exist before this audit; this audit created `docs/audit/beta/`
- Pre-existing `.build/debug/spacebound` (2026-12-22 17:16), no release binary
- README install URL `https://github.com/alex-cova/spacebound-compiler.git` returned HTTP 404

## Tests (source count, not execution)

- 71 `@Test` methods under `Tests/`
- `ParserTests` loads `test.jar` and does not skip when missing
