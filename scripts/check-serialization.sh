#!/usr/bin/env bash
# Basic object serialization gate (needs javac/java and a JDK 21 with jmods).
# Round-trips values, arrays, collections, Serializable objects/cycles,
# primitive stream methods, reset/readLine/protocol-v2 and ObjectStreamClass
# descriptors, proxies and lambdas with the JDK's own object streams, and compares stdout, stderr and
# exit status with the JVM. A JVM and a native program also read each other's files.
set -euo pipefail
cd "$(dirname "$0")/.."

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
FIX=fixtures/serialization
OUT=$FIX/build
NATIVE_OUT=/tmp/spacebound-serialization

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

check SerializationLimits SerializationLimits
for name in StreamedClasses ProxyObjects WrittenLambdas NamedByLambda; do check $name $name; done

exchange() {
  local base="$NATIVE_OUT/ExchangedObjects" by
  if ! "$SPACEBOUND" build -o "$base" --main-class ExchangedObjects --jdk "$JAVA_HOME" "$OUT" >"$base.build.log" 2>&1; then
    echo "FAIL ExchangedObjects: spacebound build failed"; tail -20 "$base.build.log"; fail=1; return
  fi
  java -cp "$OUT" ExchangedObjects write "$base.jvm"
  "$base" write "$base.native" || { echo "FAIL ExchangedObjects: nothing written"; fail=1; return; }
  if ! cmp "$base.jvm" "$base.native"; then echo "FAIL ExchangedObjects: other bytes than the JVM's"; fail=1; return; fi
  for by in jvm native; do
    java -cp "$OUT" ExchangedObjects read "$base.$by" >"$base.want"
    "$base" read "$base.$by" >"$base.got" 2>&1 || true
    diff -u "$base.want" "$base.got" || { echo "FAIL ExchangedObjects: read from the $by file"; fail=1; return; }
  done
  echo "ok ExchangedObjects"
}
exchange

if [ "$fail" = 0 ]; then echo "SERIALIZATION PASSED"; else echo "SERIALIZATION FAILED"; exit 1; fi
