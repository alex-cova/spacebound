#!/usr/bin/env bash
# Optimization-level gate (dev-only: needs everything the scripts below need).
# Runs every JVM comparison script twice, at -O0 and at -O2, then compares the
# two runs: script status, ok/FAIL lines, and native stdout/stderr. A check
# that fails at both levels is not an optimization problem; a difference is.
# Usage: scripts/check-opt-levels.sh [name...]   e.g. phase4 reflection
# Without names it runs all, except the one that SKIP_SUITE names.
# phase5 needs JDK 27: it uses SPACEBOUND_JDK27_HOME, and by default is skipped
# without it. Not run by default: features, which does not build at any level.
# Exits 1 when a script fails at either level or the levels differ.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT=/tmp/spacebound-opt-levels
if [ "$#" -gt 0 ]; then
  SUITES=("$@")
else
  SUITES=(jvm core javabase xml serialization phase4 phase6 phase7 phase8 phase9 packs reflection fwprobe v9 gc enums classes streams https swift spring)
  if [ -n "${SPACEBOUND_JDK27_HOME:-}" ]; then
    SUITES+=(phase5)
  else
    echo "SKIP phase5: set SPACEBOUND_JDK27_HOME"
  fi
  all=("${SUITES[@]}") SUITES=()
  for suite in "${all[@]}"; do
    if [ "$suite" = "${SKIP_SUITE:-}" ]; then echo "SKIP $suite: SKIP_SUITE"; else SUITES+=("$suite"); fi
  done
fi

# A release build of the compiler takes half the time for each program.
swift build -c release
rm -rf "$OUT"
mkdir -p "$OUT"

run_suite() { # level suite
  local level=$1 suite=$2 dir=$OUT/O$1/$2 code=0
  mkdir -p "$dir"
  # Drop outputs of earlier runs, so a failed build leaves a gap.
  rm -rf "/tmp/spacebound-$suite"
  (
    if [ "$suite" = phase5 ] && [ -n "${SPACEBOUND_JDK27_HOME:-}" ]; then
      export JAVA_HOME="$SPACEBOUND_JDK27_HOME" PATH="$SPACEBOUND_JDK27_HOME/bin:$PATH"
    fi
    SPACEBOUND=.build/spacebound-O$level exec "scripts/check-$suite.sh"
  ) >"$dir/log" 2>&1 || code=$?
  echo "$code" >"$dir/status"
  # Some ok lines end in a build time, which is not a result.
  grep -E '^(ok|FAIL) ' "$dir/log" | sed -E 's/seconds [0-9.]+/seconds N/' >"$dir/checks" || true
  find "/tmp/spacebound-$suite" -maxdepth 1 \( -name '*.sb.*' -o -name '*.got.*' \) -exec cp {} "$dir" \; 2>/dev/null || true
  echo "-O$level $suite: exit $code, $(grep -c '^ok' "$dir/checks" || true) ok, $(grep -c '^FAIL' "$dir/checks" || true) failed"
}

# Suites have their own output directories, so SUITE_JOBS of them run at a
# time. phase4 checks timing and spring runs several builds itself, so each of
# those runs alone.
SUITE_JOBS=${SUITE_JOBS:-3}
alone=() together=()
for suite in "${SUITES[@]}"; do
  case "$suite" in
    phase4 | spring | packs) alone+=("$suite") ;;
    *) together+=("$suite") ;;
  esac
done
lane() { # level lane
  local i
  for ((i = $2; i < ${#together[@]}; i += SUITE_JOBS)); do run_suite "$1" "${together[$i]}"; done
}

fail=0
for level in 0 2; do
  # The scripts run "$SPACEBOUND <command> ...", some from another directory
  # through "$OLDPWD/$SPACEBOUND", so the wrapper path must stay relative.
  wrapper=.build/spacebound-O$level
  cat >"$wrapper" <<WRAPPER
#!/usr/bin/env bash
real="\$(cd "\$(dirname "\$0")" && pwd)/release/spacebound"
case "\${1:-}" in
  build|lib|swift) command=\$1; shift; exec "\$real" "\$command" -O$level "\$@" ;;
  *) exec "\$real" "\$@" ;;
esac
WRAPPER
  chmod +x "$wrapper"
  for suite in ${alone[@]+"${alone[@]}"}; do run_suite "$level" "$suite"; done
  for ((n = 0; n < SUITE_JOBS; n++)); do lane "$level" "$n" & done
  wait
  for suite in "${SUITES[@]}"; do
    # A missing status means that the suite did not finish.
    code=$(cat "$OUT/O$level/$suite/status" 2>/dev/null || echo missing)
    if [ "$code" != 0 ]; then fail=1; echo "-O$level $suite: $code"; tail -30 "$OUT/O$level/$suite/log"; fi
  done
done

for suite in "${SUITES[@]}"; do
  if diff -r -x log "$OUT/O0/$suite" "$OUT/O2/$suite" >"$OUT/$suite.diff"; then
    echo "same $suite"
  else
    echo "DIFFERS $suite ($OUT/$suite.diff)"; cat "$OUT/$suite.diff"; fail=1
  fi
done

exit "$fail"
