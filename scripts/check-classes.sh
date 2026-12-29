#!/usr/bin/env bash
# Class object and built-in class gate (needs javac and java 21 on PATH, plus that JDK's jmods).
# Builds each fixture with the default JDK slice and compares stdout, stderr,
# and exit status with the JVM, also while collecting garbage constantly.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
FIX=fixtures/classes
OUT=$FIX/build
NATIVE_OUT=$SB_CHECK_TMP/spacebound-classes

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
JAVA_HOME=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
[ -n "$JAVA_HOME" ] || { echo "cannot find java.home"; exit 2; }

swift build
rm -rf "$OUT" "$NATIVE_OUT"
mkdir -p "$OUT" "$NATIVE_OUT"
javac --release 17 -d "$OUT" "$FIX"/src/*.java

fail=0
check() { # name main-class [build flags...]
  local name=$1 main=$2 want=0 got=0 part bad=0; shift 2
  local base="$NATIVE_OUT/$name"
  java -cp "$OUT" "$main" >"$base.want.out" 2>"$base.want.err" || want=$?
  "$SPACEBOUND" build -o "$base" --main-class "$main" --jdk "$JAVA_HOME" "$@" "$OUT" \
    >"$base.build.log" 2>&1 || {
    echo "FAIL $name: spacebound build failed"; tail -20 "$base.build.log"; fail=1; return
  }
  "$base" >"$base.got.out" 2>"$base.got.err" || got=$?
  for part in out err; do
    diff -u "$base.want.$part" "$base.got.$part" || { echo "FAIL $name: std$part differs"; bad=1; }
  done
  [ "$want" = "$got" ] || { echo "FAIL $name: exit $want (JVM) vs $got (spacebound)"; bad=1; }
  if [ "$bad" = 0 ]; then echo "ok $name"; else fail=1; fi
}

for main in ClassPrint ClassUse BuiltinInterfaces RecordValues InitRace InitOrder; do
  check "$main" "$main"
  check "$main-reflection" "$main" --reflection=full
done
export SPACEBOUND_GC_STRESS=50
check ClassPrint-gc-stress ClassPrint
check BuiltinInterfaces-gc-stress BuiltinInterfaces
check InitRace-gc-stress InitRace
check InitOrder-gc-stress InitOrder

if [ "$fail" = 0 ]; then echo "CLASSES PASSED"; else echo "CLASSES FAILED"; exit 1; fi
