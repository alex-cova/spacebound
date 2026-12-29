#!/usr/bin/env bash
# Phase-6 gate (needs javac and java; part 3 also needs test.jar, which is not
# in the repository, and is skipped without it).
# 1. Small fixtures: reference comparisons (`ifnull`/`ifnonnull`/`ifAcmpeq`/
#    `ifAcmpne`) run with byte-for-byte JVM parity.
# 2. Aggregation: codegen reports every failing method, not just the first.
# 3. Full test.jar pipeline: ingest all 57k classes (nested BOOT-INF/lib),
#    resolve Start-Class as the entry, and fail with precise named blockers
#    plus a stats JSON (phase timings, counts, linked=false).
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
FIX=fixtures/phase6
OUT=$FIX/build
NATIVE_OUT=$SB_CHECK_TMP/spacebound-phase6

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
command -v python3 >/dev/null || { echo "need python3 on PATH"; exit 2; }

swift build 2>&1 | grep -E "^.*error:" && exit 1 || true
mkdir -p "$OUT" "$NATIVE_OUT"
# InvSunA.java documents the bytecode that InventoryProbeClasses synthesizes;
# its sun.util literals are not exported under --release, so javac skips it.
javac --release 17 -d "$OUT" $(ls "$FIX"/src/*.java | grep -v '/InvSunA\.java$')

fail=0
check() { # name main-class [args...]
  local name=$1 main=$2; shift 2
  set +e
  java -cp "$OUT" "$main" "$@" >"$NATIVE_OUT/$name.jvm.out" 2>"$NATIVE_OUT/$name.jvm.err"
  local jvm_exit=$?
  set -e
  "$SPACEBOUND" build -o "$NATIVE_OUT/$name" --main-class "$main" --no-default-jdk "$OUT" >"$NATIVE_OUT/$name.build.log" 2>&1 || {
    echo "FAIL $name: spacebound build failed (exit $?)"; cat "$NATIVE_OUT/$name.build.log"; fail=1; return
  }
  set +e
  "$NATIVE_OUT/$name" "$@" >"$NATIVE_OUT/$name.sb.out" 2>"$NATIVE_OUT/$name.sb.err"
  local sb_exit=$?
  set -e
  cmp -s "$NATIVE_OUT/$name.jvm.out" "$NATIVE_OUT/$name.sb.out" || { echo "FAIL $name: stdout differs"; fail=1; }
  cmp -s "$NATIVE_OUT/$name.jvm.err" "$NATIVE_OUT/$name.sb.err" || { echo "FAIL $name: stderr differs"; fail=1; }
  if [ "$jvm_exit" != "$sb_exit" ]; then echo "FAIL $name: exit $jvm_exit (JVM) vs $sb_exit (spacebound)"; fail=1; fi
  if [ "$fail" = 0 ]; then echo "ok $name (exit $sb_exit)"; fi
}

check nullcheck NullCheck
check classliteral ClassLiteral
check classforname ClassForName
check bootclassarray BootClassArray
check reflectarrays ReflectArrays
check enumprobe EnumProbe
check timeunitgetstatic TimeUnitGetstatic
check chronounitgetstatic ChronoUnitGetstatic
check booleangetstatic BooleanGetstatic
check wrapperhooks WrapperHooks
check jdkstatics JdkStatics
check levelgetstatic LevelGetstatic
check localegetstatic LocaleGetstatic
check reflectmembers ReflectMembers
check proxydemo ProxyDemo

# multianewarray: both methods allocate 2D arrays and link with JVM parity.
check multi Multi

if [ ! -f test.jar ]; then
  echo "SKIP fulljar: no test.jar at repo root"
  exit "$fail"
fi

# Full jar: no --main-class, so Start-Class (GraphApplication) is the entry.
# The build must fail with precise blockers, and stats JSON must show the
# scale of what was ingested.
set +e
"$SPACEBOUND" build test.jar -o "$NATIVE_OUT/fulljar" --stats-json "$NATIVE_OUT/fulljar-stats.json" >"$NATIVE_OUT/fulljar.log" 2>&1
code=$?
set -e
if [ "$code" != 1 ]; then
  echo "FAIL fulljar: expected exit 1, got $code"; fail=1
elif ! grep -q "org/springframework/boot/StartupInfoLogger\.getStartedMessage(Lorg/springframework/boot/SpringApplication\$Startup;)Ljava/lang/CharSequence; @34: cannot compile call to unloaded class java/time/Duration" "$NATIVE_OUT/fulljar.log"; then
  # GraphApplication.main -> SpringApplication.run (log startup) -> StartupInfoLogger:
  # `Class.isInstance`, streams, and `String.format` clear `prepareContext`;
  # startup logging stops at `Duration.toMillis`.
  echo "FAIL fulljar: missing entry-path blocker (Duration)"; fail=1
else
  echo "ok fulljar (rejected with precise blockers)"
fi
python3 - "$NATIVE_OUT/fulljar-stats.json" <<'EOF' || fail=1
import json, sys
s = json.load(open(sys.argv[1]))
assert s["linked"] is False, s
assert s["main_class"], s
assert s["classes_loaded"] > 50000, s["classes_loaded"]
assert s["methods_reachable"] > 10000, s["methods_reachable"]
assert s["diagnostics"] > 100, s["diagnostics"]
for phase in ("load", "reachability", "analyze", "codegen", "total"):
    assert s["seconds"][phase] > 0, (phase, s["seconds"])
print("ok fulljar-stats (%d classes, %d methods, %d diagnostics)" % (
    s["classes_loaded"], s["methods_reachable"], s["diagnostics"]))
EOF

if ! "$(dirname "$0")/inventory-blockers.sh" "$NATIVE_OUT/fulljar.log" | python3 -c "import json,sys; json.load(sys.stdin); print('ok inventory-json')"; then
  echo "FAIL fulljar: inventory-blockers.sh produced invalid JSON"
  fail=1
fi

exit "$fail"
