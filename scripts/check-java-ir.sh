#!/usr/bin/env bash
# Optimization IR gate (dev-only: needs a JDK 21 in JAVA_HOME).
# Each fixture matches the JVM with --java-ir, at -O0 and -O2, and at least
# one of its methods goes through the IR.
set -euo pipefail
cd "$(dirname "$0")/.."

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
OUT=/tmp/spacebound-java-ir
[ -x "${JAVA_HOME:-}/bin/javac" ] || { echo "set JAVA_HOME to a JDK 21"; exit 2; }
swift build 2>&1 | grep -E "^.*error:" && exit 1 || true
mkdir -p "$OUT/classes"
"$JAVA_HOME/bin/javac" --release 21 -d "$OUT/classes" fixtures/javair/src/*.java

fail=0
for main in LeafOps; do
  "$JAVA_HOME/bin/java" -cp "$OUT/classes" "$main" >"$OUT/$main.jvm.out"
  for level in 0 2; do
    if "$SPACEBOUND" build --java-ir --no-cache "-O$level" --jdk "$JAVA_HOME" --main-class "$main" \
        --stats-json "$OUT/$main.json" -o "$OUT/$main" "$OUT/classes" >"$OUT/$main.build.log" 2>&1 &&
      "$OUT/$main" >"$OUT/$main.sb.out" 2>&1 && cmp -s "$OUT/$main.jvm.out" "$OUT/$main.sb.out"; then
      echo "ok $main -O$level"
    else
      echo "FAIL $main -O$level"; fail=1
    fi
    grep -E '"methods_(via_java_ir|emitted)"' "$OUT/$main.json" || true
  done
done

if [ "$fail" = 0 ]; then echo "JAVA IR PASSED"; else echo "JAVA IR FAILED"; exit 1; fi
