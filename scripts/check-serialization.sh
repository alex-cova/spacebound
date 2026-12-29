#!/usr/bin/env bash
# Basic object serialization gate (needs javac/java and a JDK 21 with jmods).
# Round-trips values, arrays, collections, Serializable objects/cycles,
# primitive stream methods, reset/readLine/protocol-v2 and ObjectStreamClass
# descriptors in Spacebound's own documented wire format, and compares stdout,
# stderr and exit status with the JVM.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
FIX=fixtures/serialization
OUT=$FIX/build
NATIVE_OUT=$SB_CHECK_TMP/spacebound-serialization

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
JAVA_HOME=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
[ -n "$JAVA_HOME" ] || { echo "cannot find java.home"; exit 2; }
[ -f "$JAVA_HOME/jmods/java.base.jmod" ] || {
  echo "JDK has no jmods/java.base.jmod ($JAVA_HOME)"; exit 2; }

swift build 2>&1 | grep -E "^.*error:" && exit 1 || true
rm -rf "$OUT" "$NATIVE_OUT"
mkdir -p "$OUT" "$NATIVE_OUT"
javac --release 21 -d "$OUT" "$FIX"/src/*.java

fail=0
check() { # name main-class [build flags...]
  local name=$1 main=$2 want=0 got=0 part bad=0; shift 2
  local base="$NATIVE_OUT/$name"
  java -cp "$OUT" "$main" >"$base.want.out" 2>"$base.want.err" || want=$?
  if ! "$SPACEBOUND" build -o "$base" --main-class "$main" --jdk "$JAVA_HOME" "$@" "$OUT" \
    >"$base.build.log" 2>&1; then
    echo "FAIL $name: spacebound build failed"; tail -20 "$base.build.log"; fail=1; return
  fi
  "$base" >"$base.got.out" 2>"$base.got.err" || got=$?
  for part in out err; do
    diff -u "$base.want.$part" "$base.got.$part" || { echo "FAIL $name: std$part differs"; bad=1; }
  done
  [ "$want" = "$got" ] || { echo "FAIL $name: exit $want (JVM) vs $got (spacebound)"; bad=1; }
  if [ "$bad" = 0 ]; then echo "ok $name"; else fail=1; fi
}

check ObjectStreams ObjectStreams
check SerializationHooks SerializationHooks
check ObjectSuid ObjectSuid

check_expected() { # name main expected-output
  local name=$1 main=$2 expected=$3 bad=0
  local base="$NATIVE_OUT/$name"
  if ! "$SPACEBOUND" build -o "$base" --main-class "$main" --jdk "$JAVA_HOME" "$OUT" \
    >"$base.build.log" 2>&1; then
    echo "FAIL $name: spacebound build failed"; tail -20 "$base.build.log"; fail=1; return
  fi
  if ! "$base" >"$base.got.out" 2>"$base.got.err"; then
    echo "FAIL $name: nonzero exit"; cat "$base.got.err"; fail=1; return
  fi
  if ! diff -u "$expected" "$base.got.out"; then echo "FAIL $name: output differs"; bad=1; fi
  if [ -s "$base.got.err" ]; then echo "FAIL $name: unexpected stderr"; cat "$base.got.err"; bad=1; fi
  if [ "$bad" = 0 ]; then echo "ok $name"; else fail=1; fi
}

check_expected SerializationLimits SerializationLimits "$FIX/expected/SerializationLimits.out"

if [ "$fail" = 0 ]; then echo "SERIALIZATION PASSED"; else echo "SERIALIZATION FAILED"; exit 1; fi
