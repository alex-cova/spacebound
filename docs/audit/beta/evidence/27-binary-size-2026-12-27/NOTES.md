# More binary size — 2026-12-27

Host: macOS 27.3 arm64 (Apple M1 Pro, 10 cores), Swift 6.4.4, Apple Clang
21.0.0, Amazon Corretto 21.0.11. Input: pinned Spring PetClinic Kotlin 4.2.0
Boot jar (`a2a84574`, 70,500,960 bytes), built with release Spacebound and JDK
21 (`--missing-classes=runtime --reflection=app`).

## Changes measured

- Local linkage where cross-module linking is not needed: vtables, reflection
  tables/arrays and annotation arrays are `private constant`; registration and
  reflection helpers, `<clinit>`, lambda metadata/trampolines/singletons,
  `<clinit>` state and non-constructor private methods of classes without nest
  attributes are `internal` (private constructors and nest-using private
  methods stay global because synthetic hooks and nestmates can call them).
- `--reflection=app` emits member/annotation tables only for reflected classes,
  expression classes and annotation types; other classes keep modifiers and
  nesting registration but no member tables. Named platform class literals and
  JAXP `FactoryFinder` providers join the reflected set so `Class.newInstance`
  and provider construction still find their constructors.
- Linker flags from the first pass remain (`-dead_strip -no_exported_symbols
  -x`).

## Results on PetClinic (fresh cache each)

| Level | File bytes | MiB | Build stats total | Gate wall | Clang | Text | Const | cstring | eh_frame |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| `-O0` | 805,162,352 | 767.9 | 192.6 s | 207.7 s | 78.5 s | 449.3 MB | 215.0 MB | 63.7 MB | 17.8 MB |
| `-O2` | 533,669,920 | 508.9 | 271.0 s | 281.7 s | 163.5 s | 187.9 MB | 215.2 MB | 52.5 MB | 21.3 MB |

Compared with the first pass (813,317,040 B / 775.6 MiB), `-O0` saves
8,154,688 B (-1.0%), mostly in `__DATA_CONST,__const` (-7.0 MB) and
`__cstring` (-2.7 MB). Compared with the original 1,004,911,344 B (958.4 MiB),
current `-O0` is -19.9% and `-O2` is -46.9%. `-O2` versus `-O0` saves 271.5 MB
(-33.7%) for +78.4 s stats build time (+40.7%, +74 s gate wall).

Reproduce with a fresh cache each level:
`SPACEBOUND=.build/release/spacebound` for `-O0`; for `-O2` a wrapper that runs
`spacebound build -O2 ...`; set `PETCLINIC_JAR` to the pinned jar,
`SPACEBOUND_BUILD=0`, `SPACEBOUND_JDK_HOME` to JDK 21, and a new
`NATIVE_OUT`/`SPACEBOUND_CACHE_DIR` per level, then run
`bash scripts/check-petclinic-kotlin.sh`. `o0-gate.log` and `o2-gate.log`
include `/usr/bin/time -l` totals.

Both levels pass the full PetClinic native HTTP gate (`o0-gate.log`,
`o2-gate.log`: `status=0`, all checks through `/actuator/health`). After the
changes, host verification also passed `scripts/check-spring.sh` (245 ok,
`SPRING PASSED`), `scripts/check-fwprobe.sh` (`FWPROBE PASSED`),
`scripts/check-serialization.sh` (`SERIALIZATION PASSED`), `swift test`
(162 tests) and `scripts/check-opt-levels.sh fwprobe` (identical at -O0/-O2).
`check-spring.sh` exposed and verified two app-mode details before the final
build: `ArrayList.class.newInstance()` needs the class-literal platform tables
and JAXP `TransformerFactoryImpl` needs its reflection constructor table.

## Biggest remaining item

`_spacebound_resource_data` in the launcher object is 213,020,097 bytes
(`resource-object.txt`), essentially all of `__TEXT,__const`; it embeds raw
nested `.jar` entries (~69.9 MB stored) plus their unpacked classes/resources.
That explains why reflection-table filtering moved `__DATA_CONST,__const` and
`__cstring` rather than `__TEXT,__const`, and why `-O2` still leaves a 509 MiB
binary.
