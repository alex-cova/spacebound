#!/usr/bin/env bash
# Phase-8 gate (dev-only: needs javac and java on PATH, so CI does not run it).
# Object cache (--cache-dir), parallel Clang jobs (-j), and clean.
# 1. Sequential cold build populates the cache (all misses).
# 2. Same build again: all hits, only the link runs Clang; the cached
#    binary runs with JVM parity (proves cached objects are valid).
# 3. Parallel build into a fresh cache: byte-identical cached objects to
#    the sequential run (proves -j8 == -j1 codegen), binary runs parity-clean.
#    Final binaries are NOT byte-compared: Apple's linker stamps a random
#    LC_UUID and the PID tmp path into the ad-hoc signature every link.
# 4. clean wipes the cache; cleaning twice is fine; clean without a flag
#    is a usage error.
set -euo pipefail
cd "$(dirname "$0")/.."

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
FIX=fixtures/phase8
OUT=$FIX/build
NATIVE_OUT=/tmp/spacebound-phase8

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
command -v python3 >/dev/null || { echo "need python3 on PATH"; exit 2; }

swift build 2>&1 | grep -E "^.*error:" && exit 1 || true
mkdir -p "$OUT" "$NATIVE_OUT"
# Leftover objects in /tmp would count as hits. Both caches start empty.
rm -rf "$NATIVE_OUT/cacheA" "$NATIVE_OUT/cacheB"
javac --release 17 -d "$OUT" "$FIX"/src/*.java

fail=0
# 7 app modules (Main Alpha Beta Gamma Delta Epsilon Zeta) + JDK metadata
# modules for the admitted slice's interfaces + runtime + launcher. Interface
# modules are emitted for every loaded interface, so this counts the whole
# closure, not just app classes.
OBJECTS=29

set +e
java -cp "$OUT" Main >"$NATIVE_OUT/jvm.out" 2>"$NATIVE_OUT/jvm.err"
jvm_exit=$?
set -e

# 1. Cold sequential build: everything misses.
set +e
"$SPACEBOUND" build -j 1 --cache-dir "$NATIVE_OUT/cacheA" -o "$NATIVE_OUT/cold" \
  --main-class Main --stats-json "$NATIVE_OUT/cold.json" "$OUT" >"$NATIVE_OUT/cold.log" 2>&1
code=$?
set -e
[ "$code" = 0 ] || { echo "FAIL cold: exit $code"; cat "$NATIVE_OUT/cold.log"; fail=1; }
python3 - "$NATIVE_OUT/cold.json" "$OBJECTS" <<'EOF' || fail=1
import json, sys
s = json.load(open(sys.argv[1]))
want = int(sys.argv[2])
assert s["cache"]["hits"] == 0, s["cache"]
assert s["cache"]["misses"] == want, s["cache"]
assert s["clang_invocations"] == want + 1, s["clang_invocations"]  # objects + link
assert s["cache"]["dir"].endswith("cacheA"), s["cache"]
print("ok cold (misses=%d)" % want)
EOF

# 2. Warm rebuild: all hits, only the link runs Clang.
set +e
"$SPACEBOUND" build -j 1 --cache-dir "$NATIVE_OUT/cacheA" -o "$NATIVE_OUT/warm" \
  --main-class Main --stats-json "$NATIVE_OUT/warm.json" "$OUT" >"$NATIVE_OUT/warm.log" 2>&1
code=$?
set -e
[ "$code" = 0 ] || { echo "FAIL warm: exit $code"; cat "$NATIVE_OUT/warm.log"; fail=1; }
python3 - "$NATIVE_OUT/warm.json" "$OBJECTS" <<'EOF' || fail=1
import json, sys
s = json.load(open(sys.argv[1]))
want = int(sys.argv[2])
assert s["cache"]["hits"] == want, s["cache"]
assert s["cache"]["misses"] == 0, s["cache"]
assert s["clang_invocations"] == 1, s["clang_invocations"]  # link only
print("ok warm (hits=%d, link-only clang)" % want)
EOF
set +e
"$NATIVE_OUT/warm" >"$NATIVE_OUT/warm.sb.out" 2>"$NATIVE_OUT/warm.sb.err"
sb_exit=$?
set -e
cmp -s "$NATIVE_OUT/jvm.out" "$NATIVE_OUT/warm.sb.out" || { echo "FAIL warm: stdout differs"; fail=1; }
cmp -s "$NATIVE_OUT/jvm.err" "$NATIVE_OUT/warm.sb.err" || { echo "FAIL warm: stderr differs"; fail=1; }
[ "$jvm_exit" = "$sb_exit" ] || { echo "FAIL warm: exit $jvm_exit vs $sb_exit"; fail=1; }

# 3. Parallel build into a fresh cache: identical objects, parity binary.
set +e
"$SPACEBOUND" build -j 8 --cache-dir "$NATIVE_OUT/cacheB" -o "$NATIVE_OUT/par" \
  --main-class Main --stats-json "$NATIVE_OUT/par.json" "$OUT" >"$NATIVE_OUT/par.log" 2>&1
code=$?
set -e
[ "$code" = 0 ] || { echo "FAIL par: exit $code"; cat "$NATIVE_OUT/par.log"; fail=1; }
python3 - "$NATIVE_OUT/par.json" "$OBJECTS" <<'EOF' || fail=1
import json, sys
s = json.load(open(sys.argv[1]))
want = int(sys.argv[2])
assert s["cache"]["misses"] == want, s["cache"]
print("ok par (misses=%d)" % want)
EOF
if ! diff -r "$NATIVE_OUT/cacheA/objects" "$NATIVE_OUT/cacheB/objects" >/dev/null; then
  echo "FAIL par: cached objects differ from sequential run"; fail=1
else
  echo "ok par (identical objects to sequential run)"
fi
set +e
"$NATIVE_OUT/par" >"$NATIVE_OUT/par.sb.out" 2>"$NATIVE_OUT/par.sb.err"
sb_exit=$?
set -e
cmp -s "$NATIVE_OUT/jvm.out" "$NATIVE_OUT/par.sb.out" || { echo "FAIL par: stdout differs"; fail=1; }
[ "$jvm_exit" = "$sb_exit" ] || { echo "FAIL par: exit $jvm_exit vs $sb_exit"; fail=1; }
if [ "$fail" = 0 ]; then echo "ok par (exit $sb_exit)"; fi

# 4. clean.
set +e
"$SPACEBOUND" clean --cache-dir "$NATIVE_OUT/cacheA" >"$NATIVE_OUT/clean.log" 2>&1
code=$?
set -e
if [ "$code" != 0 ] || [ -e "$NATIVE_OUT/cacheA" ]; then
  echo "FAIL clean"; cat "$NATIVE_OUT/clean.log"; fail=1
else
  echo "ok clean"
fi
set +e
"$SPACEBOUND" clean --cache-dir "$NATIVE_OUT/cacheA" >"$NATIVE_OUT/clean2.log" 2>&1
code=$?
set -e
[ "$code" = 0 ] || { echo "FAIL clean-again: exit $code"; fail=1; }
grep -q "nothing to clean" "$NATIVE_OUT/clean2.log" || { echo "FAIL clean-again: wrong message"; fail=1; }
if [ "$fail" = 0 ]; then echo "ok clean-again"; fi
set +e
"$SPACEBOUND" clean >"$NATIVE_OUT/clean3.log" 2>&1
code=$?
set -e
[ "$code" = 2 ] || { echo "FAIL clean-noflag: exit $code, want 2"; fail=1; }

# 5. No cache flags: plain build still works.
set +e
"$SPACEBOUND" build -o "$NATIVE_OUT/plain" --main-class Main "$OUT" >"$NATIVE_OUT/plain.log" 2>&1
code=$?
set -e
[ "$code" = 0 ] || { echo "FAIL plain: exit $code"; cat "$NATIVE_OUT/plain.log"; fail=1; }
set +e
"$NATIVE_OUT/plain" >"$NATIVE_OUT/plain.sb.out" 2>/dev/null
set -e
cmp -s "$NATIVE_OUT/jvm.out" "$NATIVE_OUT/plain.sb.out" || { echo "FAIL plain: stdout differs"; fail=1; }
if [ "$fail" = 0 ]; then echo "ok plain"; fi

exit "$fail"
