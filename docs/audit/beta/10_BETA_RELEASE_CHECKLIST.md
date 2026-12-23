# 10 — Beta release checklist

> **Superseded by the frozen Beta contract.** The FAIL rows below are the pre-expansion snapshot. The ship gates are the acceptance conjunction in [`docs/beta-subset-v3.md`](../../beta-subset-v3.md) (JDK 21, release binary): `swift test` 35/35, `ci.sh`, `check-phase4/5/7/8/9`, `check-reflection.sh`, `check-fwprobe.sh`, harness MATCH/REJECTED rows, plus precise rejects for every out-of-subset row. Re-verified 2026-12-23 (see `evidence/07-recheck-2026-12-23/` through `evidence/16-reflection-2026-12-23/`).

All gates must pass. A green subset cannot override a P0 fail.

| Gate | Procedure | Current |
|---|---|---|
| G1 Sources unchanged during audit | SHA-256 vs pre-audit | PASS (audit constraint) |
| G2 `swift build -c release` | exit 0 | PASS |
| G3 `swift test` on documented JDK | exit 0 | **FAIL** |
| G4 `scripts/ci.sh` | exit 0 | **FAIL** |
| G5 README quick-start on documented JDK | Hello jar builds and runs | **FAIL** on Temurin 25; PASS with `--no-default-jdk` or `--jdk` 21 |
| G6 No silent mismatch in advertised subset | differential harness | **FAIL** B1–B12 |
| G7 No native crash where JVM throws/prints | Recursion, ConcatFloat, Modern | **FAIL** |
| G8 `ArrayListOnly`/`HashMapOnly` default admit | MATCH | **FAIL** |
| G9 `System.err` / format / concat(null) | MATCH or documented reject | **FAIL** |
| G10 Native binary has no JVM dylib | `otool -L` | PASS for Hello |
| G11 `test.jar` Spring claim | script or drop claim | **UNVERIFIED** / claim remains in README |
| G12 LICENSE present | file exists | **FAIL** |
| G13 Install URL | HTTP 200 | **FAIL** 404 |
| G14 Phase5/9 scripts on pinned JDK | exit 0 | **FAIL** on 21; phase5 PASS on 27; phase9 FAIL on 26/27 |
| G15 Performance numbers recorded | this audit | PASS as baseline, not a ship gate |

Ship only when G3–G9 and G11–G14 are PASS and the written Beta subset matches `02_JAVA_COMPATIBILITY_MATRIX.md`.
