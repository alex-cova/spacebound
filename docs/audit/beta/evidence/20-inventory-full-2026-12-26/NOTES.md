# Full java.base inventory — 2026-12-26 (17 suites, macOS arm64)

This supersedes the partial 14-suite note in `../19-inventory-2026-12-26/`.
After fixing the two host/JDK-specific Spring fixture mismatches and the
`check-https.sh` hang, the missing suites were run with coverage and the
inventory report was regenerated over all 17 coverage files:

`jvm`, `core`, `xml`, `serialization`, `spring`, `reflection`, `phase9`,
`classes`, `streams`, `gc`, `v9`, `fwprobe`, `phase6`, `enums`, `https`,
`phase4`, `phase5`.

## Fixes verified

- `Interfaces`: `NetworkInterfaceMethods.getByInetAddress0` now matches a
  link-local IPv6 address by its scope interface index when two interfaces
  share the same address (awdl0/llw0). The fixture compares hardware-address
  presence/length (`hw:6`/`none`) rather than host-virtualized MAC bytes,
  which macOS privacy virtualizes differently from the JVM.
- `Management`: fixture retains a 4 MB array before sampling heap usage
  because some JDK 21 builds report `heap.used == 0` until enough allocation;
  JVM and native now both report `true true true`.
- `check-https.sh`: the plain HTTP server now answers an unexpected TLS
  ClientHello with HTTP 400 and closes immediately (the JDK `HttpServer`
  waited forever for a request line, leaving the JVM HTTPS client blocked in
  `SSLSocketImpl.startHandshake`). The script also wraps each client run in a
  60 s watchdog so a future hang cannot block the inventory again.

Verified gates:

- `SPACEBOUND=.build/release/spacebound scripts/check-spring.sh` ->
  `SPRING PASSED` (`spring-pass.log`).
- `scripts/check-https.sh` -> `ok HttpsRequests`,
  `ok HttpsRequests-gc-stress` (`https.log`).
- `scripts/check-phase5.sh` under JDK 27 -> all `ok` (`phase5.log`).
- `scripts/java-base-inventory.sh` now includes `phase5` automatically when
  `SPACEBOUND_JDK27_HOME` is set.

## Regenerated report

`python3 scripts/java-base-inventory.py ... --out docs` output
(`inventory-summary.txt`):

- methods with code/native: 62,977; abstract: 3,942
- VERIFIED 13,087; IMPLEMENTED_UNVERIFIED 33,288; MISSING 2,380;
  BLOCKED 2,754; UNSUPPORTED_BY_DESIGN 11,468
- built from compiled 43,979 (11,660 verified), runtime 2,003 (1,245
  verified), substituted 393 (182 verified)

The regenerated `docs/java-base-inventory.tsv`, `docs/java-base-blockers.tsv`
and `docs/java-base-packages.tsv` include this full 17-suite run.
