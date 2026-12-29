# Common environment for the security/diagnostics audit cases.
# Source this file; never points at the default Spacebound cache.
export JAVA_HOME=/Users/alex/.sdkman/candidates/java/21.0.11-oracle
export PATH="$JAVA_HOME/bin:$PATH"
export JDK27=/Users/alex/.sdkman/candidates/java/27.0.1.0+10-amzn
export JDK25=/Users/alex/.sdkman/candidates/java/25.0.5.1+2-tem
export SB=/tmp/sb-audit/build-release/release/spacebound
export SPACEBOUND_CACHE_DIR=/tmp/sb-audit/secdiag/cache
export W=/tmp/sb-audit/secdiag/work
export CASES="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
export RAW="$CASES/raw"
mkdir -p "$W" "$RAW" "$SPACEBOUND_CACHE_DIR"

# run <name> <cmd...>: run a command, record exit status, stdout and stderr.
run() {
  local name="$1"; shift
  local out="$RAW/$name"
  "$@" > "$out.stdout" 2> "$out.stderr"
  local status=$?
  echo "$status" > "$out.status"
  printf '%-40s exit=%s\n' "$name" "$status"
  return 0
}
