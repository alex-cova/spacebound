#!/usr/bin/env bash
# CI entry point: release build, unit tests, then the JVM comparison scripts.
# Needs macOS arm64 and a JDK 21 with jmods.
#
# SB_CI_LANES sets how many scripts run at a time (default: one for every four
# CPUs, at least 2). With 1, each script's output shows as it runs.
set -euo pipefail
cd "$(dirname "$0")/.."

if [ "$(uname -s)-$(uname -m)" != Darwin-arm64 ]; then
  echo "scripts/ci.sh needs macOS arm64 (got $(uname -s) $(uname -m))"; exit 2
fi

# The native build system: with SwiftPM's default one in Swift 6.4, the debug
# build of the tests would make the next release build compile everything again.
swift build -c release --build-system native
# No unit test may fall back to the user's real cache.
TEST_CACHE=$(mktemp -d "${TMPDIR:-/tmp}/spacebound-test-cache.XXXXXX")
LOGS=$(mktemp -d "${TMPDIR:-/tmp}/spacebound-ci.XXXXXX")
trap 'rm -rf "$TEST_CACHE" "$LOGS"' EXIT
SPACEBOUND_CACHE_DIR="$TEST_CACHE" swift test --build-system native
if [ -n "$(ls -A "$TEST_CACHE")" ]; then
  echo "unit tests wrote to SPACEBOUND_CACHE_DIR ($TEST_CACHE)" >&2
  ls -la "$TEST_CACHE" >&2
  exit 1
fi
# The scripts below build several hundred programs. The release build takes
# half the time of the debug build that they use by default.
export SPACEBOUND=.build/release/spacebound
"$SPACEBOUND" version
scripts/check-happy.py --self-test

# The scripts of ALONE run one at a time, because they measure time or run
# several builds at once themselves. Each line of TOGETHER is one unit of work,
# its scripts run one after the other, because they write to the same
# directories; SB_CI_LANES units run at a time, the longest first.
ALONE=(
  check-happy.py
  check-spring.sh
  check-watch.sh
  check-phase4.sh
)
TOGETHER=(
  "check-core.sh check-classes.sh check-phase8.sh check-dev-profile.sh"
  check-java-ir.sh
  check-https.sh
  check-swift.sh
  check-javabase.sh
  check-gc.sh
  check-jvm.sh
  check-packs.sh
  check-xml.sh
  check-reflection.sh
  check-fwprobe.sh
  check-serialization.sh
  check-phase9.sh
  check-phase5.sh
  check-streams.sh
  check-v9.sh
  check-enums.sh
  check-phase6.sh
  check-features.sh
  check-phase7.sh
  check-long-names.sh
)
cpus=$(getconf _NPROCESSORS_ONLN)
LANES=${SB_CI_LANES:-$((cpus / 4 < 2 ? 2 : cpus / 4))}

# Runs one script. Its output shows as it runs when nothing else runs, and as a
# whole when it ends otherwise.
run() { # script alone|together
  local script=$1 code=0 start=$SECONDS
  if [ "$2" = alone ] || [ "$LANES" = 1 ]; then
    echo "==> $script"
    "scripts/$script" || code=$?
    echo "==> $script: exit $code after $((SECONDS - start)) s"
  else
    "scripts/$script" >"$LOGS/$script.log" 2>&1 || code=$?
    until mkdir "$LOGS/printing" 2>/dev/null; do sleep 0.1; done
    echo "==> $script"
    cat "$LOGS/$script.log"
    echo "==> $script: exit $code after $((SECONDS - start)) s"
    rmdir "$LOGS/printing"
  fi
  echo "$code" >"$LOGS/$script.status"
}

# Takes the units that no other lane has taken, until none is left.
lane() {
  local i script
  for ((i = 0; i < ${#TOGETHER[@]}; i++)); do
    mkdir "$LOGS/taken.$i" 2>/dev/null || continue
    for script in ${TOGETHER[$i]}; do run "$script" together; done
  done
}

# Run every script even after a failure, so one run reports all of them.
for script in "${ALONE[@]}"; do run "$script" alone; done
for ((n = 0; n < LANES; n++)); do lane & done
wait

echo "==> summary"
failed=0
for unit in "${ALONE[@]}" "${TOGETHER[@]}"; do
  for script in $unit; do
    # A missing status means that the script did not finish.
    if [ "$(cat "$LOGS/$script.status" 2>/dev/null)" = 0 ]; then
      echo "passed  $script"
    else
      echo "FAILED  $script"; failed=1
    fi
  done
done
[ "$failed" = 0 ]
