# Embedded resource measurements

Measured on macOS arm64 with the release compiler built from the working
tree based on 6402e5f, Corretto 21.0.11 and the local PetClinic Kotlin
4.2.0 Boot JAR. The defaults for missing classes and app reflection are
set by `scripts/check-petclinic-kotlin.sh`. Both builds reported 37,799 loaded
classes, 213,936 reachable methods and zero diagnostics. Both build logs
also warned about 1,520 absent classes under the runtime missing-class policy.

Use the [previous measurement procedure](../27-binary-size-2026-12-27/NOTES.md)
with `SPACEBOUND_BUILD=0`. The first O2 gate overlapped the Spring suite.
The O0 run followed it with one object cache hit. The isolated O2 repeat
uses a new empty cache. The gate logs include the time and memory for the
whole command, including compilation.

For startup, run `python3 measure.py /path/to/petclinic` once per binary
after the gate. The script times process launch through the first complete
HTTP 200 response on localhost, polling every 50 ms. It records macOS child
peak RSS in bytes through termination. These are single warm-filesystem
samples and do not characterize memory after prolonged use.

The first O2 build's temporary `_resources.bin` measured 73,283,208 bytes
versus 213,020,096 before the change. The generated launcher contained
30,131 compressed entries. The prior object symbol measurement includes
one extra sentinel byte. Resource tests cover direct and compressed members,
duplicate payloads, mismatched contents, empty files and omitted classes.
The Spring gate compares the raw archive and repeated member reads against
the JVM under normal execution and GC stress.

| Run | Binary bytes | Cache hits | Resources and launcher (s) | Build (s) |
|---|---:|---:|---:|---:|
| O0 | 664,661,888 | 1 | 3.01 | 199.20 |
| O2 | 393,169,440 | 0 | 3.46 | 374.65 |
| isolated | 393,169,440 | 0 | 3.01 | 274.68 |

The isolated O2 gate finished in 284.25 seconds including the HTTP checks.
