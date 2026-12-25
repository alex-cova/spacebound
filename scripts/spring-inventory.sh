#!/usr/bin/env bash
# Build and run a Spring dependency injection program, or count what keeps it
# from building.
# Usage: scripts/spring-inventory.sh <directory with the jars> [build flags...]
# The jars: spring-core, -beans, -context, -aop and -expression, plus
# commons-logging and jspecify. docs/spring.md lists the measured versions.
# Exits with 1 if the program prints something else than on the JVM. Not in
# scripts/ci.sh, because the jars are not in the repository.
set -euo pipefail
[ $# -ge 1 ] || { sed -n '2,7s/^# //p' "$0"; exit 2; }
JARS=$(cd "$1" && pwd); shift
cd "$(dirname "$0")/.."

SPACEBOUND=${SPACEBOUND:-.build/release/spacebound}
OUT=/tmp/spacebound-spring-inventory
rm -rf "$OUT"; mkdir -p "$OUT/classes"
CP=$(printf '%s:' "$JARS"/*.jar)
javac --release 17 -cp "$CP" -d "$OUT/classes" fixtures/spring/probe/DiProbe.java
expected=$(java -cp "$OUT/classes:$CP" DiProbe)
echo "JVM: $expected"

if "$SPACEBOUND" build -o "$OUT/probe" --main-class DiProbe --missing-classes=runtime --reflection=app "$@" \
  "$OUT/classes" "$JARS"/*.jar >"$OUT/build.log" 2>&1; then
  status=0; output=$("$OUT/probe" 2>&1) || status=$?
  echo "native: $output (exit $status)"
  [ "$status" = 0 ] && [ "$output" = "$expected" ]; exit
fi
# One diagnostic a line: "<class>.<method><descriptor> [@offset]: <message>".
sed 's/^Error: //' "$OUT/build.log" | grep -E '^[^ ]+\([^ ]*\)[^ ]*( @[0-9]+)?: ' >"$OUT/errors" || {
  tail -20 "$OUT/build.log"; exit 1
}
echo "$(wc -l <"$OUT/errors" | tr -d ' ') build errors, in $OUT/errors. Most common:"
sed -E 's/^[^ ]+( @[0-9]+)?: //' "$OUT/errors" | sort | uniq -c | sort -rn | sed -n 1,15p
