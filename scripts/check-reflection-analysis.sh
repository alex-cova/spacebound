#!/usr/bin/env bash
# Compare runtime behavior with the JVM before changing reflection roots.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh
SPACEBOUND=${SPACEBOUND:-.build/release/spacebound}
JDK=${SPACEBOUND_JDK_HOME:-${JAVA_HOME:?Set JAVA_HOME to a JDK with jmods}}
out=$(mktemp -d "$SB_CHECK_TMP/reflection-analysis.XXXXXX")
echo "Results in $out"
mkdir "$out/classes"
"$JDK/bin/javac" -d "$out/classes" fixtures/reflection-analysis/*.java
failed=0
for probe in ReflectionMembers InheritedProperty; do
  "$JDK/bin/java" -cp "$out/classes" "$probe" >"$out/$probe.jvm"
  for level in O0 O2; do
    binary="$out/$probe-$level"
    if "$SPACEBOUND" build --main-class "$probe" --jdk "$JDK" --reflection=app \
        --no-cache "-$level" -o "$binary" "$out/classes" >"$binary.log" 2>&1 &&
        "$binary" >"$binary.out" 2>"$binary.err" &&
        diff -u "$out/$probe.jvm" "$binary.out"; then
      echo "ok $probe $level"
    else
      echo "FAIL $probe $level"
      tail -n 8 "$binary.log"
      if [ -f "$binary.err" ]; then tail -n 8 "$binary.err"; fi
      failed=1
    fi
  done
done
exit "$failed"
