#!/usr/bin/env bash
# Optimization-level gate (dev-only: needs everything the scripts below need).
# Runs every JVM comparison script twice, at -O0 and at -O2, then compares the
# two runs: script status, ok/FAIL lines, and native stdout/stderr. A check
# that fails at both levels is not an optimization problem; a difference is.
# Usage: scripts/check-opt-levels.sh [name...]   e.g. phase5 reflection
# Exits 1 when a script fails at either level or the levels differ.
set -euo pipefail
cd "$(dirname "$0")/.."

OUT=/tmp/spacebound-opt-levels
if [ "$#" -gt 0 ]; then
  SUITES=("$@")
else
  SUITES=(phase4 phase5 phase6 phase7 phase8 phase9 features reflection fwprobe)
fi

swift build
rm -rf "$OUT"
mkdir -p "$OUT"

fail=0
for level in 0 2; do
  # The scripts run "$SPACEBOUND <command> ...", some from another directory
  # through "$OLDPWD/$SPACEBOUND", so the wrapper path must stay relative.
  wrapper=.build/spacebound-O$level
  cat >"$wrapper" <<WRAPPER
#!/usr/bin/env bash
real="\$(cd "\$(dirname "\$0")" && pwd)/debug/spacebound"
case "\${1:-}" in
  build|lib) command=\$1; shift; exec "\$real" "\$command" -O$level "\$@" ;;
  *) exec "\$real" "\$@" ;;
esac
WRAPPER
  chmod +x "$wrapper"
  for suite in "${SUITES[@]}"; do
    dir=$OUT/O$level/$suite
    mkdir -p "$dir"
    # Drop outputs of earlier runs, so a failed build leaves a gap.
    rm -rf "/tmp/spacebound-$suite"
    code=0
    SPACEBOUND=$wrapper "scripts/check-$suite.sh" >"$dir/log" 2>&1 || code=$?
    echo "$code" >"$dir/status"
    # Some ok lines end in a build time, which is not a result.
    grep -E '^(ok|FAIL) ' "$dir/log" | sed -E 's/seconds [0-9.]+/seconds N/' >"$dir/checks" || true
    find "/tmp/spacebound-$suite" -maxdepth 1 -name '*.sb.*' -exec cp {} "$dir" \; 2>/dev/null || true
    echo "-O$level $suite: exit $code, $(grep -c '^ok' "$dir/checks" || true) ok, $(grep -c '^FAIL' "$dir/checks" || true) failed"
    [ "$code" = 0 ] || fail=1
  done
done

for suite in "${SUITES[@]}"; do
  if diff -r -x log "$OUT/O0/$suite" "$OUT/O2/$suite" >"$OUT/$suite.diff"; then
    echo "same $suite"
  else
    echo "DIFFERS $suite ($OUT/$suite.diff)"; fail=1
  fi
done

exit "$fail"
