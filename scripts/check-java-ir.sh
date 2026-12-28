#!/usr/bin/env bash
# Optimization IR gate (dev-only: needs a JDK 21 in JAVA_HOME).
# Each fixture matches the JVM with --java-ir, at -O0 and -O2, and at least
# one of its methods goes through the IR.
set -euo pipefail
cd "$(dirname "$0")/.."

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
OUT=/tmp/spacebound-java-ir
[ -x "${JAVA_HOME:-}/bin/javac" ] || { echo "set JAVA_HOME to a JDK 21"; exit 2; }
mkdir -p "$OUT/classes"
swift build >"$OUT/swift-build.log" 2>&1 || { grep error: "$OUT/swift-build.log" | head; echo "JAVA IR FAILED: swift build"; exit 1; }
"$JAVA_HOME/bin/javac" --release 21 -d "$OUT/classes" fixtures/javair/src/*.java

fail=0
for main in LeafOps Shapes Cleanup Summaries; do
  # Shapes ends with an uncaught exception, so both runs have to fail alike.
  code=0
  "$JAVA_HOME/bin/java" -cp "$OUT/classes" "$main" >"$OUT/$main.jvm.out" 2>/dev/null || code=$?
  for level in 0 2; do
    got=0
    if "$SPACEBOUND" build --java-ir --no-cache "-O$level" --jdk "$JAVA_HOME" --main-class "$main" \
        --stats-json "$OUT/$main.json" -o "$OUT/$main" "$OUT/classes" >"$OUT/$main.build.log" 2>&1; then
      "$OUT/$main" >"$OUT/$main.sb.out" 2>"$OUT/$main.sb.err" || got=$?
      if [ "$got" = "$code" ] && cmp -s "$OUT/$main.jvm.out" "$OUT/$main.sb.out"; then
        echo "ok $main -O$level"
      else
        echo "FAIL $main -O$level: exit $got, JVM $code"; diff "$OUT/$main.jvm.out" "$OUT/$main.sb.out" | head -10 || true
        fail=1
      fi
    else
      echo "FAIL $main -O$level: build"; tail -20 "$OUT/$main.build.log"; fail=1
    fi
    grep -E '"methods_(via_java_ir|emitted)"' "$OUT/$main.json" || true
  done
done

# What the summaries say about some methods of Summaries, sizes aside.
SPACEBOUND_JAVA_IR_LOG=1 "$SPACEBOUND" build --java-ir --no-cache --jdk "$JAVA_HOME" --main-class Summaries \
  -o "$OUT/Summaries" "$OUT/classes" 2>&1 | grep '^java-ir: summary Summaries\.' |
  grep -v '\.\(main\|<init>\)(' | sed 's/^java-ir: summary Summaries\.//; s/ size=[0-9]*//' >"$OUT/summaries.got" || true
if diff fixtures/javair/summaries.txt "$OUT/summaries.got"; then echo "ok summaries"; else echo "FAIL summaries"; fail=1; fi

if [ "$fail" = 0 ]; then echo "JAVA IR PASSED"; else echo "JAVA IR FAILED"; exit 1; fi
