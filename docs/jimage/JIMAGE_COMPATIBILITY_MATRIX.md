# JIMAGE compatibility matrix

Tested on macOS arm64 on 30–31 December 2026. "Core set" is the 22 ordinary programs of `scripts/check-happy.py`,
compared with the JVM of the same JDK. It is a happy-path check; the gates that ran are in the
[final verification](JIMAGE_FINAL_VERIFICATION.md). Nothing outside these two documents is claimed.

| JDK | `jmods` | Image source (`auto`) | `--platform-source jmod` |
|---|---|---|---|
| Oracle 21.0.11 | yes | core set and gates passed | core set passed |
| Temurin 22.0.2 | yes | core set and gates passed | not run |
| Corretto 24 | yes | core set and gates passed | not run |
| Corretto 25 (Gradle toolchain) | yes | core set passed | not run |
| Temurin 25.0.5.1 | no | core set and gates passed | refused: no JMODs |
| Oracle 26.0.1 | yes | core set and gates passed | core set passed |
| Corretto 27.0.1 | yes | core set and gates passed | core set passed |

`jlink` images, without `jmods`. "20 of 22" is the two differences in
[known gaps](../known-gaps.md): a module's package and locale data that the image lacks.

| From | `java.se` + `jdk.compiler` | the same, `--compress zip-6` | `java.base` only |
|---|---|---|---|
| 21 | 20 of 22 | 20 of 22 | a program with a `java.logging` class: see below |
| 25 (Temurin, linked from its own image) | 20 of 22 | 20 of 22 | made, not exercised |
| 27 | 20 of 22 | 20 of 22 | made, not exercised |

With the 21 `java.base` image, the build names the absent module and fails; with `--missing-classes=runtime` the
program prints what that image's JVM prints. A truncated image is refused as damaged.

The reader's comparison of every class and resource of an image with its JMODs
(`ImageAgainstJmodsTests`) passed on 21, 26 and 27, with the differences listed in the
[audit](JIMAGE_COMPATIBILITY_AUDIT.md) allowed. Set `SPACEBOUND_TEST_JMODS_JDK` to run it on another JDK.

Not verified: Linux, x86_64, iOS builds, JDK 23, Temurin 26 and 27, big-endian JDKs (the reader accepts them; only
a test-written image covers that).
