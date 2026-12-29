#!/usr/bin/env bash
# Internal Driver gate for application roots. Use a frozen Beta JAR and JDK 21.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh
: "${JAVA_HOME:?Set JAVA_HOME to a JDK 21 with jmods}"
SPACEBOUND=${SPACEBOUND:-.build/release/spacebound}
work=$(mktemp -d "$SB_CHECK_TMP/spring-reflection.XXXXXX")
echo "Results in $work"
mkdir -p "$work/lib" "$work/app" "$work/dep"
unzip -q -j fixtures/boot/target/beta.jar 'BOOT-INF/lib/*.jar' -d "$work/lib"
"$JAVA_HOME/bin/javac" -cp "$work/lib/*" -d "$work/dep" fixtures/reflection-analysis/spring/dependency/*.java
"$JAVA_HOME/bin/jar" cf "$work/outside.jar" -C "$work/dep" .
"$JAVA_HOME/bin/javac" -cp "$work/lib/*" -d "$work/app" fixtures/reflection-analysis/spring/app/*.java
SPACEBOUND_SPRING_PROBE="$work" swift test --filter SpringReflectionTests.springRoots
export KEEP_JAR=1 SPACEBOUND
OUT="$work/app-baseline" scripts/check-boot.sh -O2 --no-cache --jdk "$JAVA_HOME" \
    --stats-json "$work/app-baseline/stats.json"
SPACEBOUND_BOOT_GATE="$work/inferred" swift test --filter SpringReflectionTests.buildSpringFixture
OUT="$work/comparison" BOOT_BINARY="$work/inferred/beta" scripts/check-boot.sh -O2 --no-cache
python3 - "$work" <<'PY'
import json
import pathlib
import sys

work = pathlib.Path(sys.argv[1])
baseline = json.loads((work / "app-baseline/stats.json").read_text())
inferred = json.loads((work / "inferred/stats.json").read_text())
before = set(baseline["reflection_application_methods"])
after = {row["target"] for row in inferred["reflection_requirements"]}
print("Application reflection roots", len(before), "->", len(after))
print("Reachable methods", baseline["methods_reachable"], "->", inferred["methods_reachable"])
print("Removed roots", *sorted(before - after), sep="\n")
print("New roots", *sorted(after - before), sep="\n")
if len(after) >= len(before):
    sys.exit("Expected fewer application reflection roots")
PY
