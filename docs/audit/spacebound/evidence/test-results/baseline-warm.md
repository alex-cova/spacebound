| step | wall s | builds | build s | swift s | java+javac s | compiler cpu s | clang+ld cpu s | runtime compiles | ok | FAIL | exit |
|---|---|---|---|---|---|---|---|---|---|---|---|
| check-dev-profile.sh | 139 | 55 | 39 | 81 | 7 | 20 | 44 | 7 | 16 | 0 | 0 |
| check-spring.sh | 134 | 182 | 212 | 2 | 32 | 396 | 72 | 0 | 356 | 1 | 1 |
| swift-build-release | 76 | 0 | 0 | 76 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| check-java-ir.sh | 76 | 23 | 68 | 2 | 0 | 7 | 84 | 22 | 25 | 0 | 0 |
| check-https.sh | 46 | 4 | 8 | 2 | 6 | 25 | 5 | 0 | 9 | 0 | 0 |
| check-swift.sh | 40 | 15 | 7 | 25 | 1 | 9 | 1 | 0 | 25 | 0 | 0 |
| check-gc.sh | 34 | 23 | 12 | 2 | 3 | 19 | 3 | 0 | 86 | 0 | 0 |
| check-jvm.sh | 32 | 54 | 14 | 2 | 6 | 11 | 3 | 0 | 54 | 0 | 0 |
| check-javabase.sh | 27 | 15 | 14 | 2 | 5 | 33 | 7 | 0 | 15 | 0 | 0 |
| check-packs.sh | 23 | 18 | 19 | 2 | 2 | 3 | 20 | 5 | 13 | 0 | 0 |
| swift-test | 22 | 63 | 68 | 22 | 0 | 8 | 55 | 12 | 0 | 0 | 0 |
| check-phase8.sh | 18 | 13 | 14 | 2 | 1 | 1 | 12 | 4 | 14 | 0 | 0 |
| check-classes.sh | 17 | 16 | 7 | 2 | 3 | 10 | 2 | 0 | 16 | 0 | 0 |
| check-core.sh | 13 | 14 | 6 | 2 | 2 | 8 | 2 | 0 | 14 | 0 | 0 |
| check-phase9.sh | 11 | 12 | 6 | 2 | 1 | 1 | 3 | 1 | 14 | 0 | 0 |
| check-watch.sh | 10 | 2 | 7 | 2 | 1 | 0 | 3 | 0 | 0 | 0 | 0 |
| check-streams.sh | 8 | 6 | 3 | 2 | 2 | 5 | 1 | 0 | 6 | 0 | 0 |
| check-serialization.sh | 8 | 4 | 4 | 2 | 1 | 12 | 2 | 0 | 4 | 0 | 0 |
| check-enums.sh | 8 | 8 | 4 | 2 | 1 | 6 | 1 | 0 | 8 | 0 | 0 |
| check-xml.sh | 8 | 3 | 5 | 2 | 1 | 13 | 2 | 0 | 3 | 0 | 0 |
| check-v9.sh | 8 | 7 | 3 | 2 | 1 | 3 | 1 | 0 | 7 | 0 | 0 |
| check-phase5.sh | 7 | 23 | 2 | 2 | 2 | 1 | 0 | 0 | 23 | 0 | 0 |
| check-phase6.sh | 5 | 16 | 2 | 2 | 1 | 0 | 0 | 0 | 16 | 0 | 0 |
| check-fwprobe.sh | 5 | 14 | 1 | 2 | 1 | 0 | 0 | 0 | 14 | 0 | 0 |
| check-reflection.sh | 4 | 7 | 1 | 2 | 1 | 0 | 0 | 0 | 7 | 0 | 0 |
| check-phase7.sh | 4 | 4 | 1 | 2 | 1 | 0 | 0 | 0 | 3 | 0 | 0 |
| check-features.sh | 3 | 1 | 1 | 2 | 1 | 2 | 0 | 0 | 1 | 0 | 0 |
| check-phase4.sh | 3 | 7 | 1 | 2 | 0 | 0 | 0 | 0 | 7 | 0 | 0 |
| check-long-names.sh | 3 | 2 | 1 | 2 | 0 | 0 | 0 | 0 | 2 | 0 | 0 |
| check-happy.py | 3 | 19 | 9 | 0 | 0 | 11 | 3 | 0 | 17 | 0 | 0 |
| **total** | 798 | 630 | 538 | 256 | 80 | 607 | 327 | 51 | 775 | 1 |  |

Compiler stage seconds summed over all 630 invocations:

| stage | seconds |
|---|---|
| total | 505 |
| clang | 147 |
| clang_support_sum | 147 |
| reachability | 96 |
| codegen | 59 |
| link | 57 |
| clang_modules_sum | 56 |
| toolchain | 47 |
| load | 24 |
| module_generation | 18 |
| stack_objects | 15 |
| fingerprint_before | 12 |
| module_index | 11 |
| analyze | 9 |
| fingerprint_after | 8 |
| layout | 7 |
| resources_and_launcher | 3 |
| pipeline_overlap | 0 |
