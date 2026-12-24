#!/usr/bin/env bash
# Framework-pattern gate (dev-only: needs javac and java on PATH).
# DI-style injection, proxy-through-reflection, and annotation-driven
# dispatch must match the JVM byte for byte; non-runtime annotations stay
# invisible, missing annotation types throw TypeNotPresentException, and
# unsupported member kinds throw loudly instead of miscompiling.
set -euo pipefail
cd "$(dirname "$0")/.."

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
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
check anno FwAnno
check annoclass FwAnnoClass
check annomissing FwAnnoMissing
check classquery FwClassQuery

# Class queries outside the closed-image metadata abort loudly at run time
# instead of miscompiling (no JVM diff by design).
for loud in "canontrap:FwClassQueryCanonTrap:java/lang/Class.getCanonicalName" \
    "tpvars:FwClassQueryTPVars:java/lang/Class.getTypeParameters" \
    "builtiniface:FwClassQueryBuiltinIface:java/lang/Class.getInterfaces" \
    "methodtp:FwClassQueryMethodTP:java/lang/reflect/Method.getTypeParameters"; do
  name=${loud%%:*}
  rest=${loud#*:}
  main=${rest%%:*}
  want=${rest#*:}
  isolate "$name" "$main"
  set +e
  "$SPACEBOUND" build -o "$NATIVE_OUT/$name" --main-class "$main" --reflection=full \
    --jdk "$JAVA_HOME" "$NATIVE_OUT/iso-$name" >"$NATIVE_OUT/$name.build.log" 2>&1
  code=$?
  set -e
  if [ "$code" != 0 ]; then
    echo "FAIL $name: spacebound build failed"; tail -5 "$NATIVE_OUT/$name.build.log"; fail=1; continue
  fi
  set +e
  "$NATIVE_OUT/$name" >"$NATIVE_OUT/$name.sb.out" 2>&1
  code=$?
  set -e
  if [ "$code" = 0 ]; then
    echo "FAIL $name: expected a loud abort, exited 0"; fail=1; continue
  fi
  grep -q "$want" "$NATIVE_OUT/$name.sb.out" || {
    echo "FAIL $name: loud trap missing"; cat "$NATIVE_OUT/$name.sb.out"; fail=1; continue
  }
  if [ "$fail" = 0 ]; then echo "ok $name (loud trap)"; fi
done

# Enum members are out of the annotation subset: the query must throw
# loudly at run time instead of miscompiling (no JVM diff by design).
isolate annoenum FwAnnoEnum
set +e
"$SPACEBOUND" build -o "$NATIVE_OUT/annoenum" --main-class FwAnnoEnum --reflection=full \
  --jdk "$JAVA_HOME" "$NATIVE_OUT/iso-annoenum" >"$NATIVE_OUT/annoenum.build.log" 2>&1
code=$?
set -e
if [ "$code" != 0 ]; then
  echo "FAIL annoenum: spacebound build failed"; tail -5 "$NATIVE_OUT/annoenum.build.log"; fail=1
else
  "$NATIVE_OUT/annoenum" >"$NATIVE_OUT/annoenum.sb.out" 2>&1 || {
    echo "FAIL annoenum: native run failed"; fail=1
  }
  grep -q "are not supported" "$NATIVE_OUT/annoenum.sb.out" || {
    echo "FAIL annoenum: loud throw missing"; cat "$NATIVE_OUT/annoenum.sb.out"; fail=1
  }
  if [ "$fail" = 0 ]; then echo "ok annoenum (loud throw)"; fi
fi

# A `Class` member naming a type outside the image throws
# TypeNotPresentException at query time (the JVM degrades instead, so this
# is a native-only assertion like the enum member above).
isolate missingmember FwAnnoMissingMember
set +e
"$SPACEBOUND" build -o "$NATIVE_OUT/missingmember" --main-class FwAnnoMissingMember --reflection=full \
  --jdk "$JAVA_HOME" "$NATIVE_OUT/iso-missingmember" >"$NATIVE_OUT/missingmember.build.log" 2>&1
code=$?
set -e
if [ "$code" != 0 ]; then
  echo "FAIL missingmember: spacebound build failed"; tail -5 "$NATIVE_OUT/missingmember.build.log"; fail=1
else
  "$NATIVE_OUT/missingmember" >"$NATIVE_OUT/missingmember.sb.out" 2>&1 || {
    echo "FAIL missingmember: native run failed"; fail=1
  }
  grep -q "TNP:lib.Missing" "$NATIVE_OUT/missingmember.sb.out" || {
    echo "FAIL missingmember: TNP missing"; cat "$NATIVE_OUT/missingmember.sb.out"; fail=1
  }
  if [ "$fail" = 0 ]; then echo "ok missingmember (TNP)"; fi
fi

if [ "$fail" = 0 ]; then echo "FWPROBE PASSED"; else echo "FWPROBE FAILED"; exit 1; fi
