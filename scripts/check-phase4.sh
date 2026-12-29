#!/usr/bin/env bash
# Phase-4 gate (needs javac and java on PATH; scripts/ci.sh runs it).
# Rebuilds fixtures, records JVM baselines, builds each with spacebound, and
# diffs stdout, stderr, and exit status byte for byte.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
FIX=fixtures/phase4
OUT=$FIX/build
NATIVE_OUT=$SB_CHECK_TMP/spacebound-phase4

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }

swift build 2>&1 | grep -E "^.*error:" && exit 1 || true
mkdir -p "$OUT" "$NATIVE_OUT"
javac --release 17 -d "$OUT" "$FIX"/src/*.java

fail=0
check() { # name main-class
  local name=$1 main=$2
  set +e
  java -cp "$OUT" "$main" >"$NATIVE_OUT/$name.jvm.out" 2>"$NATIVE_OUT/$name.jvm.err"
  local jvm_exit=$?
  set -e
  "$SPACEBOUND" build -o "$NATIVE_OUT/$name" --main-class "$main" "$OUT" >"$NATIVE_OUT/$name.build.log" 2>&1 || {
    echo "FAIL $name: spacebound build failed (exit $?)"; cat "$NATIVE_OUT/$name.build.log"; fail=1; return
  }
  set +e
  "$NATIVE_OUT/$name" >"$NATIVE_OUT/$name.sb.out" 2>"$NATIVE_OUT/$name.sb.err"
  local sb_exit=$?
  set -e
  cmp -s "$NATIVE_OUT/$name.jvm.out" "$NATIVE_OUT/$name.sb.out" || { echo "FAIL $name: stdout differs"; fail=1; }
  cmp -s "$NATIVE_OUT/$name.jvm.err" "$NATIVE_OUT/$name.sb.err" || { echo "FAIL $name: stderr differs"; fail=1; }
  if [ "$jvm_exit" != "$sb_exit" ]; then echo "FAIL $name: exit $jvm_exit (JVM) vs $sb_exit (spacebound)"; fail=1; fi
  if [ "$fail" = 0 ]; then echo "ok $name (exit $sb_exit)"; fi
}

check ops Ops
check divzero DivZero
check divzeronest DivZeroNest
check volops VolatileOps
check volspin VolatileSpin
check volpub VolatilePub

# (The old ArrayNope negative case retired in phase 5: arrays are supported now.
# Array diagnostics are covered by check-phase5.sh's negatives instead.)

# Missing main class is a usage-time error, not a silent default.
if "$SPACEBOUND" build -o "$NATIVE_OUT/nomain" --main-class Nope "$OUT" >"$NATIVE_OUT/nomain.log" 2>&1; then
  echo "FAIL nomain: build unexpectedly succeeded"; fail=1
else
  echo "ok nomain (rejected)"
fi

exit "$fail"
