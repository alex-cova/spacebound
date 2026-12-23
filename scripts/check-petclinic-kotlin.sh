#!/usr/bin/env bash
# PetClinic Kotlin gate: clone spring-petclinic-kotlin, build its Boot jar,
# run spacebound against it, then try the native executable when linking succeeds.
# Expected today: spacebound rejects the fat jar with precise blockers (exit 1,
# linked=false), so no binary exists to run. The run step executes only on a
# successful link.
set -euo pipefail
cd "$(dirname "$0")/.."

SPACEBOUND=.build/debug/spacebound
REPO=https://github.com/spring-petclinic/spring-petclinic-kotlin
CLONE_DIR=${PETCLINIC_DIR:-/tmp/spring-petclinic-kotlin}
NATIVE_OUT=${NATIVE_OUT:-/tmp/spacebound-petclinic}

command -v git >/dev/null || { echo "need git on PATH"; exit 2; }
command -v java >/dev/null || { echo "need java on PATH"; exit 2; }
command -v python3 >/dev/null || { echo "need python3 on PATH"; exit 2; }

swift build 2>&1 | grep -E "^.*error:" && exit 1 || true
mkdir -p "$NATIVE_OUT"

if [ -d "$CLONE_DIR/.git" ]; then
  echo "updating $CLONE_DIR"
  git -C "$CLONE_DIR" pull --ff-only 2>&1 | tail -n 3
else
  echo "cloning $REPO -> $CLONE_DIR"
  git clone "$REPO" "$CLONE_DIR" 2>&1 | tail -n 3
fi

echo "building Boot jar (tests skipped)"
(cd "$CLONE_DIR" && ./gradlew bootJar -x test --console=plain 2>&1 | tail -n 5)

JAR=$(ls "$CLONE_DIR"/build/libs/spring-petclinic-kotlin-*.jar 2>/dev/null | head -n 1)
[ -n "${JAR:-}" ] || { echo "FAIL petclinic: no Boot jar in $CLONE_DIR/build/libs"; exit 1; }
echo "jar: $JAR ($(du -h "$JAR" | cut -f1))"

BUILD_LOG="$NATIVE_OUT/petclinic.build.log"
STATS_JSON="$NATIVE_OUT/petclinic-stats.json"
BIN="$NATIVE_OUT/petclinic"

set +e
"$SPACEBOUND" build "$JAR" -o "$BIN" --stats-json "$STATS_JSON" >"$BUILD_LOG" 2>&1
code=$?
set -e
echo "spacebound build exit: $code"

python3 - "$STATS_JSON" <<'EOF'
import json, sys
s = json.load(open(sys.argv[1]))
print("main_class=%s classes_loaded=%d methods_reachable=%d diagnostics=%d linked=%s" % (
    s.get("main_class"), s.get("classes_loaded", 0),
    s.get("methods_reachable", 0), s.get("diagnostics", 0), s.get("linked")))
EOF

if [ "$code" -ne 0 ]; then
  echo "--- first blockers ---"
  head -n 10 "$BUILD_LOG"
  echo "no native binary: build rejected the jar with precise blockers (expected at this stage)"
  exit 1
fi

[ -x "$BIN" ] || { echo "FAIL petclinic: build exited 0 but $BIN is missing"; exit 1; }
echo "trying native executable (timeout-guarded; Spring starts a server, so a timeout kill counts as launched)"
if command -v timeout >/dev/null; then
  set +e
  timeout 10s "$BIN" >"$NATIVE_OUT/petclinic.run.out" 2>"$NATIVE_OUT/petclinic.run.err"
  run=$?
  set -e
  echo "native run exit: $run (124 = still serving when the timeout hit)"
  head -n 10 "$NATIVE_OUT/petclinic.run.out" "$NATIVE_OUT/petclinic.run.err"
  [ "$run" -eq 124 ] && exit 0
  exit "$run"
else
  echo "no 'timeout' on PATH; skipping live run, binary is at $BIN"
  exit 0
fi
