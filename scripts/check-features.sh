#!/usr/bin/env bash
# Language catalogue gate: features.jar JVM vs native parity for feature.Main.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
NATIVE_OUT=$SB_CHECK_TMP/spacebound-features
MAIN=feature.Main

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
command -v jar >/dev/null || { echo "need jar on PATH"; exit 2; }
java_major=$(java -version 2>&1 | sed -n '1s/.*version "\([0-9][0-9]*\).*/\1/p')
if [ -z "$java_major" ]; then
  java_major=$(java -version 2>&1 | sed -n '1s/.*version "1\.\([0-9][0-9]*\).*/\1/p')
fi
if [ "$java_major" != 21 ]; then
  echo "check-features.sh needs JDK 21 (found ${java_major:-unknown}); put JDK 21 on JAVA_HOME and PATH" >&2
  exit 2
fi

swift build 2>&1 | grep -E "^.*error:" && exit 1 || true
"$(dirname "$0")/build-features-jar.sh"
[ -f features.jar ] || { echo "need features.jar"; exit 2; }

mkdir -p "$NATIVE_OUT"
fail=0

set +e
java -jar features.jar >"$NATIVE_OUT/features.jvm.out" 2>"$NATIVE_OUT/features.jvm.err"
jvm_exit=$?
set -e

"$SPACEBOUND" build features.jar -o "$NATIVE_OUT/features" --main-class "$MAIN" \
  >"$NATIVE_OUT/features.build.log" 2>&1 || {
  echo "FAIL features: spacebound build failed"; cat "$NATIVE_OUT/features.build.log"; exit 1
}

set +e
"$NATIVE_OUT/features" >"$NATIVE_OUT/features.sb.out" 2>"$NATIVE_OUT/features.sb.err"
sb_exit=$?
set -e

cmp -s "$NATIVE_OUT/features.jvm.out" "$NATIVE_OUT/features.sb.out" || {
  echo "FAIL features: stdout differs"; fail=1
}
cmp -s "$NATIVE_OUT/features.jvm.err" "$NATIVE_OUT/features.sb.err" || {
  echo "FAIL features: stderr differs"; fail=1
}
if [ "$jvm_exit" != "$sb_exit" ]; then
  echo "FAIL features: exit $jvm_exit (JVM) vs $sb_exit (spacebound)"; fail=1
fi

if [ "$fail" = 0 ]; then echo "ok features (exit $sb_exit)"; fi
exit "$fail"