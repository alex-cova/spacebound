#!/usr/bin/env bash
# Phase-6 watch/restart gate: debounces a burst of writes, restarts on
# success only with --restart, keeps the previous process across failed
# builds, forwards program arguments, ignores outputs inside the input dir,
# and stops the child on SIGTERM.
set -euo pipefail
cd "$(dirname "$0")/.."
. scripts/sb-check-env.sh

SPACEBOUND=${SPACEBOUND:-.build/debug/spacebound}
OUT=$SB_CHECK_TMP/spacebound-watch
LOG=$OUT/watch.log

command -v javac >/dev/null || { echo "need javac on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }

swift build --build-system native 2>&1 | grep -E "^.*error:" && exit 1 || true
rm -rf "$OUT"
mkdir -p "$OUT/classes" "$OUT/src"

compile_version() { # version dest
  local version=$1 dest=$2
  mkdir -p "$OUT/src-$version" "$dest"
  cat > "$OUT/src-$version/WatchApp.java" <<JAVA
public class WatchApp {
    public static void main(String[] args) throws Exception {
        System.out.println("WATCH-$version " + String.join(",", args));
        Thread.sleep(60000);
    }
}
JAVA
  javac -d "$dest" "$OUT/src-$version/WatchApp.java"
}
compile_version V1 "$OUT/classes"

fail=0
note_fail() { echo "FAIL $*"; fail=1; }

WPID=""
cleanup() {
  if [ -n "$WPID" ] && kill -0 "$WPID" 2>/dev/null; then
    kill -TERM "$WPID" 2>/dev/null || true
    wait "$WPID" 2>/dev/null || true
  fi
  WPID=""
}
trap cleanup EXIT

wait_for() { # text [timeout-seconds]
  local text=$1 timeout=${2:-20} i=0
  while [ "$i" -lt $((timeout * 20)) ]; do
    grep -Fq -- "$text" "$LOG" 2>/dev/null && return 0
    sleep 0.05
    i=$((i + 1))
  done
  return 1
}

wait_dead() { # pid
  local pid=$1 i=0
  while [ "$i" -lt 60 ]; do
    kill -0 "$pid" 2>/dev/null || return 0
    sleep 0.05
    i=$((i + 1))
  done
  return 1
}

last_pid() {
  sed -n 's/.*started .* (pid \([0-9][0-9]*\)).*/\1/p' "$LOG" | tail -1
}

# Compile V2/V3/V4 ahead of time so a burst of class-file writes can be
# staged without waiting for javac.
for version in V2 V3 V4; do
  compile_version "$version" "$OUT/$version"
done

"$SPACEBOUND" watch --dev --no-default-jdk --main-class WatchApp \
  -o "$OUT/classes/app" --cache-dir "$OUT/cache" --stats-json "$OUT/classes/stats.json" \
  --debounce 200 --poll 25 --restart "$OUT/classes" -- hello > "$LOG" 2>&1 &
WPID=$!

wait_for "started " 30 || note_fail "initial watch build did not start the program"
sleep 0.2
PID1=$(last_pid)
[ -n "$PID1" ] && kill -0 "$PID1" 2>/dev/null || note_fail "initial child PID $PID1 not running"
grep -Fq "WATCH-V1 hello" "$LOG" || note_fail "program arguments or output missing"
grep -Fq "build 1 succeeded" "$LOG" || note_fail "initial build missing"

# Burst of class-file replacements should coalesce into one rebuild.
for _ in 1 2 3; do
  cp "$OUT/V2/WatchApp.class" "$OUT/classes/WatchApp.class.tmp"
  mv "$OUT/classes/WatchApp.class.tmp" "$OUT/classes/WatchApp.class"
  sleep 0.05
done
wait_for "build 2 succeeded" 20 || note_fail "debounced rebuild did not succeed"
sleep 0.6
SUCCESSES=$(grep -c "succeeded in" "$LOG" || true)
[ "$SUCCESSES" = 2 ] || note_fail "burst produced $SUCCESSES builds instead of 2"
wait_for "started " 5 || true
PID2=$(last_pid)
[ "$PID2" != "$PID1" ] || note_fail "--restart did not replace PID $PID1"
wait_dead "$PID1" || note_fail "old process $PID1 still alive after restart"
kill -0 "$PID2" 2>/dev/null || note_fail "restarted process $PID2 not running"
grep -Fq "WATCH-V2 hello" "$LOG" || note_fail "restarted binary did not run new code"

# A failed build must keep the previous process.
printf 'not a class' > "$OUT/classes/WatchApp.class"
wait_for "build 3 failed" 20 || note_fail "broken class did not fail the build"
grep -Fq "keeping previous process $PID2" "$LOG" || note_fail "failure did not report kept process"
kill -0 "$PID2" 2>/dev/null || note_fail "previous process stopped after failed build"

# Fixing the input restarts with fresh code.
cp "$OUT/V3/WatchApp.class" "$OUT/classes/WatchApp.class"
wait_for "build 4 succeeded" 20 || note_fail "fix did not rebuild"
wait_for "WATCH-V3 hello" 10 || note_fail "fixed binary did not run"
PID3=$(last_pid)
[ "$PID3" != "$PID2" ] || note_fail "fix did not restart process"
wait_dead "$PID2" || note_fail "old process $PID2 still alive after fix"
sleep 0.5
[ "$(grep -c "succeeded in" "$LOG" || true)" = 3 ] || note_fail "watch rebuilt itself from output/stats writes"

# Stopping the watcher must stop the child.
kill -TERM "$WPID"
wait "$WPID" 2>/dev/null || true
WPID=""
wait_dead "$PID3" || note_fail "watcher exit left child $PID3 running"

# Opt-in restart: without --restart a successful rebuild keeps the old PID.
cp "$LOG" "$OUT/first.log"
: > "$LOG"
"$SPACEBOUND" watch --dev --no-default-jdk --main-class WatchApp \
  -o "$OUT/classes/app" --cache-dir "$OUT/cache" \
  --debounce 120 --poll 25 "$OUT/classes" > "$LOG" 2>&1 &
WPID=$!
wait_for "started " 30 || note_fail "second watch did not start"
sleep 0.2
PID4=$(last_pid)
kill -0 "$PID4" 2>/dev/null || note_fail "second watch child $PID4 not running"
cp "$OUT/V4/WatchApp.class" "$OUT/classes/WatchApp.class"
wait_for "build 2 succeeded" 20 || note_fail "no-restart rebuild did not finish"
wait_for "restart disabled; keeping process $PID4" 5 || note_fail "missing restart-disabled message"
STARTED=$(grep -c "started .* (pid " "$LOG" || true)
[ "$STARTED" = 1 ] || note_fail "without --restart started $STARTED processes"
kill -0 "$PID4" 2>/dev/null || note_fail "previous process $PID4 stopped without --restart"
kill -TERM "$WPID"
wait "$WPID" 2>/dev/null || true
WPID=""
wait_dead "$PID4" || note_fail "second watcher exit left child $PID4 running"

if [ "$fail" != 0 ]; then
  echo "PHASE 6 WATCH FAILED"
  tail -60 "$LOG" || true
  exit 1
fi
echo "PHASE 6 WATCH PASSED"
