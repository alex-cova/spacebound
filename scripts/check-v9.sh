#!/usr/bin/env bash
# Beta v9 gate (needs javac and java 21 on PATH, plus that JDK's jmods).
# Runs the probes behind docs/beta-subset-v9.md: each is built with
# --reflection=full and its stdout, stderr, and exit status must match the
# JVM byte for byte. LogProbe is compared to a checked-in expectation because
# the no-op logger is a documented divergence. See fixtures/v9probe/README.md.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
FIX=fixtures/v9probe
OUT=$FIX/build
NATIVE_OUT=$SB_CHECK_TMP/spacebound-v9

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
JAVA_HOME=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
[ -n "$JAVA_HOME" ] || { echo "cannot find java.home"; exit 2; }

rm -rf "$OUT" "$NATIVE_OUT"
mkdir -p "$OUT/classes" "$OUT/api" "$OUT/patch" "$OUT/loader0" "$NATIVE_OUT"
javac --release 21 -d "$OUT/api" "$FIX"/logging-api/org/apache/commons/logging/*.java
javac --release 21 -cp "$OUT/api" -d "$OUT/classes" "$FIX"/src/*.java
# --release rejects --patch-module, hence -source/-target here.
javac -source 21 -target 21 --patch-module java.base="$FIX/loader0" \
  -d "$OUT/patch" "$FIX/loader0/java/lang/Loader0.java"
javac -source 21 -target 21 --patch-module java.base="$OUT/patch" \
  -d "$OUT/loader0" "$FIX/loader0/ClsLoader0Probe.java"

if [ "${1:-}" = --jvm-only ]; then
  # Fixture check for hosts that cannot build native binaries.
  for main in ClsProbe MethProbe DefProbe StmProbe CofProbe; do
    echo "== $main"; java -cp "$OUT/classes" "$main"
  done
  echo "== ClsLoader0Probe"
  java --patch-module java.base="$OUT/patch" -cp "$OUT/loader0" ClsLoader0Probe
  echo "JVM side only: nothing was compiled by spacebound"
  exit 0
fi

sb_build

fail=0
native() { # name main-class input-dir; leaves $name.sb.{out,err,exit}
  local name=$1 main=$2 dir=$3 code
  "$SPACEBOUND" build -o "$NATIVE_OUT/$name" --main-class "$main" --reflection=full --experimental-reflection \
    --jdk "$JAVA_HOME" "$dir" >"$NATIVE_OUT/$name.build.log" 2>&1 || {
    echo "FAIL $name: spacebound build failed"; tail -20 "$NATIVE_OUT/$name.build.log"; return 1
  }
  code=0
  "$NATIVE_OUT/$name" >"$NATIVE_OUT/$name.sb.out" 2>"$NATIVE_OUT/$name.sb.err" || code=$?
  echo "$code" >"$NATIVE_OUT/$name.sb.exit"
}
compare() { # name; diffs $name.want.* against $name.sb.*
  local name=$1 part bad=0
  for part in out err exit; do
    diff -u "$NATIVE_OUT/$name.want.$part" "$NATIVE_OUT/$name.sb.$part" || {
      echo "FAIL $name: $part differs"; bad=1
    }
  done
  if [ "$bad" = 0 ]; then echo "ok $name"; else fail=1; fi
}
isolate() { # name class...; copies those classes and their nested classes
  local dir="$NATIVE_OUT/iso-$1" cls; shift
  mkdir -p "$dir"
  for cls in "$@"; do
    find "$OUT/classes" -name "$cls.class" -o -name "$cls\$*.class" | while read -r f; do
      cp "$f" "$dir"/
    done
  done
}
check() { # name main-class input-dir java-args...
  local name=$1 main=$2 dir=$3 code=0; shift 3
  java "$@" "$main" >"$NATIVE_OUT/$name.want.out" 2>"$NATIVE_OUT/$name.want.err" || code=$?
  echo "$code" >"$NATIVE_OUT/$name.want.exit"
  if native "$name" "$main" "$dir"; then compare "$name"; else fail=1; fi
}

for main in ClsProbe MethProbe StmProbe CofProbe; do
  isolate "$main" "$main"
  check "$main" "$main" "$NATIVE_OUT/iso-$main" -cp "$NATIVE_OUT/iso-$main"
done
isolate DefProbe DefProbe MethProbe
check DefProbe DefProbe "$NATIVE_OUT/iso-DefProbe" -cp "$NATIVE_OUT/iso-DefProbe"

mkdir -p "$NATIVE_OUT/iso-loader0"
cp -R "$OUT/loader0/." "$OUT/patch/." "$NATIVE_OUT/iso-loader0/"
check ClsLoader0Probe ClsLoader0Probe "$NATIVE_OUT/iso-loader0" \
  --patch-module java.base="$OUT/patch" -cp "$OUT/loader0"

isolate LogProbe LogProbe
cp "$FIX/expected/LogProbe.out" "$NATIVE_OUT/LogProbe.want.out"
: >"$NATIVE_OUT/LogProbe.want.err"
echo 0 >"$NATIVE_OUT/LogProbe.want.exit"
if native LogProbe LogProbe "$NATIVE_OUT/iso-LogProbe"; then compare LogProbe; else fail=1; fi

if [ "$fail" = 0 ]; then echo "V9 PASSED"; else echo "V9 FAILED"; exit 1; fi
