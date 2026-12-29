# Known gaps

What the listed gaps did when each was probed against JDK 21 on macOS arm64, 2026-12-29, at `origin/main` c728d85.
A probe is one small program compared with the JVM, so "matches" covers only what it called.

## Already matched before this work

`BigInteger` random and prime numbers, `SHA1PRNG`, `AsynchronousFileChannel`, `DatagramChannel` with a `Selector`
(so the "unsupported" row of the v12 subset is out of date), `Object.clone` of the collections tried, number and date
formatting for `nl`, `ru`, `ar`, `hi`, `tr` and `th`, the speed of repeated `Matcher.find` (200,000 matches in 20 ms),
`loadLibrary` of a missing library, `dumpAllThreads` having frames. `SecureDirectoryStream` is not offered by the JVM on
macOS either.

## Fixed in phase 1

| Gap | Checked by |
|---|---|
| Case rules of `tr`, `az` and `lt` | `CaseMapping` |
| An interrupt did not close a blocked channel or wake a selector | `Interrupts` |
| `Files.probeContentType` aborted | `LibraryGaps` |
| `NumberFormat` and `DecimalFormatSymbols.getAvailableLocales` failed to link | `LibraryGaps` |
| `Package.isSealed` was false for a sealed jar | `Sealing` |
| XML signatures failed to build | `XmlSignatures` |

All are programs of `fixtures/javabase`, run by `scripts/check-javabase.sh`. Linux has not been run.

## Confirmed and open

| Gap | Phase |
|---|---|
| TLS 1.3, TLS servers, client certificates, `SSLEngine` tasks | 2 |
| `WatchService`, extended attributes, `ExtendedOpenOption.DIRECT` | 3 |
| `ftp` and `mailto` URLs; `isReachable` of a local address is false | 3 |
| `Pattern.CANON_EQ`; more than 63 groups | 4 |
| Heap maximum, `HotSpotDiagnosticMXBean` options, `jar:` resource URLs, `MethodHandle.describeConstable` | 5 |
| `toLowerCase()` and `toUpperCase()` ignore a Turkish, Azeri or Lithuanian default locale | not planned yet |

## Not probed yet

Digest authentication, `javax.net.ssl.trustStore` over a real connection, `StackStreamFactory` internals,
`findNative`, the size of `getDisplayName` tables.
