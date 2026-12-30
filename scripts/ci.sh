#!/usr/bin/env bash
# CI entry point: release build, unit tests, then the JVM comparison scripts.
# Needs macOS arm64 and a JDK 21 with jmods.
set -euo pipefail
cd "$(dirname "$0")/.."

if [ "$(uname -s)-$(uname -m)" != Darwin-arm64 ]; then
  echo "scripts/ci.sh needs macOS arm64 (got $(uname -s) $(uname -m))"; exit 2
fi

swift build -c release
# No unit test may fall back to the user's real cache.
TEST_CACHE=$(mktemp -d "${TMPDIR:-/tmp}/spacebound-test-cache.XXXXXX")
trap 'rm -rf "$TEST_CACHE"' EXIT
SPACEBOUND_CACHE_DIR="$TEST_CACHE" swift test
if [ -n "$(ls -A "$TEST_CACHE")" ]; then
  echo "unit tests wrote to SPACEBOUND_CACHE_DIR ($TEST_CACHE)" >&2
  ls -la "$TEST_CACHE" >&2
  exit 1
fi
# The scripts below build several hundred programs. The release build takes
# half the time of the debug build that they use by default.
export SPACEBOUND=.build/release/spacebound
"$SPACEBOUND" version

# Run every gate even after a failure, so one run reports all of them.
passed=() failed=() skipped=()
gate() { # script [jdk-home]
  local script=$1 jdk=${2:-}
  echo "==> $script"
  if (
    if [ -n "$jdk" ]; then export JAVA_HOME="$jdk" PATH="$jdk/bin:$PATH"; fi
    "scripts/$script"
  ); then passed+=("$script"); else failed+=("$script"); fi
}

gate check-happy.py
gate check-jvm.sh
gate check-core.sh
gate check-javabase.sh
gate check-xml.sh
gate check-serialization.sh
gate check-long-names.sh
gate check-phase4.sh
gate check-phase5.sh
gate check-phase6.sh
gate check-phase7.sh
gate check-phase8.sh
gate check-phase9.sh
gate check-packs.sh
gate check-watch.sh
gate check-reflection.sh
gate check-fwprobe.sh
gate check-v9.sh
gate check-gc.sh
gate check-enums.sh
gate check-classes.sh
gate check-java-ir.sh
gate check-dev-profile.sh
gate check-streams.sh
gate check-spring.sh
gate check-https.sh
gate check-features.sh
gate check-swift.sh

echo "==> summary"
# ${a[@]+...}: macOS bash 3.2 treats an empty array as unset under set -u.
for s in ${passed[@]+"${passed[@]}"}; do echo "passed  $s"; done
for s in ${skipped[@]+"${skipped[@]}"}; do echo "skipped $s"; done
for s in ${failed[@]+"${failed[@]}"}; do echo "FAILED  $s"; done
[ "${#failed[@]}" = 0 ]
