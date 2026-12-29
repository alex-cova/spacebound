# Spacebound audit: defensive security, robustness, error handling and diagnostics

Commit `c728d850d795c32b31c0294e6113a8567728e2f5` (main). Paths are relative to the repository root, except `cases/...`, which is relative to this directory; `raw/...` means `cases/raw/...`.

## 1. Scope, method and evidence

### Scope

- How the compiler (CLI, driver, build cache, class-file reader, verifier, Clang/JDK subprocesses) behaves on malformed but benign inputs, damaged caches, unusual environments and user mistakes.
- Whether documented contracts hold: `README.md` (exit statuses at :74, atomic publish at :138, build cache at :104-112, `.sbmeta` validation at :175, supported subset at :237-247), `docs/beta-subset-v12.md` (JDK rule at :13/:23/:60, limits at :54-69), `docs/compiler-performance.md` (cache statements at :10-13) and `docs/garbage-collection.md` (OOM ends the process, :23; no case here exercised the collector).
- Quality of diagnostics, reproducibility of outputs, sanitizer runs of the compiler, dependencies.
- Out of scope: exploit development, memory safety of the C runtime inside generated programs (beyond what the cases show), performance.

### Method

- The previous worker's scripts (`cases/*.sh`, `cases/gen_bad_classes.py`) built benign inputs (`cases/src`, `cases/prepare.sh`) and ran a release compiler built with `swift build -c release --scratch-path /tmp/sb-audit/build-release` (`../environment/ENVIRONMENT.md:17-19`, sha256 `591ebe9f…`). Every case used `--no-cache` or a private cache under `/tmp`, never the default cache (`cases/env.sh:7-12`).
- For this report I read every script and raw output and inspected the source at c728d850. I ran no builds, javac, spacebound, clang, swift, sanitizers or benchmarks, because the host was running timing benchmarks.
- Read-only checks made in this session: `LC_ALL=C grep -c -a <name> /Users/alex/.sdkman/candidates/java/21.0.11-oracle/lib/modules` for four field names (SEC-003), reading `.build/workspace-state.json` (Section 7) and one SwiftPM-generated file under `.build/` (DX-012).
- Environment of the runs (`../environment/ENVIRONMENT.md`): Apple M5 Max, 18 CPUs, 64 GiB, macOS 27.3 arm64, Swift 6.4.4, Apple clang 21.0.0 at `/usr/bin/clang` (xcrun shim), ld-27200. JDK for the runs: Oracle 21.0.11+9 with jmods (`cases/env.sh:3`); Corretto 27.0.1 and Temurin 25.0.5.1 for the version cases (`cases/env.sh:5-6`).

### Evidence classes

- **Executed**: confirmed by execution. A persisted raw file under `cases/raw` shows the behavior.
- **Source**: confirmed by source inspection at the cited file:line, not executed.
- **Hypothesis**: inferred and not proven. A verification command is given in Section 8.

### Evidence status

All raw outputs were produced on 2026-12-29 between 10:05 and 10:27 local time, before the host's watchdog reset at about 10:28. By file mtime, the first is `raw/m01-success-jar.status` (10:05:09) and the last is `raw/jobs-limit.log` (10:27:53). Nothing was re-executed after the reset. The `/tmp/sb-audit/...` paths inside the logs no longer exist because `/tmp` was wiped. This report cites the persisted files. Claims that need fresh execution are marked "not re-verified after the host reset", and Section 8 lists the commands.

Gaps in the persisted evidence:

- Four inputs have no persisted script: `raw/jobs-limit.log` (input program and exact command unknown), `raw/runtime-classes-check.log` (its text matches the output of `scripts/build-runtime-classes.sh --check`, `scripts/build-runtime-classes.sh:17-23`), the eight malformed-input ASan runs (`raw/sanitizer-asan.log:12-20`), and the compile step for the StreamOps/ConcurrencyCore inputs and the JVM reference `$W/rt/jvm.out` used by `cases/sanitizers.sh:29-32`. The inputs are presumably `fixtures/streams/src/StreamOps.java` and `fixtures/core/src/ConcurrencyCore.java`.
- `raw/pipe-deadlock-sample-excerpt.txt` is a hand-made excerpt of a `sample` stack plus a `ps` observation.
- `raw/concurrency-builds.log` is empty because every per-build log of that run was empty (`cases/concurrency.sh:26`).
- Step 6 of `cases/partial-outputs.sh` sent SIGINT to a background job of a non-interactive shell, which ignores SIGINT. The build completed (exit 0, `raw/partial-outputs.log:11`), so its "1 new temp dir" is not attributable. `cases/interrupt.sh`, which turns job control on, supersedes it.
- `cases/interrupt.sh:3-5` refers to a "tmpdir check in NOTES.md" (whether Foundation honors `TMPDIR`). That check was never written and is not re-verified here.
- `raw/bad-classes-asan.log` (10:16) predates the ReceiverConfusion and ArgumentConfusion cases (`cases/gen_bad_classes.py` changed at 10:22). ASan saw 15 classes and the release run saw 17.
- The "built from another input path" lines of `raw/reproducibility.log` are confounded by a different output basename (Section 4).

### Persisted evidence map

| Raw file(s) | Script | What it covers |
|---|---|---|
| `m01…m10h`, `u01…u12` (`.status/.stdout/.stderr`, 61 cases) | `run-matrix.sh` (inputs from `prepare.sh`) | Exit-code and diagnostic matrix |
| `partial-outputs.log`, `fail1.err`…`fail5.err` | `partial-outputs.sh` | Previous `-o` after failures, leftovers, stats, `-o` equal to an input |
| `interrupt.log` | `interrupt.sh` | SIGTERM and SIGINT during the Clang stage |
| `cache-integrity.log` | `cache-integrity.sh` | C1-C9: damaged cache entries, toolchain probe cache, `cache clean` |
| `concurrency.log`, `concurrency-builds.log` | `concurrency.sh` | Two builds sharing one cache, 3 rounds |
| `lib-integrity.log` | `lib-integrity.sh` | `.sbmeta`/`.a` validation |
| `reproducibility.log`, `uuid-experiment.log` | `reproducibility.sh`, `uuid-experiment.sh` | Identical builds compared; manual relinks |
| `truncated-jars.log` | `truncated-jars.sh` | One jar cut at 10 points |
| `bad-classes-release.log`, `bad-classes-asan.log` | `run-bad-classes.sh`, `gen_bad_classes.py` | Hand-assembled classes vs the JVM verifier |
| `unsupported.log`, `unsupported-*-default.stderr` | `run-unsupported.sh` | Documented-unsupported features |
| `sanitizer-tsan*.{log,txt}`, `sanitizer-asan*.{log,txt}` | `sanitizers.sh` (ASan lines 12-20: no script) | TSan/ASan builds of the compiler |
| `pipe-deadlock.log`, `pipe-deadlock-sample-excerpt.txt` | `pipe-deadlock.sh` (+ manual `sample`) | Long `CLASSPATH` with `JAVA_HOME` unset |
| `jobs-limit.log` | none | `-j 64/1000/5000` |
| `runtime-classes-check.log` | `scripts/build-runtime-classes.sh --check` (inferred) | `runtime/classes` vs `runtime/java` |

## 2. Security and robustness findings

### Trust model as implemented

Spacebound trusts:

- its inputs: the verifier is structural (SEC-008);
- the contents of the cache directory (SEC-001);
- `.sbmeta` metadata, whose archive must match the digest the metadata itself records;
- the JDK's private class layout (SEC-003);
- the tools it finds on `PATH` (`clang`, `ar`, `java`).

`--spring-classes` runs program code on the build JVM (`README.md:112`). These assumptions are reasonable on a single-user machine building its own code, but they are not written down. A shared cache such as the `--cache-dir /shared/cache` example at `README.md:183-194` crosses a trust boundary.

### Summary

| ID | Title | Severity | Evidence | Raw evidence |
|---|---|---|---|---|
| SEC-001 | Cached objects are linked without an integrity check | P1 | Executed + Source | `raw/cache-integrity.log:1-7` |
| SEC-002 | `cache clean` (and build-time pruning) delete files in any directory | P1 | Executed (clean) + Source (prune) | `raw/cache-integrity.log:22-24` |
| SEC-003 | Default builds hard-code a private JDK field layout; Oracle JDK 21.0.11 fails with "internal error" | P1 | Executed + Source + JDK image grep | `raw/unsupported.log:9-10,13-14` |
| SEC-004 | `-o` (and `--stats-json`) may overwrite an input | P2 | Executed + Source | `raw/partial-outputs.log:9-10` |
| SEC-005 | Toolchain probe cache goes stale when the compiler behind `/usr/bin/clang` changes | P2 | Executed (simulated) + Source | `raw/cache-integrity.log:16-21` |
| SEC-006 | Child output is read after the child exits (pipe-buffer deadlock) | P2 | Executed (JDK discovery) + Source | `raw/pipe-deadlock.log`, `raw/pipe-deadlock-sample-excerpt.txt` |
| SEC-007 | `-j` is unbounded and sizes thread pools before looking at the work | P2 | Executed + Source | `raw/jobs-limit.log`, `raw/u09-jobs-zero.status` |
| SEC-008 | The verifier accepts type-confused references | P2 | Executed + Source | `raw/bad-classes-release.log:1-2,21-22` |
| SEC-009 | Failed and interrupted builds leave temp dirs and `<output>.tmp.<pid>` | P3 | Executed + Source | `raw/interrupt.log`, `raw/partial-outputs.log:5,7` |
| SEC-010 | Unbounded `reserveCapacity` from counts in cache files | P3 | Executed (survived on macOS) + Source | `raw/cache-integrity.log:10-13` |
| SEC-011 | Nested archives are inflated into memory without size or count limits | P3 | Hypothesis (Source) | none |
| SEC-012 | Unchecked read of the `EnclosingMethod` attribute can trap | P3 | Hypothesis (Source) | none |
| SEC-013 | Executables are not bit-reproducible | P3 | Executed (differences) + Hypothesis (cause) | `raw/reproducibility.log`, `raw/uuid-experiment.log` |

### SEC-001: Cached objects are linked without an integrity check

- **Severity:** P1. It is not P0 because the trigger is an external write to the cache; no run showed Spacebound corrupting an object itself. Treat it as P0 wherever users or CI jobs of different trust share a cache directory. **Confidence:** high.
- **Evidence class:** Executed (C1, C2) and Source.
- **Refs:**
  - `Sources/Cache/ObjectCache.swift`: :9-16 (design comment: "a hit is always valid", "nothing may write to a stored or fetched object in place"); :37-42 (`lookup` checks only `st_size > 0`); :44-70 (`store` hard-links the fresh object into the cache); :72-85 (`fetch` hard-links the entry into the build temp dir); :21-30 (no owner or permission check of the cache root).
  - `Sources/Driver/ObjectCompiler.swift:71-75`.
  - `Sources/Driver/Build.swift:1583-1590` (a module's object is reused by digest).
  - `Sources/Driver/CacheDirectory.swift:148-163`.
- **Raw evidence:** `raw/cache-integrity.log:1-4` (C1), `:5-7` (C2), `:8` (C3 control).
- **Description:**
  - C1 changed five bytes of a string constant inside the cached `Hello` object, in place (same size, same inode). The next build to a new `-o` reported `hits 23 misses 0`, exited 0, and the new executable printed `HACKD 0` instead of `hello 0`.
  - C2 overwrote the object with random bytes of the same size. The link failed with `ld: unknown file type in '…/spacebound-build-…/Hello-185f8db32271fe25.o'`, and the next cached build failed in the same way. Only `--no-cache` built, and that does not repair the cache.
- **Root cause:**
  - Object keys come from the inputs of compilation (IR text, Clang version, flags), not from the object bytes. No digest of the stored object is recorded or checked, and the only validity test is a non-zero size.
  - Hard links make the cache entry and the temp-dir copy the same file, so an in-place write to either changes both. Temp dirs kept after a failed build still link to live entries.
- **User-visible impact:**
  - A damaged or modified entry silently changes the shipped program (C1), or breaks every later build with a linker error that names a temp file instead of the cache (C2).
  - This contradicts `docs/compiler-performance.md:10-13` ("a file that is missing or damaged only makes the build take longer") and the "content-addressed" wording at `README.md:138`.
  - With a group-writable or shared cache, any writer can change other users' binaries.
- **Recommended fix:**
  1. When storing, record a SHA-256 of the object (the in-house `Sources/Cache/SHA256.swift` exists) next to the key, either in a sidecar or in the module-index record, and make the entry read-only.
  2. Fetch with `clonefile(2)` (APFS copy-on-write) instead of a hard link, so temp files never alias entries.
  3. Before a link that actually runs (the linker reads every object anyway), verify the digests. On a mismatch, evict the entry, recompile, and record a miss reason such as "cached object failed verification".
  4. After a link failure that involved cached objects, verify them and retry once.
  5. Warn or refuse when the cache root is not owned by the current user or is group/world-writable, and document the trust model.
- **Alternative:** check only cheap properties on every fetch (size recorded at store time, object-file magic), and verify full digests in a `spacebound cache verify` command and under `--verify-module-index`. Measure the hashing cost on PetClinic first; CommonCrypto's SHA-256 is faster than a pure-Swift one.
- **Suggested test:** in `ObjectCacheTests` (`Tests/CacheTests/CacheTests.swift:50-130`), store an object, overwrite the entry in place with same-size bytes, and expect `lookup`/`fetch` to report a miss and remove the entry. As a regression test, rerun `cases/cache-integrity.sh` C1 and C2.
- **Status (working tree on `3a55365`): fixed.** Each object is stored read-only next to a `.sha256` of its bytes. `fetch` clones the entry (copy-on-write on APFS; a hard link elsewhere), checks the digest on the clone, and on a mismatch removes the entry and the clone, warns, and the build compiles the module again (miss reason `cached object missing, unreadable or damaged`). `store` copies instead of linking. Evidence: `evidence/regression-tests/cache-integrity/result.txt` (C1 prints `hello 0`, C2 and the build after it exit 0, no entry has a second link; unfixed `f9a4d44` prints `HACKD 0` and fails to link), `ObjectCacheTests` (damaged, missing digest, read-only and separate files), and `fetch-cost-10k-body-edit.jsonl` (a 10,000-class body edit: 7.49 s median with the check, 9.20 s without it, both 3 runs; the clone is cheaper than the hard link and `utimes` it replaces). Caches made before the fix have no digests, so their objects are compiled once more. Not done: recommendation 5 (warn on a cache root that others can write).
- **Acceptance criteria:**
  - The C1 rebuild prints `hello 0`, with one object miss and a verification reason in `module_miss_reasons`.
  - The first C2 rebuild exits 0.
  - Objects in the temp dir have link count 1.
  - `docs/compiler-performance.md:10-13` holds.

### SEC-002: `cache clean` and build-time pruning delete files in any directory

- **Severity:** P1. **Confidence:** high for `clean` (executed), medium for pruning (source only).
- **Evidence class:** Executed (C9) and Source.
- **Refs:**
  - `Sources/Driver/CacheDirectory.swift`: :24-32 (the categories `objects`, `links`, `builds`, `module-index`, `reachability`, `packs`); :111-124 (`SPACEBOUND_CACHE_DIR` or `--cache-dir`); :185-194; :247-266 (removes each category subdirectory recursively and refuses only `/` and empty paths).
  - `Sources/spacebound/CacheCommands.swift:62-64` (validation rejects only an empty value).
  - `Sources/Cache/ObjectCache.swift:97-122`: `prune` deletes every regular file older than 30 days under `<dir>/links` and `<dir>/builds`, and least-recently-used files under `<dir>/objects` and `<dir>/module-index` above 5 GiB.
  - `Sources/Driver/Build.swift:1825`: prune runs after any build with 100 or more cache misses.
- **Raw evidence:** `raw/cache-integrity.log:22-24`.
- **Description:** C9 created a directory that is not a cache, holding `builds/release.sh`, `objects/notes.txt` and `src/main.c`. `spacebound cache clean --cache-dir <dir> --dry-run` printed "would remove 2 files, 31 B". The real clean exited 0 and left only `src/main.c`.
- **Root cause:**
  - No marker identifies a directory as a Spacebound cache; any directory with these common subdirectory names qualifies.
  - The dry run names neither the directories it would delete nor the fact that the directory does not look like a cache.
  - The unit tests encode this behavior (`Tests/DriverTests/DefaultCacheTests.swift:143-158`).
- **User-visible impact:**
  - Irreversible deletion of user files when `--cache-dir` or `SPACEBOUND_CACHE_DIR` points at a project or home directory that has `builds/`, `objects/`, `links/` or `packs/`.
  - A build with such a `--cache-dir` can also prune month-old files there (source only, not executed).
- **Recommended fix:**
  - When creating a cache, write a marker: `CACHEDIR.TAG` with the standard signature, which also keeps backup tools out, plus a format-version file.
  - `cache clean` and `prune` refuse to delete anything in a directory without the marker. Exit 1 with the directory path and the missing marker; offer `--force` for legacy caches, after printing the listing.
  - The dry run lists the top-level directories it would remove, with sizes.
- **Alternative:** a structural check before deleting (for example, `objects/` contains only two-hex-digit fan-out directories of `.o` files, and `module-index/v2/*.txt` exists), or moving deleted directories to the Trash.
- **Suggested test:** in `DefaultCacheTests`, a directory with `builds/release.sh` and no marker makes `cleanCache` throw and the file remains; with the marker, clean succeeds. `ObjectCache.prune` on an unmarked directory deletes nothing. Update the test at :143-158 to create the marker.
- **Status (working tree on `8083176`): fixed.** A build marks its cache with `CACHEDIR.TAG` (`CacheMarker`, from `ObjectCache.init`) when the directory is new, empty, or holds only what a cache holds: the category directories, two-hex fan-out directories in `objects`, `.json` in `builds` and `.stamp` in `links`, so caches from before the marker are kept. A directory with other files gets no marker and a warning, and `prune` removes nothing from an unmarked directory. `cache clean`, `clean` and `pack clean` refuse such a directory (also for `--dry-run`, which writes nothing), naming up to five of its other files; `--force` overrides. The clean output lists each directory it removes with its size, and `cache describe` shows the marker. Evidence: C9 against the new build exits 1 for all three commands and leaves `builds/release.sh`, `objects/notes.txt` and `src/main.c`; a dry run of `cache clean` on this host's default cache (2.6 GiB, made before the marker) and on the Boot benchmark cache succeeds. Tests: "A directory that is not a cache is not cleaned, unless forced", "A cache from before the marker is cleaned, and a dry run writes nothing", "A new cache is marked; one with other files is not, and is never pruned".
- **Acceptance criteria:** C9 exits non-zero and all three files remain; a real cache is still cleaned; `README.md:110` documents the marker.

### SEC-003: Default builds hard-code a private JDK field layout; Oracle JDK 21.0.11 fails with "internal error"

- **Severity:** P1. **Confidence:** high.
- **Evidence class:** Executed (build failure), Source, and a read-only grep of the JDK image in this session.
- **Refs:**
  - `Sources/Codegen/FileSystemHooks.swift`: :297-321 (copies 16 private fields of `sun/nio/fs/UnixFileAttributes`, including `st_birthtime_nsec:J` at :302); :255-263 (a missing field throws `internal error: no field …`).
  - Other hooks also address private JDK fields by name, for example `outputConsumed:I` (`PlatformHooks.swift:468`), `fd:I` (`StreamHooks.swift:236`) and `f_frsize:J` (`FileSystemHooks.swift:289`), plus one site in `TimeHooks.swift:161`. These were not checked against the Oracle image.
  - `Sources/Driver/OpenJDK.swift:836-853`: `requireDefaultBuildJDK` checks only the major version. It is called at `OpenJDK.swift:672` and `Build.swift:556`.
  - `docs/beta-subset-v12.md:5,23`: verified with Corretto 21.0.11.
  - `.github/workflows/ci.yml:24-29,47-52,61-64,75-78,90-93`: CI uses Corretto only, with a floating `java-version: 21`.
- **Raw evidence:** `raw/unsupported.log:9-10,13-14`, `raw/unsupported-UsesXml-default.stderr`, `raw/unsupported-UsesHttpClient-default.stderr`.
- **Description:**
  - With Oracle JDK 21.0.11+9, which passes the JDK 21 check, default builds of `UsesXml` (`DocumentBuilderFactory.newInstance`) and `UsesHttpClient` failed with `sun/nio/fs/UnixNativeDispatcher.lstat(…)V @14: internal error: no field sun/nio/fs/UnixFileAttributes.st_birthtime_nsec:J`, and the same error for `stat`.
  - In this session, a grep of `/Users/alex/.sdkman/candidates/java/21.0.11-oracle/lib/modules` found `st_birthtime_sec` 1 time, `st_ctime_nsec` 1 time and `st_birthtime_nsec` 0 times.
  - Corretto 21.0.11 is the contract's reference JDK. No Corretto 21 is installed on this host, so its field set was not checked here.
  - `Hello` and `Checks` built fine with the Oracle JDK; the failure needs code that reaches NIO `stat`.
- **Root cause:** the hook copies a fixed list of fields instead of the fields that the selected JDK's class declares, and JDK admission validates only the major version.
- **User-visible impact:**
  - A JDK 21 with jmods, which `README.md:36` accepts, cannot build programs that reach NIO file attributes. That includes the verified XML baseline (`README.md:247`, `docs/beta-subset-v12.md:41`).
  - The message calls this an internal error and does not name the JDK as the cause.
  - A future Corretto 21 update could break CI the same way, because the CI JDK version floats.
- **Recommended fix:**
  - Derive the copied fields from the loaded `UnixFileAttributes` class: store only the fields it declares (the birthtime fields are optional) and fail only for required fields.
  - At JDK admission, check every private member the hooks touch. On a mismatch, fail before compilation with the JDK vendor, version, path and missing member, and suggest the verified JDK.
- **Alternative:** accept only the verified vendor and version (`IMPLEMENTOR`, `JAVA_RUNTIME_VERSION` from the `release` file) and document that, or keep a field table per vendor.
- **Suggested test:**
  - `Tests/CodegenTests/RuntimeHookTests.swift`: a synthetic `UnixFileAttributes` without `st_birthtime_nsec` yields IR without that store.
  - `Tests/DriverTests/JDKVersionTests.swift`: an unverified vendor's `release` file yields the compatibility message.
- **Status (working tree on `3a55365`): fixed for the JDK builds on this host.** `emitFileAttributes` stores only the fields that the JDK's `UnixFileAttributes` declares: the 14 up to `st_ctime_nsec` are required, `st_birthtime_sec`, `st_birthtime_nsec` and JDK 27's `birthtime_available` are optional. The runtime stores whole seconds of the birth time, as the JDK natives do. `exists0` (Oracle 21.0.11) is a runtime function, and `access0` maps by its descriptor: returning the errno (`(JI)I`) or throwing (`(JI)V`, Oracle 21.0.11). A missing private field is reported as the JDK's, not as an internal error. Evidence: `evidence/regression-tests/jdk-builds/result.txt` (Attrs and Created match the JVM on Oracle 21.0.11 and Corretto 21.0.11; unfixed `f9a4d44` fails to build on Oracle and differs in `creationTime` on Corretto) and the test "File natives follow the JDK build". The `birthtime_available` store is not verified end to end: with JDK 27.0.1 these programs do not build at `f9a4d44` either (`FileInputStream.isRegularFile0`, `UnixFileDispatcherImpl.available0` and others have no implementation). Not done: admission does not yet check the JDK's private members before compiling, and CI's Corretto version still floats.
- **Acceptance criteria:** `cases/run-unsupported.sh` with Oracle 21.0.11 either builds `UsesXml [default]`, which then prints `true` like the JVM, or fails before compilation with a message that names the JDK and the field. No "internal error" text appears.

### SEC-004: `-o` (and `--stats-json`) may overwrite an input

- **Severity:** P2. **Confidence:** high.
- **Evidence class:** Executed and Source.
- **Refs:**
  - `Sources/Driver/Build.swift`: :1869 (temporary link path); :1891-1898 (rename over `-o` with no comparison to the inputs); :2011-2020 (`canonicalOutputPath` exists but is not compared with the inputs); :475-481 (stats are written to any path).
  - `Sources/spacebound/Spacebound.swift:183-188`: `validate` checks only that inputs were given and that the flags combine.
- **Raw evidence:** `raw/partial-outputs.log:9-10`. `raw/fail4.err` and `raw/fail5.err` are empty: no warning was printed.
- **Description:** `build input-copy.jar -o input-copy.jar` exited 0 and the jar became a Mach-O executable. `--main-class Hello cls -o cls/Hello.class` replaced the input class file.
- **User-visible impact:** an input is lost silently, with exit 0. The same command run again then fails with a ZIP error (DX-002), because the "jar" is now an executable.
- **Recommended fix:**
  - Before compiling, compare `(st_dev, st_ino)` of `-o` (if it exists) and of the `--stats-json` path with every input file, `.sbmeta`/`.a` and pack. Reject a match as a usage error (exit 2).
  - Warn when `-o` lies inside an input directory, because the executable becomes a resource of the next build.
  - GCC's "input file is the same as output file" error is the precedent.
- **Alternative:** refuse to replace an existing `-o` that is not a Mach-O or ELF executable unless `--force` is given.
- **Suggested test:** CLI tests where `-o` equals an input jar, a class inside an input directory, or a hard link of an input; each exits 2 and the input bytes are unchanged.
- **Acceptance criteria:** cases 4 and 5 of `cases/partial-outputs.sh` exit 2, and the input's `shasum` is unchanged.

### SEC-005: Toolchain probe cache goes stale when the compiler behind `/usr/bin/clang` changes

- **Severity:** P2. **Confidence:** high (the switch was simulated; the mechanism is in the source).
- **Evidence class:** Executed (C7, C8 simulation) and Source.
- **Refs:**
  - `Sources/Driver/Toolchain.swift:65-106`: the key is `toolchain-v1`, the Clang path, that path's `fileIdentity` and `clangEnvironment` (:75-78). A cached value is returned without probing again (:86-95), and its mtime is refreshed on each use (:90-91), so it never ages out.
  - `Sources/Driver/BuildRecord.swift`: :100-106 (identity = size, mtime, inode); :116-119 (`CPATH`, `C_INCLUDE_PATH`, `DEVELOPER_DIR`, `LIBRARY_PATH`, `MACOSX_DEPLOYMENT_TARGET`, `SDKROOT`); :125-130 (the build fingerprint uses the cached `clangVersion` and the shim's identity).
  - `Sources/Driver/Build.swift`: :383 (probe), :416-427 (up-to-date return), :1928-1934 (the object key prefix includes `clangVersion`).
- **Raw evidence:** `raw/cache-integrity.log:16-21`.
- **Description:**
  - C8 used a wrapper at a fixed path, like the xcrun shim, and switched the compiler behind it. Afterwards, `spacebound version` reported the new compiler (99.0.0), the next build reused all 23 objects, and the cached toolchain entry still said Apple clang 21.0.0.
  - C7 showed that the cached version string is used as stored: after it was edited, every object key changed (23 misses) and no new probe ran.
- **Root cause:** `/usr/bin/clang` is a shim whose identity does not change with `xcode-select -s`, an Xcode update or a Command Line Tools update. `DEVELOPER_DIR` covers only the environment-variable route.
- **User-visible impact:**
  - After switching or updating Xcode, objects built by the old Clang keep being reused.
  - A build to an unchanged `-o` is reported up to date. This is inferred from `Build.swift:416-427`; C8 tested a new `-o`.
  - `README.md:28` ("keyed on module text plus toolchain versions") does not hold, and a compiler fix in the new Xcode has no effect until `cache clean`.
  - `-v` does not print the Clang version in use (the C7 verbose grep found nothing), so users cannot see this.
- **Recommended fix:** add the real compiler's identity to the probe key. On macOS, when the Clang path is the xcrun shim, add the target of `/var/db/xcode_select_link` (one `readlink`) and the `fileIdentity` of the toolchain's `usr/bin/clang`, or run `xcrun --find clang` once. Print the Clang path and version with `-v`.
- **Alternative:** probe again when the entry is older than a day, or on any build that has object misses (cold builds already take seconds).
- **Suggested test:** in `Tests/DriverTests/ClangDiscoveryTests.swift`, use a wrapper whose target changes while its own identity stays the same; the second probe must return the new version. As a regression test, rerun C8.
- **Acceptance criteria:** after the C8 switch, the toolchain entry shows the new version and the build has object misses; `spacebound build -v` prints the Clang path and version.

### SEC-006: Child output is read after the child exits (pipe-buffer deadlock)

- **Severity:** P2. **Confidence:** high for JDK discovery (executed); medium for the other call sites (source only).
- **Evidence class:** Executed and Source.
- **Refs:**
  - `Sources/Driver/OpenJDK.swift:511-536`: `waitUntilExit()` at :523 comes before `readDataToEndOfFile()` at :524. This runs `/usr/bin/env java -XshowSettings:properties -version` when neither `--jdk` nor `JAVA_HOME` is set (:498-509).
  - `Sources/Driver/Clang.swift:58-74`: :68 before :69. Callers are `clang --version` and `-dumpmachine` (`Toolchain.swift:110-142`) and `objcopy` on Linux (`SwiftPackage.swift:198`).
  - `Sources/Driver/Lib.swift:890-924`: waits at :915 and reads at :917, and only on failure.
  - The correct order is used in `Build.swift:2386-2387` (`runClang`) and `SpringClasses.swift:49-50`.
- **Raw evidence:** `raw/pipe-deadlock.log:1-12`, `raw/pipe-deadlock-sample-excerpt.txt:1-9`.
- **Description:**
  - With `JAVA_HOME` unset and a `CLASSPATH` of 104,999 bytes (5,000 nonexistent directories), a default build was still running after 60 s and was killed by the watchdog. The control run with a short `CLASSPATH` finished in 2 s.
  - The stack sample shows the main thread in `-[NSConcreteTask waitUntilExit]`, called from `discoverJavaHomeFromRuntime` (`OpenJDK.swift:523`) via `resolveJDKHome` (:508) and `runBuild` (`Build.swift:392`). The `java` child was alive and sleeping.
- **Root cause:** the JVM prints `java.class.path`. Once its output exceeds the pipe buffer, `java` blocks on write while Spacebound waits for it to exit.
- **User-visible impact:** the build hangs indefinitely with no message on machines with a long `CLASSPATH`, or with Java options that print a lot, and no `JAVA_HOME`. The same latent pattern applies to Clang wrappers that print a lot and to `ar` warnings.
- **Recommended fix:**
  - Read to EOF before waiting, as `runClang` does, in one shared helper with a timeout.
  - For JDK discovery, prefer `/usr/libexec/java_home -v 21` on macOS or `realpath` of the `java` found on `PATH`, and drop `CLASSPATH` from the child's environment.
- **Alternative:** redirect child output to a temp file.
- **Suggested test:** `captureOutput` of `/bin/sh -c 'head -c 1048576 /dev/zero'` returns 1 MiB within 5 s; JDK discovery with a 200 kB `CLASSPATH` returns.
- **Acceptance criteria:** the "long" case of `cases/pipe-deadlock.sh` finishes within 10 s, with exit 0 or a clear JDK error.

### SEC-007: `-j` is unbounded and sizes thread pools before looking at the work

- **Severity:** P2. **Confidence:** high for the source behavior; the large-program effects are a hypothesis.
- **Evidence class:** Executed (accepted up to `-j 5000`) and Source.
- **Refs:**
  - `Sources/Driver/Build.swift:514`: `max(1, request.jobs ?? activeProcessorCount)` with no upper bound. `Sources/spacebound/Spacebound.swift:67-68`: no validation.
  - `Sources/Driver/BackendExecutor.swift`: :86-102; :104-132 starts `width` compile threads with 16 MiB stacks (:112-122) plus up to 2 finalize threads, whatever the module count.
  - `Sources/Driver/Parallel.swift:43-69`: `min(width, items)` threads with 16 MiB stacks (:46, :64).
  - `Build.swift:1056,1444,1644`: `parallelMap` over methods, classes and modules uses width `jobs`.
- **Raw evidence:** `raw/jobs-limit.log:1-3` (`-j 64`: exit 0, maxrss 152 MB; `-j 1000`: exit 0, 152 MB; `-j 5000`: exit 0, 223 MB) and `raw/u09-jobs-zero.status` (0).
- **Description:**
  - Any positive `-j` is accepted. From the source, `-j 5000` starts 5,000 compile threads, each with 16 MiB of stack address space reserved (about 80 GiB in total).
  - Each compile worker can run its own Clang batch (`BackendExecutor.swift:26-31`), so on a program with many modules, `-j N` allows up to about N concurrent `clang` processes. This is a hypothesis: the jobs-limit input was not recorded and was probably small.
- **Context:** the host had a watchdog reset at about 10:28, shortly after the `-j 5000` run (`jobs-limit.log` was written at 10:27:53), while other heavy audit jobs were running. The cause of the reset is not established, and this report does not attribute it to Spacebound.
- **User-visible impact:** a typo (`-j 1000` for `-j 10`) or a CI variable can exhaust threads, memory or process slots on the build host.
- **Recommended fix:**
  - Reject `-j` below 1 as a usage error.
  - Cap the effective value, for example at 2 × `activeProcessorCount`, with a warning.
  - Start compile workers lazily, up to min(width, number of batches).
  - Record `jobs_effective` in `--stats-json`.
- **Alternative:** memory-aware admission of Clang processes, using a semaphore sized from physical memory.
- **Suggested test:** with width 10,000 and 3 items, `BackendExecutor` and `parallelMap` start at most 3 threads; a CLI test expects `-j 0` to exit 2.
- **Acceptance criteria:** `-j 100000` prints one warning and the thread count stays at or below the cap (`ps -M <pid> | wc -l`); `-j 0` exits 2.

### SEC-008: The verifier accepts type-confused references

- **Severity:** P2. It becomes P1 if Spacebound is used on third-party or tool-generated bytecode. **Confidence:** high.
- **Evidence class:** Executed and Source.
- **Refs:**
  - `Sources/Analysis/Dataflow.swift`: :964-969 (the receiver of an instance call is checked only for being a reference); :955-963 (an argument typed `Object` passes for any object parameter; others go through `verifies`).
  - `Sources/Analysis/Hierarchy.swift`: :154-173 (no `StackMapTable`; `Object` counts as "widened"); :202-216 (`isClassAssignable` returns true when the target or any superclass is not loaded; the comment at :207-211 says the leniency "cannot miscompile").
  - `Sources/Analysis/RuntimeMethods.swift:6-16`: `String`, `Integer` and others are implemented in the C runtime.
- **Raw evidence:** `raw/bad-classes-release.log:1-2` (ArgumentConfusion), `:21-22` (ReceiverConfusion); inputs at `cases/gen_bad_classes.py:172-193`.
- **Description:**
  - ReceiverConfusion calls `String.length()` on an `Integer`. The JVM rejects it with `VerifyError: Bad type on operand stack`. Spacebound built it (exit 0) and the binary printed `0`.
  - ArgumentConfusion passes an `Integer` to `println(String)`. It built, ran with exit 0 and printed an empty line.
  - The structural checks work (Section 3).
- **Root cause:** there is no receiver type check, and assignability is lenient for classes that are not loaded class files, which includes the runtime-implemented core classes. The exact branch taken for ArgumentConfusion is not re-verified after the host reset.
- **User-visible impact:**
  - Bytecode that the JVM refuses becomes a native program that reads objects with the wrong layout.
  - javac output is not affected, but obfuscators, bytecode weavers, generated proxies or a broken jar can produce such code.
  - `README.md:10,20` say the bytecode is verified, and `:30` says unsupported bytecode fails "instead of miscompiling".
- **Recommended fix:**
  - Check receivers against the method's owner with the same leniency rules as arguments (interfaces accept any object; widened `Object` is accepted).
  - Treat runtime-implemented classes as loaded for assignability, by loading their shells or keeping a table of their supertypes.
  - Longer term, type-check with `StackMapTable` for class files of major 50 and later.
- **Alternative:** emit a runtime class check before calls whose receiver type is not proven.
- **Suggested test:** in `Tests/AnalysisTests/DataflowTests.swift`, both cases fail with a "receiver …" or "argument … not assignable" diagnostic; the parity suites (`scripts/ci.sh`) stay green.
- **Acceptance criteria:** in `cases/run-bad-classes.sh`, ReceiverConfusion and ArgumentConfusion exit 1 naming `class.method(descriptor) @offset`; Control still exits 0.

### SEC-009: Failed and interrupted builds leave temp dirs and `<output>.tmp.<pid>`

- **Severity:** P3. **Confidence:** high.
- **Evidence class:** Executed and Source.
- **Refs:**
  - `Sources/Driver/Build.swift`: :1454-1471 (the temp dir is kept on every failure via `failKeepingTemp`); :1869 and :1878-1890 (a link failure keeps `tmpOut`); :1894-1897 (`tmpOut` is removed only when the rename fails).
  - `build` installs no signal handlers; only `watch` does (`Sources/Driver/Watch.swift:181-198`).
- **Raw evidence:**
  - `raw/interrupt.log:1-2`: SIGTERM gave exit 143 and SIGINT exit 130; each left a `spacebound-build-*` dir with 48 files and nothing next to `-o`.
  - `raw/partial-outputs.log:5,7`: `app.tmp.21048` was left after a link failure, and a temp dir with 46 files was kept.
  - The stderr of m10c, m10f and m10g contains "keeping temp files at …".
- **Description and impact:**
  - Kept temp dirs hold the program's IR and objects, one `.ll` and one `.o` per class, so they get large for big programs.
  - Output-path errors (m10f, m10g) keep them even though they do not help debugging.
  - The partial link output next to `-o` is not removed. Here the simulated linker wrote it; a crashed or killed `ld` can do the same.
  - The temp dir is per-user on macOS (`/var/folders/…/T`), so the cost is disk space, not disclosure.
- **Recommended fix:**
  - Remove `tmpOut` on link failure.
  - In `build`, handle SIGINT and SIGTERM: stop the backend, terminate child `clang` processes and delete the temp dir.
  - Keep temp files only for compile or link failures, or with a flag such as `--keep-temps`, and print their size.
- **Alternative:** put temp dirs under the cache and delete stale ones at the start of the next build.
- **Suggested test:** an integration test that sends SIGINT and checks for leftovers.
- **Acceptance criteria:** `cases/interrupt.sh` leaves no new `spacebound-build-*` dir, and case 2 of `cases/partial-outputs.sh` leaves no `app.tmp.*`.

### SEC-010: Unbounded `reserveCapacity` from counts in cache files

- **Severity:** P3. **Confidence:** medium.
- **Evidence class:** Executed (the run survived on macOS) and Source.
- **Refs:** `Sources/Analysis/ReachabilitySummary.swift`: :626-634 (`stringCount` is read from the file and reserved before validation); :641-646 (`payloadCount`); :534-538 (per-entry string table). The bounded counterparts are at :258, :270, :287 and :658-659.
- **Raw evidence:** `raw/cache-integrity.log:10-13`. In C5, a count of `0xFFFFFFFF` gave exit 0 and maxrss 84.8 MB, and the summary was treated as unreadable.
- **Description:** a count of 4,294,967,295 requests a 64 GiB reservation (`[String]` stride 16). macOS granted the virtual reservation and the loader then failed safely. Where the allocation is refused (Linux with strict overcommit, or memory limits), Swift traps and the build crashes instead of treating the file as a miss. This last part is a hypothesis.
- **Recommended fix:** bound each count by remaining bytes divided by the minimum encoded size before reserving, as :270 and :287 already do.
- **Suggested test:** decode a header with count `0xFFFFFFFF` and expect "unreadable" before any reservation (or run under a small `RLIMIT_AS`).
- **Acceptance criteria:** C5 under `ulimit -v 4000000` on Linux exits 0 with a summary miss.

### SEC-011: Nested archives are inflated into memory without size or count limits

- **Severity:** P3. **Confidence:** medium.
- **Evidence class:** Hypothesis, from source; not executed.
- **Refs:**
  - `Sources/ClassFile/ClassIndex.swift:137-147,164-175`: every nested `.jar`/`.zip` entry is extracted fully into `Data` and opened, recursively to depth 8.
  - `Sources/ClassFile/ClassSource.swift:77-93,148-199`: the same for eager loads and resources.
- **Raw evidence:** none. Related: `raw/m09-nest*.status` show that the depth limit works.
- **Description:** depth is limited to 8, but nothing caps a nested entry's uncompressed size, the total inflated bytes, or the number of nested archives per input. Every nested archive at every level is expanded.
- **User-visible impact:** a broken or crafted jar can exhaust memory or CPU during indexing. This matters little for a user's own jars, more when CI builds third-party jars.
- **Recommended fix:** before extracting, check `entry.uncompressedSize` against a per-entry cap; also cap the total inflated bytes and the nested archive count per input, and report the `jar!entry` path when a cap is hit.
- **Suggested test:** in `Tests/ClassFileTests/ClassIndexTests.swift`, a nested entry that declares a size over the cap yields an error naming the entry.
- **Acceptance criteria:** the over-cap case fails within a fixed memory budget and the error names the entry.

### SEC-012: Unchecked read of the `EnclosingMethod` attribute can trap

- **Severity:** P3. **Confidence:** medium.
- **Evidence class:** Hypothesis, from source; not executed.
- **Refs:** `Sources/ClassFile/Nesting.swift:31-37` reads bytes 0-3 of `EnclosingMethod` without a length check, through the unchecked helper at :72. No other code in `Sources/ClassFile` validates that attribute's length.
- **Description:**
  - When a class names itself in `InnerClasses` and has an `EnclosingMethod` attribute shorter than 4 bytes, `index(bytes, 0)` or `index(bytes, 2)` reads past the end of the array. That is a Swift runtime trap (crash) rather than a diagnostic.
  - The 17 hand-assembled classes did not cover this attribute.
  - The other attribute readers I checked are bounded: `ClassFile.swift:302-311,339-340,353-358` and `ByteReader.swift:48-65`.
- **Recommended fix:** guard `bytes.count >= 4` (JVMS 4.7.7 requires exactly 4), and validate fixed-length attributes at parse time, throwing a `ClassFileError` that names the file and attribute.
- **Suggested test:** a class in the style of `cases/gen_bad_classes.py` with a 2-byte `EnclosingMethod`; expect exit 1 naming the class file, including under ASan.
- **Acceptance criteria:** that class exits 1 with a `ClassFileError` and no trap.

### SEC-013: Executables are not bit-reproducible

- **Severity:** P3. **Confidence:** high for the differences, medium for the cause.
- **Evidence class:** Executed (the differences) and Hypothesis (the cause).
- **Refs:** `Sources/Driver/Build.swift:1869` (link output named `<output>.tmp.<pid>`), :1831-1833 (comment: Apple ld stamps `LC_UUID`, so the link stamp is compared instead of the binary).
- **Raw evidence:** `raw/reproducibility.log:1-18`, `raw/uuid-experiment.log:1-9`. Details are in Section 4.
- **Description:** two builds of the same input differ in 50-51 bytes. With the code signature removed they differ in 15-16 bytes, which is the size of `LC_UUID`.
- **Root cause (hypothesis):** the linker's UUID depends on the output file's basename, and Spacebound gives the link output a different basename in every process.
- **User-visible impact:** builds cannot be compared by hash, which weakens supply-chain checks.
- **Recommended fix:** link into a private directory next to the output under the final basename (for example `<dir>/.spacebound-<pid>/<basename>`), then rename into place.
- **Alternative:** find a linker option that sets the code-signature identifier and UUID input explicitly (not verified).
- **Suggested test:** two `--no-cache` builds into different directories with the same basename.
- **Acceptance criteria:** those builds are identical under `cmp`, and `cases/reproducibility.sh` reports "identical" at `-O0` and `-O2`.

## 3. Defensive controls that work

| Control | Evidence | Where |
|---|---|---|
| A `.sbmeta` archive must hash to the recorded SHA-256; one changed byte is rejected and both digests are named | `raw/lib-integrity.log:4` | `Sources/Driver/Universe.swift:116-131` |
| Missing archive, garbled `.sbmeta` and runtime-ABI mismatch are rejected | `raw/lib-integrity.log:5-7` | `Universe.swift:91-115` |
| An intact library links and runs | `raw/lib-integrity.log:1-3` | |
| A class present in both the inputs and a library is rejected | `raw/lib-integrity.log:8` | `Universe.swift:274` |
| Duplicate classes across dirs and jars are rejected | `raw/m07*.stderr` | `Universe.swift:186,204,230` |
| Atomic publish: after a compile error and after a link failure, the previous `-o` keeps the same hash prefix, inode and mtime | `raw/partial-outputs.log:1-4` | `Build.swift:1869-1898` |
| An interrupted build leaves nothing at `-o` | `raw/interrupt.log:1-2` | same |
| `-o` naming a directory is a publish error and nothing is replaced | `raw/m10g-output-is-dir.stderr` | `Build.swift:1894-1897` |
| An empty cached object is an explained miss and is rebuilt | `raw/cache-integrity.log:8` | `ObjectCache.swift:37-42` |
| A garbled module index is an explained miss for all 21 modules | `raw/cache-integrity.log:9` | `ModuleObjectIndex.swift:98,409-443` |
| A reachability summary with a huge count, or truncated, is a miss (no crash on macOS) | `raw/cache-integrity.log:10-13` | `ReachabilitySummary.swift:615-663` (see SEC-010) |
| A garbled build record or link stamp triggers a rebuild and relink | `raw/cache-integrity.log:14-15` | `BuildRecord.swift:22-24`, `Build.swift:1859-1863` |
| Concurrent builds sharing one cache (different `-o` and same `-o`, cold cache, 3 rounds): all exit 0, identical program output, no leftovers, warm rebuild up to date | `raw/concurrency.log:1-9` | `ObjectCache.swift:44-70` (link + rename), per-PID temp output |
| The class-file reader checks bounds (truncated class; attribute claiming 4 GiB; truncated instruction) | `raw/m04-truncated-class-dir.stderr`, `raw/bad-classes-release.log:13,27` | `Sources/ClassFile/ByteReader.swift:46-65` |
| The class-file parser and structural verifier reject 12 kinds of malformed class files, naming `class.method(desc) @offset` or the file and offset | `raw/bad-classes-release.log:3-34` | `Sources/Analysis/Dataflow.swift`, `Sources/ClassFile` |
| Class files above major 65 are rejected with the supported range | `raw/m05*.stderr` | `LazyClassCatalog.swift:65-69` |
| A wrong JDK major version, or a missing release file, is rejected before compilation | `raw/m10d…`, `raw/m10e…` | `OpenJDK.swift:795-853` |
| A missing or non-executable `--clang`, or a failing `-dumpmachine`, is rejected | `raw/m10…`, `raw/m10b…` | `Clang.swift:32-43`, `Toolchain.swift:112-123` |
| Usage errors exit 2 with usage text | `raw/u01…u08`, `u10`, `u11` | `Spacebound.swift:749-752,760-774` |
| Truncated jars fail cleanly at all 10 cut points (but see DX-002) | `raw/truncated-jars.log:3-12` | ZIPFoundation |
| Nested-jar recursion stops at depth 8 (but see DX-005) | `raw/m09-nest8…`, `raw/m09-nest9…` | `ClassIndex.swift:138,165` |
| No absolute home or temp paths in executables | `raw/reproducibility.log:19-21` | resource roots use input basenames, `Build.swift:2087-2091` |
| Checked-in `runtime/classes` (198 files) match `runtime/java` sources | `raw/runtime-classes-check.log:5` | `scripts/build-runtime-classes.sh:17-23` |
| No TSan or ASan reports on supported workloads; ASan clean on 8 malformed jars/dirs and 15 malformed classes | `raw/sanitizer-*.log`, `raw/bad-classes-asan.log` | Section 5 |
| The module-index context includes a SHA-256 of the compiler executable | Source | `ModuleObjectIndex.swift:135-141` |
| Library archives are built with `ZERO_AR_DATE=1` | Source | `Lib.swift:902-906` |
| The in-house SHA-256 has NIST vector tests | Source | `Tests/CacheTests/CacheTests.swift:15-25` |
| `cache clean` refuses `/` and empty paths and keeps files outside the category dirs | `raw/cache-integrity.log:24`, Source | `CacheDirectory.swift:249-261` (see SEC-002) |
| An unusable default cache gives a warning and a build without a cache | Source | `CacheDirectory.swift:148-163` |
| `--missing-classes=runtime` throws a JVM-like `NoClassDefFoundError` with the source line | `raw/m08f…`, `raw/m08g…` | |

## 4. Reproducibility

Each build was run twice with `--no-cache` into `a/` and `b/` under the same basename (`cases/reproducibility.sh:10-30`):

| Program | Signed binaries | Signature removed | `size -m` |
|---|---|---|---|
| hello `-O0` | differ in 50 bytes; `LC_UUID` differs | differ in 15 bytes | equal |
| checks `-O0` | 51 bytes | 16 bytes | equal |
| hello `-O2` | 50 bytes | 16 bytes | equal |
| checks `-O2` | 51 bytes | 16 bytes | equal |

What differs: with the signature removed, only 15-16 bytes differ, which is the size of `LC_UUID` (16 bytes; one byte can match by chance). The other roughly 34 bytes of the signed difference are in the ad-hoc code signature, presumably the hash of the page holding the load commands plus the signing identifier (`codesign -dv` was not run).

Why (`raw/uuid-experiment.log`, manual relinks of one kept temp dir with the same flags):

- The same objects linked to `l1` and `l2` (different basenames) get different UUIDs (line 1).
- The same output path linked twice gets the same UUID (line 7). With `ZERO_AR_DATE=1`, the whole file is identical (line 8).
- The same basename in different directories gets the same UUID (line 9).
- Lines 2-5 change the basename together with mtime or object directory, so they are confounded.
- There are no debug-map (`N_OSO`) entries (line 6), so object paths and mtimes are not recorded in the output.
- Conclusion: the UUID depends on the output basename. Spacebound links to `<output>.tmp.<pid>` (`Build.swift:1869`), so every process produces a different basename, `LC_UUID` and signature. Fix and acceptance criteria are under SEC-013. That a fixed basename yields identical files is a hypothesis, not re-verified after the host reset.

"Built from another input path" (`raw/reproducibility.log:9,18`: 2,137 and 2,013 bytes differ) is confounded: that build wrote `hello-elsewhere-O0`, not `hello-O0` (`cases/reproducibility.sh:13`). The longer basename shifts the signature. These lines say nothing about input-path dependence.

Embedded absolute paths: `strings` found nothing matching `/Users/|/private/|/var/folders|/tmp/|spacebound-build|sb-audit` in `hello-O0`, `hello-elsewhere-O0` and `checks-O2` (`raw/reproducibility.log:19-21`). Resource roots store input basenames, not paths (`Build.swift:2087-2091`). Not checked: programs with resources, Swift packages and `lib`/pack archives.

## 5. Sanitizer results

What ran (`cases/sanitizers.sh`): debug builds of the compiler with `--sanitize=thread` and `--sanitize=address`, built from a `git archive` of c728d850 (`cases/sanitizers.sh:1-6`). Nine workloads ran with each (`:23-31`): a cold build and a warm build to a new `-o` of Checks at `-j 4`, a `--no-cache -O2` hello, a depth-8 nested jar, the garbage-helper jar (expected failure), a lazy jar with `--missing-classes=runtime` at `-j 8`, StreamOps with `SPACEBOUND_CLANG_PIPELINE=1` at `-j 8`, and a cold build plus a `--verify-reachability` warm build of ConcurrencyCore at `-j 8`.

What was reported:

| Run | Exit statuses | Reports | Raw |
|---|---|---|---|
| TSan, 9 workloads | all 0 except garbage-jar = 1 (expected); 4-20 s each | 0; report file empty | `raw/sanitizer-tsan.log:1-11`, `raw/sanitizer-tsan-reports.txt` (0 bytes) |
| ASan, 9 workloads | same pattern; 1-9 s each | 0 | `raw/sanitizer-asan.log:1-11`, `raw/sanitizer-asan-reports.txt` (0 bytes) |
| ASan, 8 malformed inputs (fake/empty/badnested/trunc-helper/garbage-helper/v27-helper/nest9 jars, trunc-dir) | all 1 (expected) | 0 report files | `raw/sanitizer-asan.log:12-20` (no script) |
| ASan, 15 hand-assembled classes | same exit statuses and messages as release | none visible in the 260-byte stderr excerpts | `raw/bad-classes-asan.log` |

In both runs, the Checks program built by the instrumented compiler printed the same output as the JVM (`raw/sanitizer-*.log:10`).

What could not run or is not covered:

- Only the Swift compiler was instrumented. Generated programs and the C runtime (GC, threads, the SEC-008 type confusion) were not sanitized.
- ReceiverConfusion and ArgumentConfusion were added after the ASan run.
- No LeakSanitizer (`detect_leaks=0`; not available on macOS arm64), no UBSan, and no fuzzing.
- Debug builds only, so code paths that depend on release optimization were not covered.
- The pipe-deadlock, `-j` and cache-corruption cases were not run under sanitizers.
- The instrumented binaries were deleted with `/tmp`, so the instrumentation itself cannot be re-confirmed (not re-verified after the host reset; Section 8).

## 6. Error handling and diagnostics

### 6.1 Inventory

Counts are lines in `Sources/` at c728d850, from grep.

| Construct | Count | Where | Assessment |
|---|---|---|---|
| `fatalError` | 1 | `Driver/Parallel.swift:31` | internal invariant |
| `precondition`, `assert` | 0 | | |
| `try!` | 0 in compiler logic | `Driver/SwiftBindings.swift:243` writes `try!` into generated Swift text | n/a |
| `as!` | 0 | | |
| force unwrap `x!` | 35 (heuristic) | Driver 24, Codegen 6 (3 are implicitly unwrapped declarations, `Codegen.swift:2699-2764`), Optimizer 4, Analysis 1 (`Dataflow.swift:146`), ClassFile 0 | dictionary lookups on keys from the same function; none indexes input bytes |
| unchecked byte indexing on input | 1 risky | `ClassFile/Nesting.swift:72`, used at :31-37 | SEC-012; the other attribute readers are bounded |
| `try?` | 369 | ClassFile 33 (`Dump.swift` 22, `Nesting.swift` 7), Analysis 115, Codegen 84, Driver 134, Cache 3 | most are cache reads that turn into explained misses, best-effort file operations or optional metadata; risky ones below |
| generated `fatalError` | 1 | SwiftPM resource accessor (DX-012) | |

`try?` and other silent fallbacks on input or diagnostic paths:

| Site | What is swallowed | Effect | Finding |
|---|---|---|---|
| `Analysis/Reachability.swift:541-542` | class-file parse/version errors on lazy load | class treated as not loaded | DX-001 |
| `Driver/Toolchain.swift:86-95` | (trusts a cached probe) | stale Clang identity | SEC-005 |
| `Driver/Toolchain.swift:110,138` | `clang --version` failure | version becomes `unknown (…)` and enters cache keys | minor |
| `Driver/LazyClassCatalog.swift:88` | manifest read error | treated as no manifest, then "cannot determine the main class" | minor |
| `Driver/Build.swift:2109-2110` | `META-INF/services` read error | no service providers at run time, silently | minor |
| `Driver/Build.swift:2348-2355` | archive open error when reading `Main-Class` | nil main class | minor |
| `Driver/Build.swift:1840` | unreadable `--lib` archive | hashed as empty in the link stamp | minor |
| `Driver/OpenJDK.swift:369,618` | unreadable runtime replacement class | falls back to the JDK's own class | minor (needs an incomplete install) |
| `ClassFile/Nesting.swift:23-68`, `ClassFile/Annotations.swift:159-161` | bad constant-pool refs in `InnerClasses`/`EnclosingMethod` | nesting metadata dropped, so reflection answers can differ from the JVM | minor |
| `Analysis/Reachability.swift:2862-2916` | bad constant-pool refs in calls during the scan | call not followed; the verifier still rejects it for compiled methods (`raw/bad-classes-release.log:3`) | acceptable |
| `ClassFile/ClassFile.swift:350-367` (not `try?`) | `LineNumberTable` row count larger than its data | table truncated silently | DX-008 |
| `ClassFile/ClassIndex.swift:138,165` (not `try?`) | nested jars deeper than 8 | skipped silently | DX-005 |
| `Driver/Build.swift:514` (not `try?`) | `-j 0` | becomes 1 | DX-006 |
| `Analysis/Hierarchy.swift:207-215`, `Dataflow.swift:957-958,964-969` | unproven reference types | accepted | SEC-008 |

### 6.2 Exit-code and diagnostic matrix

Built from `raw/m*.status` and `raw/u*.status` plus `.stderr`/`.stdout`: 61 cases, 49 `m` and 12 `u`. Unless noted, commands are `spacebound build --no-cache -j 4 …` (`cases/run-matrix.sh:9`).

Abbreviations: `$W` = `/tmp/sb-audit/secdiag/work`, `$IN` = `$W/in`, `$TMP` = `/var/folders/3f/7dw5_v3d6qq3ymb859wvtztr0000gn/T`, `$CASES` = this directory's `cases/`.

The **Names** column says which context the message gives: I = input path or jar entry, C = class, M = method, D = descriptor, O = bytecode offset, o = file offset, L = source line, S = stage, R = correct root cause, F = suggested fix. "R✗" means the stated cause is wrong.

| Case | Command | Exit | Message excerpt (≤120 chars) | Names | Flags |
|---|---|---|---|---|---|
| m01-success-jar | `hello.jar` | 0 | (none) | | |
| m01b-success-dir | `--main-class Hello classes/hello` | 0 | (none) | | |
| m01c-success-nodefault | `--no-default-jdk hello.jar` | 0 | (none) | | |
| m02-missing-input | `does-not-exist.jar` | 1 | ``Error: `$IN/does-not-exist.jar` does not exist (need a .class file, directory, or .jar)`` | I R F | argument error exits 1 (DX-007) |
| m02b-missing-input-dir | `does-not-exist` | 1 | ``Error: `$IN/does-not-exist` does not exist (need a .class file, directory, or .jar)`` | I R F | DX-007 |
| m02c-wrong-extension | `$CASES/env.sh` | 1 | ``Error: `$CASES/env.sh` is not a .class file, directory, or .jar`` | I R | DX-007 |
| m03-text-named-jar | `fake.jar` (text) | 1 | `Error: missingEndOfCentralDirectoryRecord` | none | no path or cause (DX-002) |
| m03b-empty-jar | `empty.jar` (0 bytes) | 1 | `Error: missingEndOfCentralDirectoryRecord` | none | DX-002 |
| m03c-text-nested-jar | `badnested.jar` (`lib/bad.jar` is text) | 1 | `Error: missingEndOfCentralDirectoryRecord` | none | names neither jar nor entry (DX-002) |
| m04-truncated-class-dir | `--main-class Hello trunc-dir` | 1 | `Error: /private$IN/trunc-dir/Hello.class: offset 98: truncated class file (need 21 bytes, have 2)` | I o R | |
| m04b-truncated-class-jar | `trunc-helper.jar` (Helper.class cut to 60 B) | 1 | `Error: Main.main([Ljava/lang/String;)V @16: cannot compile call to unloaded class Helper: greet()Ljava/lang/String;` | C M D O, R✗ | masked cause (DX-001) |
| m04c-truncated-class-jar-runtime | same + `--missing-classes=runtime` | 1 | same as m04b | C M D O, R✗ | DX-001; runtime mode has no effect |
| m04d-garbage-class-jar | `garbage-helper.jar` | 1 | same as m04b | C M D O, R✗ | DX-001 |
| m04e-garbage-class-jar-runtime | same + `--missing-classes=runtime` | 1 | same as m04b | C M D O, R✗ | DX-001 |
| m04f-garbage-class-dir | `--main-class Main garbage-helper` | 1 | `Error: /private$IN/garbage-helper/Helper.class: offset 0: bad magic (not a class file)` | I o R | |
| m05-v27-dir | `--main-class New classes/v27` | 1 | `Error: New: class-file major 71 is unsupported; Java 5 (49) to 21 (65) only (/private$IN/classes/v27/New.class)` | I C R | |
| m05b-v27-jar | `v27.jar` | 1 | `Error: $IN/v27.jar!New.class: offset 6: class-file version 71.0 is unsupported; Java 5 (49) to 21 (65) only` | I o R | wording differs from m05 |
| m05c-v27-helper-jar | `v27-helper.jar` | 1 | same as m04b | C M D O, R✗ | DX-001 |
| m05d-v27-helper-jar-runtime | same + `--missing-classes=runtime` | 1 | same as m04b | C M D O, R✗ | DX-001 |
| m05e-v27-helper-dir | `--main-class Main v27-helper` | 1 | `Error: Helper: class-file major 71 is unsupported; Java 5 (49) to 21 (65) only (/private$IN/v27-helper/Helper.class)` | I C R | |
| m06-main-not-found | `--main-class does.not.Exist hello.jar` | 1 | `Error: main class not found: does.not.Exist` | C | bad option value exits 1 (DX-007) |
| m06b-no-manifest | `hello-nomanifest.jar` | 1 | `Error: cannot determine the main class (use --main-class)` | F | does not say "no manifest" |
| m06c-ambiguous-main | `classes/twomain` | 1 | `Error: multiple main classes found, use --main-class (A, B)` | C R F | |
| m06d-no-main-method | `--main-class NoMain classes/nomain` | 1 | ``Error: NoMain has no `public static void main(String[])` `` | C M R | |
| m06e-no-main-anywhere | `classes/nomain` | 1 | `Error: cannot determine the main class (use --main-class)` | F (misleading) | no class has `main` (DX-009) |
| m07-dup-dirs | `--main-class Dup classes/dup1 classes/dup2` | 1 | `Error: duplicate class Dup in /private$IN/classes/dup2/Dup.class` | C I | second location only (DX-010) |
| m07b-dup-jars | `--main-class Dup dup1.jar dup2.jar` | 1 | `Error: duplicate class Dup in $IN/dup2.jar!Dup.class` | C I | DX-010 |
| m07c-dup-jar-dir | `--main-class Dup dup1.jar classes/dup2` | 1 | `Error: duplicate class Dup in /private$IN/classes/dup2/Dup.class` | C I | DX-010 |
| m07d-same-input-twice | `hello.jar hello.jar` | 1 | `Error: duplicate class Hello in $IN/hello.jar!Hello.class` | C I | repeated input not recognized (DX-010) |
| m08-unresolved-jar | `unresolved-only.jar` | 1 | same text as m04b | C M D O R | no source line or hint (DX-009) |
| m08b-unresolved-dir | `--main-class Main unresolved-only` | 1 | same text as m04b | C M D O R | DX-009 |
| m08c-unresolved-runtime | `--missing-classes=runtime unresolved-only.jar` | 0 | `spacebound: warning: 1 classes are not in the inputs; using them throws NoClassDefFoundError: Helper` | C R | "1 classes" |
| m08d-unresolved-verbose | `-v unresolved-only.jar` | 1 | stderr `spacebound: indexed 1 classes (lazy jar ingest)` + m08 error; stdout ends `…V is here because of` | S C M D O R | empty why-chain (DX-009) |
| m08e-unresolved-why | `--why Helper --why Main.main …` | 1 | stdout `spacebound: Helper is not in the program` / `…Main.main([Ljava/lang/String;)V is here because of` | C | DX-009 |
| m08f-unresolved-runtime-run0 | run m08c binary, no args | 0 | stdout `before`, `after` | | |
| m08g-unresolved-runtime-run1 | run m08c binary with `go` | 1 | `Exception in thread "main" java.lang.NoClassDefFoundError: Helper` / `at Main.main(Main.java:5)` | C M L R | documented opt-in runtime trap (`README.md:235`) |
| m09-nest1 | Hello at nesting depth 1 | 0 | (none) | | |
| m09-nest7 | depth 7 | 0 | (none) | | |
| m09-nest8 | depth 8 | 0 | (none) | | |
| m09-nest9 | depth 9 | 1 | `Error: main class not found: Hello` | C, R✗ | silent depth limit (DX-005) |
| m09-nest10 | depth 10 | 1 | `Error: main class not found: Hello` | C, R✗ | DX-005 |
| m10-clang-missing | `--clang /nonexistent/clang` | 1 | ``Error: `/nonexistent/clang` is not an executable file`` | I R | bad option value exits 1 (DX-007) |
| m10b-clang-not-clang | `--clang /usr/bin/false` | 1 | ``Error: cannot determine the target triple: /usr/bin/false -dumpmachine failed: `/usr/bin/false -dumpmachine` exited…`` | S R | |
| m10c-clang-linkfail | `--clang $CASES/fake-clang-linkfail.sh` | 1 | `Error: clang failed: $CASES/fake-clang-linkfail.sh $TMP/spacebound-build-…/Hello-185f8db32271fe25.o …` (3,688 B; last line `ld: simulated link failure …`) | S R (at the end) | whole command printed (DX-004); `<out>.tmp.<pid>` left (SEC-009) |
| m10d-jdk25-default | `--jdk <Temurin 25.0.5.1>` | 1 | `Error: spacebound: default builds require JDK 21, but <path> is JDK 25 (…); pass --jdk <JDK 21> or --no-default-jdk` | I R F | doubled prefix (DX-009) |
| m10e-jdk-nonexistent | `--jdk /nonexistent/jdk` | 1 | `Error: spacebound: cannot read the JDK release file at /nonexistent/jdk/release; default builds need JDK 21; pass --jdk…` | I R F | DX-007, DX-009 |
| m10f-output-dir-missing | `-o /nonexistent-dir/app` | 1 | `Error: clang failed: /usr/bin/clang $TMP/…/Hello-185f8db32271fe25.o …` (3,804 B; ends `ld: open() failed, errno=2 … for '/nonexistent-dir/app.tmp.12763'`) | S R (at the end, temp name) | found after the full compile (DX-004) |
| m10g-output-is-dir | `-o $W/out/isadir` (a directory) | 1 | `Error: cannot publish $W/out/isadir: Is a directory` (after `spacebound: keeping temp files at …`) | I R | found after the full build; temp kept (DX-004, SEC-009) |
| m10h-stats-unwritable | `--stats-json /nonexistent-dir/s.json` | 1 | `Error: cannot write stats JSON: Error Domain=NSCocoaErrorDomain Code=4 "The folder “s.json” doesn’t exist." UserInfo={…` | R (raw) | exit 1 although `-o` was published (DX-003) |
| u01-bare | `spacebound` | 2 | `spacebound: missing subcommand (try --help)` | F | |
| u02-unknown-flag | `build --no-such-flag hello.jar` | 2 | `Error: Unknown option '--no-such-flag'` + usage | R F | |
| u03-dev-release | `build --dev --release …` | 2 | `Error: --dev and --release cannot be combined` + usage | R | |
| u04-no-inputs | `build -o x` | 2 | `Error: need at least one input JAR or directory` + usage | R | |
| u05-nocache-cachedir | `build --no-cache --cache-dir /tmp/x …` | 2 | `Error: --no-cache and --cache-dir exclude each other` + usage | R | |
| u06-bad-opt-level | `build -O3 …` | 2 | `Error: The value '3' is invalid for '-O <opt-level>'` + help line | R F | |
| u07-bad-enum | `build --missing-classes=maybe …` | 2 | `Error: The value 'maybe' is invalid for '--missing-classes <missing-classes>'` + help line | R F | |
| u08-unknown-subcommand | `spacebound frobnicate` | 2 | `Error: Unexpected argument 'frobnicate'` + usage | R | |
| u09-jobs-zero | `build --no-cache -j 0 hello.jar` | 0 | (none) | | silently clamped to 1 (DX-006) |
| u10-jobs-negative | `build --no-cache -j -3 hello.jar` | 2 | `Error: Missing value for '-j <jobs>'` + help line | R✗ | DX-006 |
| u11-empty-cache-dir | `build --cache-dir "" …` | 2 | `Error: --cache-dir must not be empty` + usage | R | |
| u12-help | `build --help` | 0 | help on stdout (3,885 B) | | `-j` described as Clang jobs only (DX-011) |

No message names a source line (L) except the runtime trace in m08g, and none names a stage (S) except toolchain, link and `-v` lines. Verifier and parser messages outside the matrix do name `class.method(descriptor) @offset` or `file: offset` (`raw/bad-classes-release.log`).

### 6.3 Contract flags

- **Exit code contradicts `README.md:74`:**
  - m10h and `raw/partial-outputs.log:8`: exit 1 after the new executable was published, which also breaks `README.md:138` ("A failed build … leaves the previous executable at `-o` untouched").
  - Ambiguous: argument and environment errors exit 1, a status the README reserves for compile errors (m02, m02b, m02c, m06, m10, m10b, m10e).
  - `-j 0` is a usage error that is accepted with exit 0 (u09).
- **Partial output:**
  - A link failure leaves `<out>.tmp.<pid>` next to `-o` (`raw/partial-outputs.log:5`; m10c uses the same code path).
  - `-o` equal to an input replaces the input (`raw/partial-outputs.log:9-10`).
  - An unwritable stats path replaces `-o` and exits 1 (`raw/partial-outputs.log:8`).
  - Interrupted builds leave nothing at `-o` but keep temp dirs (`raw/interrupt.log`).
  - `--stats-json` is written on a compile error but not on a link failure (`raw/partial-outputs.log:3,6`).
- **Runtime trap instead of build error:**
  - Every observed case is documented: `defineClass`, reflection without metadata, and `--missing-classes=runtime` (6.4).
  - No undocumented runtime trap was observed.
  - Two default builds fail with a cause that is not documented (SEC-003).

### 6.4 Unsupported features: build error or runtime trap

| Feature (case) | Mode | Result | Documented? |
|---|---|---|---|
| `Lookup.defineClass` (DefinesClass) | default, `--reflection=app` | build 0; at run time `UnsupportedOperationException: MethodHandles.Lookup.defineClass is not supported: a native image has no JVM to load class bytes` (the JVM throws `ClassFormatError` for these bytes) | yes: runtime trap naming the call (`README.md:247`, `docs/beta-subset-v12.md:43,59`) |
| same | `--no-default-jdk` | build 1: `DefinesClass.main(…)V @36: cannot compile call to unloaded class java/lang/invoke/MethodHandles$Lookup: defineClass(…)` | yes: build error (`README.md:235`) |
| Reflection on an unknown name (DynamicReflection) | default, `--no-default-jdk` | build 0; run exit 1: `IllegalStateException: Spacebound did not keep DynamicReflection.<init>()V for reflection; … --reflection=full` | yes (`README.md:243`, `docs/beta-subset-v12.md:63,65`). The hint omits `--reflection=app`, which works (`raw/unsupported.log:6`) |
| same | `--reflection=app` | matches the JVM (`hidden ran done`) | |
| `HttpClient` (UsesHttpClient) | default, `--reflection=app` | build 1: `internal error: no field …st_birthtime_nsec:J` | `HttpClient` is documented unsupported (`docs/beta-subset-v12.md:64`); this failure mode is not (SEC-003) |
| same | `--no-default-jdk` | build 1 naming `java/net/http/HttpClient: newHttpClient()…` @8 | yes |
| JAXP (UsesXml) | default, `--reflection=app` | build 1: `internal error: no field …st_birthtime_nsec:J` | no: XML is in the verified baseline (`README.md:247`, `docs/beta-subset-v12.md:41`); SEC-003 |
| same | `--no-default-jdk` | build 1 naming `javax/xml/parsers/DocumentBuilderFactory: newInstance()…` @3 | yes (`docs/beta-subset-v12.md:61`) |
| Missing class, opt-in (m08g) | `--missing-classes=runtime` | runs; `NoClassDefFoundError: Helper at Main.main(Main.java:5)` when used | yes (`README.md:235`) |
| `jsr`/`ret` in a major-49 class (JsrRet) | default | build 1: `JsrRet.main(…)V @0: subroutines (jsr) are not supported`; the JVM runs it | build error with good context; the limitation is undocumented (DX-008) |

### 6.5 Diagnostics findings

**DX-001 (P2): Jar classes that fail to parse are reported as "unloaded class".**
- Evidence: Executed and Source.
- Refs: `Analysis/Reachability.swift:538-543` (`try? loadClass`, `try? loadShell`); `Driver/LazyClassCatalog.swift:54-77` (the swallowed error carries the file and offset); `Driver/Build.swift:1386-1396` (under `--missing-classes=runtime` the class counts as provided because it is in the index, :1390); `Codegen/Codegen.swift:5784`.
- Raw: m04b, m04c, m04d, m04e, m05c and m05d all print the unloaded-class message. The directory inputs m04, m04f and m05e, and the main class read from a jar (m05b), give precise errors.
- Problem: a truncated, garbage or Java 27 `Helper.class` inside a jar is reported as `cannot compile call to unloaded class Helper`. The real cause (offset, bad magic, major 71) is lost, and `--missing-classes=runtime` does not help. A class reached only through reflection might be dropped silently (hypothesis).
- Fix: keep load errors in a map and either fail at once with the `ClassFileError`, as directory inputs do, or append `Helper is in <jar>!Helper.class but cannot be read: <error>` to every diagnostic that names the class.
- Test: in `ReachabilityTests`, a catalog whose `load` throws; the diagnostic contains the error.
- Acceptance: m04b, m04d and m05c print the class-file error with the `jar!entry` path.

**DX-002 (P2): ZIP errors print a library enum name with no file name.**
- Evidence: Executed and Source.
- Refs: `ClassFile/ClassIndex.swift:56,141,168` (ZIPFoundation `Archive` errors propagate unwrapped); `spacebound/Spacebound.swift:760-774` (prints the error description).
- Raw: m03, m03b and m03c, plus `raw/truncated-jars.log:3-12` (all 10 cut points print `Error: missingEndOfCentralDirectoryRecord`).
- Problem: there is no input path, no nested entry (m03c is `lib/bad.jar` inside `badnested.jar`) and no plain-language cause. With many jars on the command line, the user cannot tell which one is broken. A separate design question: a nested `.jar` entry that is not a zip fails the whole build, while the JVM would ignore a jar that is not on its class path.
- Fix: wrap archive errors, for example `<path>[!<entry>]: not a valid jar/zip (end of central directory not found; the file is truncated or not a zip)`.
- Acceptance: m03c names `badnested.jar!lib/bad.jar`.

**DX-003 (P3): `--stats-json` failures break the publish and exit contract.**
- Evidence: Executed and Source.
- Refs: `Driver/Build.swift:1894-1898` (publish), then :1919-1925 (stats written after publishing); :475-481 (raw `NSError` in the message); :1878-1890 (no stats on link failure); :1314 and :1671 (stats on compile errors).
- Raw: m10h; `raw/partial-outputs.log:3,6,8`.
- Problem: a build that exits 1 has already replaced `-o`, and tools that read the stats get nothing after a link failure.
- Fix: check the stats path's directory before compiling (exit 2); write stats before publishing, or downgrade a stats-write failure to a warning; write `linked: false` stats with the error on link failure; print `cannot write stats JSON to /nonexistent-dir/s.json: No such file or directory`.

**DX-004 (P3): Output-path problems are found only after the whole compile, and link errors print the entire command line.**
- Evidence: Executed and Source.
- Refs: `Driver/Build.swift:1869-1898` (no early check of `-o`); :145-146 (`clang failed: \(command)\n\(output)`, unbounded); :2384-2392.
- Raw: m10f (3,804 B, with the real cause in the last 3 lines naming `/nonexistent-dir/app.tmp.12763`); m10g; m10c (3,688 B for 46 objects).
- Problem: the message grows with one path per object, so a program with tens of thousands of classes prints megabytes before the linker's message, and the temp name is shown instead of `-o`.
- Fix: before compiling, check that `-o`'s directory exists and is writable and that `-o` is not a directory (exit 2). For link errors, print the linker output first and a summary such as `clang <N objects> … -o <output>`, and save the full command in the kept temp dir.

**DX-005 (P3): The nested-jar depth limit drops classes silently.**
- Evidence: Executed and Source.
- Refs: `ClassFile/ClassIndex.swift:138,165` (`depth < 8`); `ClassFile/ClassSource.swift:42,85,170`.
- Raw: m09-nest1/7/8 exit 0; m09-nest9/10 exit 1 with `main class not found: Hello`.
- Fix: warn or fail, naming the skipped `outer.jar!…!inner.jar`, and document the limit.

**DX-006 (P3): `-j 0` silently becomes 1, a negative value gives the wrong message, and there is no upper bound.**
- Evidence: Executed and Source.
- Refs: `Driver/Build.swift:514`; `spacebound/Spacebound.swift:67-68`.
- Raw: u09 (exit 0); u10 (`Missing value for '-j <jobs>'`); `raw/jobs-limit.log`.
- Fix: validate in `validate()` with "-j must be at least 1"; see SEC-007 for the cap.

**DX-007 (P3): Exit statuses are coarser than the README says.**
- Evidence: Executed and Source.
- Refs: `spacebound/Spacebound.swift:760-774` (ArgumentParser validation failures exit 2; everything else exits 1); `README.md:74`.
- Raw: m02, m02b, m02c, m06, m10, m10b, m10e, m10f, m10g and m10h exit 1 for environment, I/O or bad option values; u01-u08, u10 and u11 exit 2 as documented (u09 exits 0, DX-006); `raw/interrupt.log` shows 143 and 130.
- Problem: scripts cannot tell a compile error from a missing file or a bad `--clang` or `--jdk`.
- Fix: either document 1 as "the build failed (compile, link, I/O or environment)", or check paths and option values in `validate()` so they exit 2. Document that signals give 128+N and leave nothing at `-o`.

**DX-008 (P3): Lenient or undocumented class-file handling.**
- Evidence: Executed and Source.
- Refs: `ClassFile/ClassFile.swift:350-367` (a `LineNumberTable` whose count exceeds its data is truncated silently); `Analysis/Dataflow.swift:52,702-703` (`jsr`/`ret` rejected); `docs/beta-subset-v12.md:43` says class files of major 49-65 load.
- Raw: `raw/bad-classes-release.log:15-18`. The JVM runs JsrRet. LineTableTruncated builds and its trace shows `Unknown Source`, while the JVM rejects the class with `ClassFormatError`.
- Fix: document that `jsr`/`ret` (legal up to major 50) is rejected, and warn on malformed debug attributes, naming the class and attribute.

**DX-009 (P3): Messages that omit the source line, the cause or the fix.**
- Evidence: Executed and Source.
- Refs: `Codegen/Codegen.swift:5784` (gives class, method, descriptor and offset, but no line or hint); `Driver/Build.swift:289-298` (empty chain for entry points), :261 ("is not in the program"), :484-490 ("1 classes"), :128-129 (one message for "no manifest" and "no class has `main`"); `Driver/Universe.swift:95` (raw `DecodingError` dump, `raw/lib-integrity.log:6`); `Driver/OpenJDK.swift:800-801,842-851` (`Error: spacebound: …`).
- Raw: m08 and m08b (no `Main.java:5`, though m08g shows the line table has it); m08d and m08e; m08c; m06e; m10d and m10e; `raw/bad-classes-release.log:3` (BadCPIndex names only the class).
- Fix:
  - Add `(Main.java:5)` when a line table exists.
  - For unloaded classes, add "no input provides Helper; add the jar that has it, or pass --missing-classes=runtime".
  - Print `(entry point)` for roots of the why-chain.
  - Tell "no class has main" apart from "no Main-Class in the manifest".
  - Drop the inner `spacebound:` prefix.

**DX-010 (P3): Duplicate-class errors name only the second location, and a repeated input is not recognized.**
- Evidence: Executed and Source.
- Refs: `Driver/Universe.swift:186,204,230`.
- Raw: m07, m07b, m07c and m07d.
- Fix: print `duplicate class Dup: dup1.jar!Dup.class and dup2.jar!Dup.class`, and say when the same input path appears twice (or ignore the repeat).

**DX-011 (P3): The documentation contradicts the implementation.**
- Evidence: Source and Executed (`raw/lib-integrity.log:7` shows ABI 20).
- Contradictions:
  - Runtime ABI: `README.md:26,310` and `docs/beta-subset-v12.md:26` say 15; `Driver/Toolchain.swift:28` and `README.md:175` say 20.
  - `docs/compiler-performance.md:10-13` says damaged cache files only cost time (contradicted by SEC-001), and `README.md:138` calls the input-keyed objects "content-addressed".
  - `README.md:90` and the `-j` help text (`spacebound/Spacebound.swift:67`, `raw/u12-help.stdout`) describe "parallel Clang jobs", but `-j` also sets the codegen thread counts (`Build.swift:1056,1444,1644`).
- Fix: update the texts.

**DX-012 (P3, hypothesis): A misplaced binary traps or exits without a message.**
- Evidence: Source; not executed.
- Refs: `spacebound/Spacebound.swift:191-193`, and the same pattern at :251-252, :375-376, :496-497 and :672-673, throws `ExitCode(1)` with no message; `main()` treats `ExitCode` as "already printed" (:756-759). In this checkout's own build tree, the accessor SwiftPM generated calls `fatalError("unable to find bundle named spacebound_spacebound")` when the bundle is not next to the executable (`.build/out/Intermediates.noindex/spacebound.build/Release/spacebound-p.build/DerivedSources/resource_bundle_accessor.swift:44`). The accessor of the audited binary, built under `/tmp`, was not inspected and may differ. `README.md:42` says the binary stays in the repo.
- Fix: look for the bundle path before touching `Bundle.module`, and print "cannot find the Spacebound runtime next to <executable>".

## 7. Dependencies and toolchain

| Dependency | Resolved (`Package.resolved`) | Declared (`Package.swift`) | Role and notes |
|---|---|---|---|
| swift-argument-parser | 1.8.2 @ `6a52f3251125d74daf04fcbd5e6f08a75d074382` | `from: "1.5.0"` (:11), so anything below 2.0.0 | CLI parsing; its validation errors give exit 2 and its texts reach users directly (u02, u06, u07, u10). Latest version: not checked. |
| ZIPFoundation | 0.9.20 @ `22787ffb59de99e5dc1fbfe80b19c97a904ad48d` | `from: "0.9.19"` (:12), so any 0.x from 0.9.19 up, where minor releases may break | Reads every jar and nested jar: the only third-party code that parses input bytes. Its error enum names reach users (DX-002), and it inflates nested archives in memory (SEC-011). The ASan runs on 8 malformed jars and dirs reported nothing. Latest version: not checked. |

`.build/workspace-state.json` matches `Package.resolved` (checked in this session).

Implicit dependencies:

- Clang and ld: the first `clang` on `PATH`, or `--clang` (`Driver/Clang.swift:32-56`). Here that is Apple clang 21.0.0 through the `/usr/bin/clang` shim, with ld-27200 and `-lcompression` from the SDK (link line in `raw/m10c-clang-linkfail.stderr`). Identity is tracked by path, shim identity and version string (SEC-005).
- `ar`: run as `/usr/bin/env ar` (`Driver/Lib.swift:898-901`), resolved from `PATH` and recorded in no cache key or report.
- `java`: run as `/usr/bin/env java` for JDK discovery when neither `--jdk` nor `JAVA_HOME` is set (`Driver/OpenJDK.swift:511-514`; SEC-006).
- JDK 21 with jmods: Spacebound reads the jmods and the `release` file (`OpenJDK.swift:795-822`). Because of the private-field hooks, the JDK is effectively Corretto 21.0.11 (SEC-003).
- `objcopy` or `llvm-objcopy` for Swift libraries on Linux (`Driver/SwiftPackage.swift:194-198`).
- The Swift toolchain, Foundation (`Process`, `FileManager`) and SwiftPM's resource-bundle layout (DX-012).
- Python 3 for the check scripts (`README.md:37`), and javac for `scripts/build-runtime-classes.sh`. The checked-in `runtime/classes` matched their sources with Oracle 21.0.11 javac (`raw/runtime-classes-check.log`).
- CI: GitHub `macos-26` runners, whose Xcode and Clang float. Actions are pinned by major tag, not commit SHA (`actions/checkout@v7`, `actions/setup-java@v6` in `.github/workflows/ci.yml:21,24`; `actions/cache@v4` in `petclinic.yml:34`). The Corretto version is `java-version: 21`, which floats.

Maintenance notes:

- Pin the CI actions by SHA. Pin the CI JDK to an exact Corretto build and add a scheduled job against the latest 21.0.x, because the hooks depend on private JDK fields (SEC-003).
- Run `scripts/build-runtime-classes.sh --check` in CI. It is not referenced from `scripts/ci.sh` or any workflow, and `runtime/classes` holds 198 checked-in binaries.
- `Sources/Cache/SHA256.swift` is an in-house SHA-256 with NIST vectors, used for cache keys and the `.sbmeta` check. If SEC-001 adds hashing, consider the platform implementation for speed.
- Fix the runtime-ABI documentation drift (DX-011).
- Latest upstream versions of both packages and their advisories were not checked; no network lookups were made.

## 8. Not re-verified after the host reset

Everything in `cases/raw` dates from before the reset. The items below need fresh execution, on an idle machine, after the benchmarks finish. The scripts write into `cases/raw` and truncate the existing logs, so copy it aside first (for example `cp -R cases/raw cases/raw-2026-12-29`).

1. **Rebuild the evidence set.**

   ```sh
   git -C /Users/alex/Developer/spacebound archive c728d850 | (mkdir -p /tmp/sb-audit/src && tar -x -C /tmp/sb-audit/src)
   (cd /tmp/sb-audit/src && swift build -c release --scratch-path /tmp/sb-audit/build-release)
   cd /Users/alex/Developer/spacebound/docs/audit/spacebound/evidence/security-diagnostics/cases
   bash prepare.sh && bash run-matrix.sh && bash partial-outputs.sh && bash interrupt.sh && bash cache-integrity.sh \
     && bash concurrency.sh && bash lib-integrity.sh && bash reproducibility.sh && bash truncated-jars.sh \
     && bash run-bad-classes.sh && bash run-unsupported.sh && bash pipe-deadlock.sh
   ```

2. **SEC-003, Corretto side.** `LC_ALL=C grep -c -a st_birthtime_nsec <Corretto 21.0.11 home>/lib/modules` should be at least 1. On the Oracle side, confirm with `javap -p --module java.base sun.nio.fs.UnixFileAttributes | grep birthtime` (this starts a JVM).
3. **SEC-005, same `-o` after a switch.** In C8, rebuild to `$C/c8-a` after the switch and check `up_to_date` in its stats. The expectation is `true` (stale).
4. **SEC-007, thread and process counts.** On an idle machine, run `spacebound build --no-cache -j 256 <medium program> -o /tmp/x & sleep 3; ps -M $! | wc -l; pgrep -c clang`. Do not repeat `-j 5000` on a shared host. The jobs-limit input program is unknown.
5. **SEC-008, the exact branch.** A unit test of `Hierarchy.isClassAssignable(from: "java/lang/Integer", to: "java/lang/String")` with the default-JDK hierarchy.
6. **SEC-010.** Rerun C5 on Linux under `ulimit -v 4000000`.
7. **SEC-002, prune.** Create `<dir>/builds/old.txt` with `touch -t 202601010000`, run a build with 100 or more misses using `--cache-dir <dir>`, and check whether the file survived.
8. **SEC-011 and SEC-012.** Add the unit tests described under each finding; run them under ASan.
9. **SEC-013 cause.** `codesign -dv <binary> 2>&1 | grep Identifier` on two builds should show `<name>.tmp.<pid>`. Then copy the objects of one kept temp dir to a second directory, link each copy to `<dirA>/app` and `<dirB>/app` with the flags from `cases/uuid-experiment.sh:11`, and compare the results with `cmp`. Identical files rule out the object directory as a cause.
10. **DX-001, reflection-only class.** Build a jar that loads a truncated `Helper` only through `Class.forName("Helper")`, with `--reflection=app --missing-classes=runtime`, and check whether the build stays silent.
11. **Sanitizer instrumentation.** Rebuild per `cases/sanitizers.sh:5-6`, then `nm /tmp/sb-audit/secdiag/build-tsan/debug/spacebound | grep -c __tsan_init` (ASan: `__asan_init`). Rerun `bash sanitizers.sh tsan`, `bash sanitizers.sh asan`, and `BIN=/tmp/sb-audit/secdiag/build-asan/debug/spacebound TAG=asan bash run-bad-classes.sh`, so that ReceiverConfusion and ArgumentConfusion run under ASan.
12. **TMPDIR handling** (from `cases/interrupt.sh:3-5`). Run `TMPDIR=/tmp/sb-tmp spacebound build --no-cache --clang cases/fake-clang-linkfail.sh <in>/hello.jar -o /tmp/x` and see where "keeping temp files at" points.
13. **Orphaned Clang children after SIGTERM.** During `cases/interrupt.sh`, run `pgrep -P <pid> clang` before the kill and `pgrep -f spacebound-build-` after it.
