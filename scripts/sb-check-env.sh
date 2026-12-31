# Sourced by the check scripts (not run on its own).
#
# SB_CHECK_TMP is the scratch root of the check scripts: a suite writes to
# $SB_CHECK_TMP/spacebound-<suite> (default /tmp/spacebound-<suite>). When the
# caller sets it, builds that pick the default compilation cache use
# $SB_CHECK_TMP/spacebound-cache instead of the user's cache, unless
# SPACEBOUND_CACHE_DIR is set already. Two checkouts that use different
# SB_CHECK_TMP values can run the same suite at the same time.
#
#   SB_CHECK_TMP=/tmp/sb-mystream scripts/check-gc.sh
#
# Also defines sb_build, sb_require_platform_classes and peak_rss.

# The compiler that the caller named, if any.
SB_GIVEN_COMPILER=${SPACEBOUND:-}

# sb_build builds the debug compiler, unless the caller named another one in
# SPACEBOUND, as ci.sh does with the release compiler that it built once.
#
# Every script builds with SwiftPM's native build system. With its default one
# in Swift 6.4, any debug build makes the next release build compile all of the
# compiler and its dependencies again.
sb_build() {
  [ -z "$SB_GIVEN_COMPILER" ] || [ "$SB_GIVEN_COMPILER" = .build/debug/spacebound ] || return 0
  local log
  log=$(swift build --build-system native 2>&1) || {
    printf '%s\n' "$log" | grep -E 'error:' || printf '%s\n' "$log" | tail -20
    echo "swift build failed"; exit 1
  }
}

# Ends the gate unless the JDK at JAVA_HOME has its classes in a form that the
# compiler reads: a runtime image or JMODs.
sb_require_platform_classes() {
  [ -f "$JAVA_HOME/lib/modules" ] || [ -f "$JAVA_HOME/jmods/java.base.jmod" ] || {
    echo "JDK has neither lib/modules nor jmods/java.base.jmod ($JAVA_HOME)"; exit 2; }
}

if [ -n "${SB_CHECK_TMP:-}" ]; then
  mkdir -p "$SB_CHECK_TMP"
  SB_CHECK_TMP=$(cd "$SB_CHECK_TMP" && pwd)
  export SPACEBOUND_CACHE_DIR="${SPACEBOUND_CACHE_DIR:-$SB_CHECK_TMP/spacebound-cache}"
else
  SB_CHECK_TMP=/tmp
fi
export SB_CHECK_TMP

# peak_rss OUTFILE COMMAND [ARG...]
# Runs the command with its stdout and stderr unchanged, and writes its peak
# resident set size in bytes to OUTFILE (one number). Returns the command's
# status. Uses /usr/bin/time -l on macOS and GNU time -v on Linux.
peak_rss() {
  local out=$1 report code=0
  shift
  report=$(mktemp "${SB_CHECK_TMP}/peak_rss.XXXXXX")
  case "$(uname -s)" in
    Darwin)
      /usr/bin/time -l -o "$report" "$@" || code=$?
      awk '/maximum resident set size/ {print $1}' "$report" >"$out"
      ;;
    *)
      if ! /usr/bin/time --version >/dev/null 2>&1; then
        rm -f "$report"
        echo "peak_rss: needs GNU time at /usr/bin/time (apt-get install time)" >&2
        return 127
      fi
      /usr/bin/time -v -o "$report" "$@" || code=$?
      # GNU time reports kilobytes.
      awk -F: '/Maximum resident set size/ {gsub(/ /, "", $2); print $2 * 1024}' "$report" >"$out"
      ;;
  esac
  rm -f "$report"
  [ -s "$out" ] || { echo "peak_rss: no maximum resident set size in the time report" >&2; [ "$code" != 0 ] || code=1; }
  return "$code"
}
