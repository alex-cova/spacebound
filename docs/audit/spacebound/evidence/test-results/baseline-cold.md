| step | wall s | builds | build s | swift s | java+javac s | compiler cpu s | clang+ld cpu s | runtime compiles | ok | FAIL | exit |
|---|---|---|---|---|---|---|---|---|---|---|---|
| check-spring.sh | 289 | 182 | 639 | 2 | 35 | 1338 | 1254 | 0 | 356 | 1 | 1 |
| check-dev-profile.sh | 146 | 55 | 45 | 83 | 7 | 31 | 80 | 7 | 16 | 0 | 0 |
| check-java-ir.sh | 77 | 23 | 70 | 2 | 0 | 7 | 85 | 22 | 25 | 0 | 0 |
| check-https.sh | 68 | 4 | 28 | 3 | 6 | 95 | 104 | 0 | 9 | 0 | 0 |
| check-swift.sh | 66 | 15 | 28 | 31 | 1 | 35 | 57 | 4 | 25 | 0 | 0 |
| check-javabase.sh | 61 | 15 | 48 | 2 | 5 | 133 | 214 | 0 | 15 | 0 | 0 |
| check-jvm.sh | 55 | 54 | 38 | 2 | 6 | 27 | 54 | 1 | 54 | 0 | 0 |
| check-gc.sh | 38 | 23 | 16 | 2 | 3 | 27 | 22 | 0 | 86 | 0 | 0 |
| check-packs.sh | 38 | 18 | 19 | 16 | 2 | 3 | 20 | 5 | 13 | 0 | 0 |
| swift-test | 36 | 63 | 67 | 37 | 0 | 8 | 54 | 12 | 0 | 0 | 0 |
| check-xml.sh | 21 | 3 | 17 | 2 | 1 | 60 | 86 | 0 | 3 | 0 | 0 |
| check-reflection.sh | 20 | 7 | 15 | 2 | 1 | 46 | 23 | 0 | 7 | 0 | 0 |
| check-fwprobe.sh | 20 | 14 | 15 | 2 | 1 | 29 | 51 | 0 | 14 | 0 | 0 |
| check-classes.sh | 19 | 16 | 9 | 2 | 3 | 13 | 4 | 0 | 16 | 0 | 0 |
| check-phase8.sh | 18 | 13 | 14 | 2 | 1 | 1 | 12 | 4 | 14 | 0 | 0 |
| check-serialization.sh | 18 | 4 | 14 | 2 | 1 | 42 | 18 | 0 | 4 | 0 | 0 |
| check-core.sh | 17 | 14 | 9 | 2 | 2 | 16 | 26 | 0 | 14 | 0 | 0 |
| check-phase5.sh | 14 | 23 | 6 | 2 | 2 | 2 | 2 | 0 | 23 | 0 | 0 |
| check-happy.py | 14 | 19 | 51 | 0 | 0 | 39 | 105 | 5 | 17 | 0 | 0 |
| check-phase9.sh | 12 | 12 | 7 | 2 | 1 | 2 | 4 | 1 | 14 | 0 | 0 |
| check-watch.sh | 10 | 2 | 7 | 2 | 1 | 0 | 3 | 0 | 0 | 0 | 0 |
| check-enums.sh | 10 | 8 | 5 | 2 | 1 | 9 | 4 | 0 | 8 | 0 | 0 |
| check-streams.sh | 10 | 6 | 4 | 2 | 2 | 9 | 8 | 0 | 6 | 0 | 0 |
| check-v9.sh | 9 | 7 | 5 | 2 | 1 | 9 | 7 | 0 | 7 | 0 | 0 |
| check-phase6.sh | 9 | 16 | 4 | 2 | 1 | 1 | 1 | 0 | 16 | 0 | 0 |
| check-features.sh | 6 | 1 | 2 | 2 | 1 | 7 | 3 | 0 | 1 | 0 | 0 |
| check-phase4.sh | 5 | 7 | 2 | 2 | 0 | 1 | 1 | 0 | 7 | 0 | 0 |
| check-phase7.sh | 4 | 4 | 1 | 2 | 1 | 0 | 0 | 0 | 3 | 0 | 0 |
| check-long-names.sh | 3 | 2 | 1 | 2 | 0 | 0 | 0 | 0 | 2 | 0 | 0 |
| swift-build-release | 2 | 0 | 0 | 2 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| **total** | 1116 | 630 | 1188 | 219 | 84 | 1992 | 2303 | 61 | 775 | 1 |  |

Compiler stage seconds summed over all 630 invocations:

| stage | seconds |
|---|---|
| clang_modules_sum | 2857 |
| total | 1153 |
| clang | 578 |
| codegen | 372 |
| module_generation | 319 |
| pipeline_overlap | 218 |
| clang_support_sum | 209 |
| reachability | 189 |
| link | 68 |
| toolchain | 48 |
| load | 28 |
| stack_objects | 18 |
| layout | 16 |
| fingerprint_before | 14 |
| module_index | 11 |
| analyze | 11 |
| fingerprint_after | 9 |
| resources_and_launcher | 4 |
