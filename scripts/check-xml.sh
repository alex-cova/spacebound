#!/usr/bin/env bash
# JAXP gate (dev-only: needs javac, java, and a JDK 21 with jmods).
# DOM, SAX, XPath, Transformer, StAX, XML Schema validation and custom
# SchemaFactory providers must match the JVM byte for byte, including the
# parser's stderr message on malformed XML.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
FIX=fixtures/xml
OUT=$FIX/build
NATIVE_OUT=$SB_CHECK_TMP/spacebound-xml

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
JAVA_HOME=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
[ -n "$JAVA_HOME" ] || { echo "cannot find java.home"; exit 2; }
[ -f "$JAVA_HOME/jmods/java.base.jmod" ] || {
  echo "JDK has no jmods/java.base.jmod ($JAVA_HOME)"; exit 2; }
[ -f "$JAVA_HOME/jmods/java.xml.jmod" ] || {
  echo "JDK has no jmods/java.xml.jmod ($JAVA_HOME)"; exit 2; }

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

check XmlCore XmlCore
check XmlCore-documents XmlCore --reflection=app
# The narrow Beta path remains JDK-free: XML classes are unloaded and named.
if "$SPACEBOUND" build --no-default-jdk --main-class XmlCore -o "$NATIVE_OUT/XmlCore-nojdk" "$OUT" \
  >"$NATIVE_OUT/XmlCore.nojdk.log" 2>&1; then
  echo "FAIL XmlCore-no-default-jdk: build passed"; fail=1
elif grep -q "unloaded class javax/xml/parsers/DocumentBuilderFactory" "$NATIVE_OUT/XmlCore.nojdk.log"; then
  echo "ok XmlCore-no-default-jdk (rejected)"
else
  echo "FAIL XmlCore-no-default-jdk: unexpected diagnostics"
  head -10 "$NATIVE_OUT/XmlCore.nojdk.log"; fail=1
fi

if [ "$fail" = 0 ]; then echo "XML PASSED"; else echo "XML FAILED"; exit 1; fi
