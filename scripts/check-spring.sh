#!/usr/bin/env bash
# Class object and built-in class gate (needs javac and java 21 on PATH, plus that JDK's jmods).
# Builds each fixture with the default JDK slice and compares stdout, stderr,
# and exit status with the JVM, also while collecting garbage constantly.
set -euo pipefail
cd "$(dirname "$0")/.."

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
FIX=fixtures/spring
OUT=$FIX/build
NATIVE_OUT=/tmp/spacebound-spring

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
JAVA_HOME=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
[ -n "$JAVA_HOME" ] || { echo "cannot find java.home"; exit 2; }

swift build
rm -rf "$OUT" "$NATIVE_OUT"
mkdir -p "$OUT/classes" "$OUT/optional" "$NATIVE_OUT"
# The optional library is compiled against, then left out of the class path.
javac --release 17 -d "$OUT/optional" "$FIX"/missing/org/optional/*.java
OUT=$OUT/classes
javac --release 17 -cp "$FIX/build/optional" -d "$OUT" "$FIX"/src/*.java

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

MAINS="ReflectArrays ConcurrentMaps Locks PropertyEditors CollectionViews CauseChain References ExceptionMethods Locations Urls Formats Atomics ByteStreams FileStreams CharSequences ThreadLocals MethodReferences"
for main in $MAINS; do check "$main" "$main"; done
check MissingClasses MissingClasses --missing-classes=runtime
# Full reflection compiles every class in the inputs, but not every method of
# the JDK classes they use.
ALL=$OUT
for main in ConcurrentMaps CollectionViews BeanProperties Members; do
  OUT=$FIX/build/$main
  mkdir -p "$OUT"
  javac --release 17 -d "$OUT" "$FIX/src/$main.java"
  check "$main-reflection" "$main" --reflection=full
done
OUT=$ALL

# Without the option a class that nothing provides still fails the build.
if "$SPACEBOUND" build -o "$NATIVE_OUT/missing-error" --main-class MissingClasses --jdk "$JAVA_HOME" \
  "$OUT" >"$NATIVE_OUT/missing-error.log" 2>&1; then
  echo "FAIL missing-error: the build passed"; fail=1
elif grep -q "unloaded class org/optional/Widget" "$NATIVE_OUT/missing-error.log"; then
  echo "ok missing-error"
else
  echo "FAIL missing-error: unexpected diagnostics"; tail -20 "$NATIVE_OUT/missing-error.log"; fail=1
fi

export SPACEBOUND_GC_STRESS=50
for main in $MAINS; do check "$main-gc-stress" "$main"; done
check MissingClasses-gc-stress MissingClasses --missing-classes=runtime

if [ "$fail" = 0 ]; then echo "SPRING PASSED"; else echo "SPRING FAILED"; exit 1; fi
