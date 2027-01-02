#!/usr/bin/env bash
# Runs gates on Linux arm64 in Docker (swift:6.2-noble with JDK 21 and 25), against
# the checkout that this script is in.
#
#   scripts/linux-check.sh <gate...>
#   scripts/linux-check.sh scripts/check-gc.sh 'swift test' 'scripts/check-opt-levels.sh gc'
#   scripts/linux-check.sh --shell          an interactive shell in the same setup
#
# Each gate is one shell command line, run from the checkout root after
# `swift build -c release`, with SPACEBOUND=.build/release/spacebound,
# LANG=C.UTF-8 and SB_CHECK_TMP=/tmp/sb-check (a private compile cache).
# Every gate runs even after a failure; the exit status is 1 if any failed.
#
# The checkout is mounted at /work. Its .build is covered by a Docker volume
# (sb-linux-build-<hash of the checkout path>), so the Linux build neither
# touches the macOS .build nor starts from nothing on the next run; the image
# (spacebound-linux-check:swift-6.2-noble, from scripts/linux/Dockerfile) keeps
# the installed packages, and the volume sb-linux-m2 keeps Maven's repository. Files that gates write into the checkout itself, such
# as fixtures/*/build, are shared with macOS runs of the same checkout.
#
# LINUX_CHECK_CPUS (default 4) and LINUX_CHECK_MEMORY (default: Docker's limit)
# bound the container. LINUX_CHECK_ENV="NAME..." passes those variables on.
# LINUX_CHECK_PLATFORM (default linux/arm64) picks the architecture.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$(pwd)

[ $# -gt 0 ] || { sed -n '2,/^set /p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 2; }
command -v docker >/dev/null || { echo "linux-check: needs docker on PATH"; exit 2; }

PLATFORM=${LINUX_CHECK_PLATFORM:-linux/arm64}
IMAGE=spacebound-linux-check:swift-6.2-noble
arch=${PLATFORM#linux/}
key=$(printf '%s' "$ROOT" | shasum -a 256 | cut -c1-12)
BUILD_VOLUME=sb-linux-build-$arch-$key

# Cached by Docker's layer cache: quick when the Dockerfile has not changed.
docker build --quiet --platform "$PLATFORM" -t "$IMAGE" scripts/linux >/dev/null

run_args=(--rm --init --platform "$PLATFORM" --cpus "${LINUX_CHECK_CPUS:-4}"
  -v "$ROOT:/work" -v "$BUILD_VOLUME:/work/.build" -v sb-linux-m2:/root/.m2 -w /work
  -e LANG=C.UTF-8 -e SPACEBOUND=.build/release/spacebound -e SB_CHECK_TMP=/tmp/sb-check)
[ -z "${LINUX_CHECK_MEMORY:-}" ] || run_args+=(--memory "$LINUX_CHECK_MEMORY")
for name in ${LINUX_CHECK_ENV:-}; do
  [ -z "${!name+set}" ] || run_args+=(-e "$name=${!name}")
done

if [ "$1" = --shell ]; then
  exec docker run -it "${run_args[@]}" "$IMAGE" bash
fi

# The gates go in as arguments, so nothing in them is quoted twice.
exec docker run "${run_args[@]}" "$IMAGE" bash -c '
set -uo pipefail
uname -sm
swift --version 2>&1 | head -1
java -version 2>&1 | head -1
swift build -c release -j 4 || { echo "linux-check: swift build -c release failed"; exit 1; }
"$SPACEBOUND" version
passed=() failed=()
for gate in "$@"; do
  echo "==> $gate"
  if bash -c "$gate"; then passed+=("$gate"); else failed+=("$gate"); fi
done
echo "==> summary (Linux $(uname -m))"
for g in ${passed[@]+"${passed[@]}"}; do echo "passed  $g"; done
for g in ${failed[@]+"${failed[@]}"}; do echo "FAILED  $g"; done
[ "${#failed[@]}" = 0 ]
' linux-check "$@"
