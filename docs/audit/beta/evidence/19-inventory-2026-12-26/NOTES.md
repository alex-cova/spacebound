> **Superseded:** the full 17-suite inventory including `spring`, `https` and `phase5` is in
> [`../20-inventory-full-2026-12-26/`](../20-inventory-full-2026-12-26/). This earlier
> 14-suite run is kept for history.

# java.base inventory regeneration — 2026-12-26

Host: macOS arm64, Swift 6.4.4, JDK 21.0.11-amzn (has jmods).

Command was run with the new suites included:

```
scripts/java-base-inventory.sh jvm core xml serialization reflection phase9 \
  classes streams gc v9 fwprobe phase6 enums https phase4
```

Completed suites (14): `jvm`, `core`, `xml`, `serialization`, `reflection`,
`phase9`, `classes`, `streams`, `gc`, `v9`, `fwprobe`, `phase6`, `enums`,
`phase4`. `phase4` was re-run after the `https` run hung; its coverage is in
`/tmp/spacebound-java-base/phase4.coverage`.

Excluded in this local run:

- `spring` — local `check-spring.sh` has two host/JDK-specific mismatches
  (`Interfaces` hardware address on macOS 27.3 and `Management` heap-used on
  the local JDK 21.0.11 JVM); all other Spring fixtures passed, and the
  `Bundles` regression found during the java.xml work was fixed.
- `https` — `scripts/check-https.sh` started its JVM server/client but both
  sat idle for 31 minutes; the run was terminated to avoid blocking the other
  suites. This suite is not part of the regenerated coverage.
- `phase5` — needs JDK 27 on `PATH` / `SPACEBOUND_JDK27_HOME`; not in the
  script's default list and not included in this run.

Then the probe and report were run manually over the 14 coverage files:

```
.build/release/spacebound jdk-inventory --jdk "$JAVA_HOME" --probe \
  --module java.base --stats-json /tmp/spacebound-java-base/probe.json
python3 scripts/java-base-inventory.py /tmp/spacebound-java-base/probe.json \
  /tmp/spacebound-java-base/*.coverage --out docs
```

Result (`inventory-summary.txt`): 62,977 methods with code/native, 3,942
abstract: VERIFIED 4,228, IMPLEMENTED_UNVERIFIED 42,135, MISSING 2,384,
BLOCKED 2,761, UNSUPPORTED_BY_DESIGN 11,469. Built from compiled 43,968
(3,541 verified), runtime 2,002 (653 verified), substituted 393 (34 verified).

The counts are lower than the historical 15-suite table in
`docs/java-base-roadmap.md` because `spring`, `https` and `phase5` coverage
are missing from this local run and the host JDK is 21.0.11-amzn rather than
the older Corretto 21.0.13.1 baseline. The new verified coverage from `core`,
`xml` and `serialization` is included in the regenerated TSVs. The warning
about `implied`/unloaded classes in `probe.log` is the probe's normal list of
codegen blockers.
