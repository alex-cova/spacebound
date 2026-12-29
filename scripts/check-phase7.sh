#!/usr/bin/env bash
# Phase-7 gate (needs javac and java on PATH; scripts/ci.sh runs it).
# Precompiled libraries: build two chained libs (square against base), then
# an app against both; the native binary must match the JVM byte for byte.
# Virtual dispatch, inherited fields, lib statics/clinits, and vtable slot
# agreement are all exercised across artifact boundaries. Also checks that
# an app built without --lib is rejected with a precise diagnostic.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
FIX=fixtures/phase7
OUT=$FIX/build
NATIVE_OUT=$SB_CHECK_TMP/spacebound-phase7

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
command -v python3 >/dev/null || { echo "need python3 on PATH"; exit 2; }

swift build 2>&1 | grep -E "^.*error:" && exit 1 || true
mkdir -p "$OUT"/base "$OUT"/square "$OUT"/app "$NATIVE_OUT"
javac --release 17 -d "$OUT/base" "$FIX"/src-base/geo/*.java
javac --release 17 -cp "$OUT/base" -d "$OUT/square" "$FIX"/src-square/geo/*.java
javac --release 17 -cp "$OUT/base:$OUT/square" -d "$OUT/app" "$FIX"/src-app/app/*.java

fail=0
CP="$OUT/base:$OUT/square:$OUT/app"
set +e
java -cp "$CP" app.Main >"$NATIVE_OUT/main.jvm.out" 2>"$NATIVE_OUT/main.jvm.err"
jvm_exit=$?
set -e

# Chained precompilation must run in the lib dir (outputs land in CWD).
cd "$NATIVE_OUT"
set +e
"$OLDPWD/$SPACEBOUND" lib --name geobase "$OLDPWD/$OUT/base" >lib-base.log 2>&1
code=$?
set -e
[ "$code" = 0 ] || { echo "FAIL lib-base (exit $code)"; cat lib-base.log; fail=1; }
set +e
"$OLDPWD/$SPACEBOUND" lib --name geosquare --lib geobase.sbmeta "$OLDPWD/$OUT/square" >lib-square.log 2>&1
code=$?
set -e
[ "$code" = 0 ] || { echo "FAIL lib-square (exit $code)"; cat lib-square.log; fail=1; }
python3 - geobase.sbmeta geosquare.sbmeta <<'EOF' || fail=1
import json, sys
base = json.load(open(sys.argv[1]))
sq = json.load(open(sys.argv[2]))
assert base["format"] == 1 and sq["format"] == 1, (base, sq)
assert base["archive"] == "geobase.a" and sq["archive"] == "geosquare.a"
assert len(base["classes"]) == 2 and len(sq["classes"]) == 1
# Chaining: square's table starts with base's table.
assert sq["vtableSlots"][:len(base["vtableSlots"])] == base["vtableSlots"], (
    sq["vtableSlots"], base["vtableSlots"])
print("ok sbmeta (chained slot tables)")
EOF

set +e
"$OLDPWD/$SPACEBOUND" build --no-default-jdk --lib geobase.sbmeta --lib geosquare.sbmeta \
  --main-class app.Main "$OLDPWD/$OUT/app" -o main7 >build.log 2>&1
code=$?
set -e
if [ "$code" != 0 ]; then
  echo "FAIL build (exit $code)"; cat build.log; fail=1
else
  set +e
  ./main7 >main7.sb.out 2>main7.sb.err
  sb_exit=$?
  set -e
  cmp -s main.jvm.out main7.sb.out || { echo "FAIL main7: stdout differs"; fail=1; }
  cmp -s main.jvm.err main7.sb.err || { echo "FAIL main7: stderr differs"; fail=1; }
  if [ "$jvm_exit" != "$sb_exit" ]; then echo "FAIL main7: exit $jvm_exit (JVM) vs $sb_exit (spacebound)"; fail=1; fi
  if [ "$fail" = 0 ]; then echo "ok main7 (exit $sb_exit)"; fi
fi

# Without --lib the app must be rejected naming the missing library class.
set +e
"$OLDPWD/$SPACEBOUND" build --main-class app.Main "$OLDPWD/$OUT/app" -o nolib >nolib.log 2>&1
code=$?
set -e
cd "$OLDPWD"
if [ "$code" = 0 ]; then
  echo "FAIL nolib: build unexpectedly succeeded"; fail=1
elif grep -q "geo[./]Square" "$NATIVE_OUT/nolib.log"; then
  echo "ok nolib (rejected with diagnostic)"
else
  echo "FAIL nolib: wrong error"; cat "$NATIVE_OUT/nolib.log"; fail=1
fi

exit "$fail"
