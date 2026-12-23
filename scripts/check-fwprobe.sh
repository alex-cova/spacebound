#!/usr/bin/env bash
# Framework-pattern gate (dev-only: needs javac and java on PATH).
# DI-style injection and proxy-through-reflection must match the JVM byte
# for byte; annotation-driven dispatch must fail the build with the precise
# P1 diagnostic (annotations are out of subset).
set -euo pipefail
cd "$(dirname "$0")/.."

SPACEBOUND=.build/debug/spacebound
FIX=fixtures/fwprobe
OUT=$FIX/build
NATIVE_OUT=/tmp/spacebound-fwprobe

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
JAVA_HOME=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
[ -n "$JAVA_HOME" ] || { echo "cannot find java.home"; exit 2; }

swift build 2>&1 | grep -E "^.*error:" && exit 1 || true
mkdir -p "$OUT" "$NATIVE_OUT"
rm -f "$OUT"/*.class
javac -d "$OUT" "$FIX"/src/*.java

fail=0
isolate() { # name main-class; copies only that probe's classes
  local name=$1 main=$2
  rm -rf "$NATIVE_OUT/iso-$name"
  mkdir -p "$NATIVE_OUT/iso-$name"
  cp "$OUT"/"$main".class "$OUT"/"$main"'$'*.class "$NATIVE_OUT/iso-$name"/ 2>/dev/null || true
}
check() { # name main-class
  local name=$1 main=$2
  isolate "$name" "$main"
  local dir="$NATIVE_OUT/iso-$name"
  set +e
  java -cp "$dir" "$main" >"$NATIVE_OUT/$name.jvm.out" 2>"$NATIVE_OUT/$name.jvm.err"
  local jvm_exit=$?
  set -e
  "$SPACEBOUND" build -o "$NATIVE_OUT/$name" --main-class "$main" --reflection=full \
    --jdk "$JAVA_HOME" "$dir" >"$NATIVE_OUT/$name.build.log" 2>&1 || {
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

check inject FwInject
check proxy FwProxy

# Annotations stay out of subset: the build must reject getAnnotation
# precisely instead of miscompiling.
isolate anno FwAnno
set +e
"$SPACEBOUND" build -o "$NATIVE_OUT/anno" --main-class FwAnno --reflection=full \
  --jdk "$JAVA_HOME" "$NATIVE_OUT/iso-anno" >"$NATIVE_OUT/anno.build.log" 2>&1
code=$?
set -e
if [ "$code" = 0 ]; then
  echo "FAIL anno: expected rejection, build succeeded"; fail=1
elif ! grep -q "cannot compile call to unloaded class java/lang/reflect/Method" "$NATIVE_OUT/anno.build.log"; then
  echo "FAIL anno: wrong diagnostic"; cat "$NATIVE_OUT/anno.build.log"; fail=1
else
  echo "ok anno (rejected with precise diagnostic)"
fi

if [ "$fail" = 0 ]; then echo "FWPROBE PASSED"; else echo "FWPROBE FAILED"; exit 1; fi
