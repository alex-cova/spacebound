#!/usr/bin/env bash
# Reflection differential gate (dev-only: needs javac and java on PATH).
# Records JVM baselines for the field and method/constructor probes, builds
# each with --reflection=full, and diffs stdout, stderr, and exit status
# byte for byte.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
FIX=fixtures/reflection
OUT=$FIX/build
NATIVE_OUT=$SB_CHECK_TMP/spacebound-reflection

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
JAVA_HOME=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
[ -n "$JAVA_HOME" ] || { echo "cannot find java.home"; exit 2; }

sb_build
mkdir -p "$OUT" "$NATIVE_OUT"
rm -f "$OUT"/*.class "$OUT"/pkg/*.class
# The classes with parameter names are a second input, inside the first.
rm -rf "$OUT/parameters"
mkdir -p "$OUT/pkg"
javac -d "$OUT" "$FIX"/src/*.java "$FIX"/src/pkg/*.java

fail=0
check() { # name main-class [classes]
  local name=$1 main=$2 classes=${3:-$OUT}
  set +e
  java -cp "$classes" "$main" >"$NATIVE_OUT/$name.jvm.out" 2>"$NATIVE_OUT/$name.jvm.err"
  local jvm_exit=$?
  set -e
  "$SPACEBOUND" build -o "$NATIVE_OUT/$name" --main-class "$main" --reflection=full \
    --jdk "$JAVA_HOME" "$classes" >"$NATIVE_OUT/$name.build.log" 2>&1 || {
    echo "FAIL $name: spacebound build failed (exit $?)"; tail -5 "$NATIVE_OUT/$name.build.log"; fail=1; return
  }
  set +e
  "$NATIVE_OUT/$name" >"$NATIVE_OUT/$name.sb.out" 2>"$NATIVE_OUT/$name.sb.err"
  local sb_exit=$?
  set -e
  cmp -s "$NATIVE_OUT/$name.jvm.out" "$NATIVE_OUT/$name.sb.out" || { echo "FAIL $name: stdout differs"; diff "$NATIVE_OUT/$name.jvm.out" "$NATIVE_OUT/$name.sb.out" | head -10; fail=1; }
  cmp -s "$NATIVE_OUT/$name.jvm.err" "$NATIVE_OUT/$name.sb.err" || { echo "FAIL $name: stderr differs"; fail=1; }
  if [ "$jvm_exit" != "$sb_exit" ]; then echo "FAIL $name: exit $jvm_exit (JVM) vs $sb_exit (spacebound)"; fail=1; fi
  if [ "$fail" = 0 ]; then echo "ok $name (exit $sb_exit)"; fi
}

check fields ReflFields
check lookups ReflLookups
check many-parameters ReflManyParameters
check invoke ReflInvoke
check calls ReflectCalls
check repeatable-annotations RepeatableAnnotations
check inherited ReflInherited
mkdir -p "$OUT/parameters"
javac -parameters -d "$OUT/parameters" "$FIX/src/ReflInherited.java"
check inherited-parameters ReflInherited "$OUT/parameters"

if [ "$fail" = 0 ]; then echo "REFLECTION PASSED"; else echo "REFLECTION FAILED"; exit 1; fi
