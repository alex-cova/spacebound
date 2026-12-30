# Common setup for the security checks. A script sets NAME and sources this.
# Override with JAVA21_HOME, SB (the compiler) and SCRATCH.
: "${NAME:?set NAME before sourcing env.sh}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export JAVA_HOME="${JAVA21_HOME:-/var/tmp/sb-audit2/tools/amazon-corretto-21.jdk/Contents/Home}"
export PATH="$JAVA_HOME/bin:$PATH"
SB="${SB:-/var/tmp/sb-audit2/base/.build/release/spacebound}"
SCRATCH="${SCRATCH:-/var/tmp/sb-audit2/work/security}"
W="$SCRATCH/$NAME"
rm -rf "$W" && mkdir -p "$W" && cd "$W" || exit 1
# A command without --cache-dir or --no-cache still stays in scratch.
export SPACEBOUND_CACHE_DIR="$W/default-cache"

# limit SECONDS CMD...: run CMD with a wall-clock limit. The status is CMD's,
# or 128+N when a signal N ended it (137 after the limit).
limit() {
  perl -e 'my $seconds = shift; my $pid = fork // die "fork: $!\n";
    if (!$pid) { exec @ARGV or die "exec: $!\n" }
    local $SIG{ALRM} = sub { print STDERR "stopped after $seconds s\n"; kill 9, $pid };
    alarm $seconds; 1 until waitpid($pid, 0) == $pid;
    exit($? & 127 ? 128 + ($? & 127) : $? >> 8)' "$@"
}

# run SECONDS CMD...: print the command, its merged output and exit status.
run() {
  local seconds="$1"; shift
  local shown="$*"
  printf '$ %s\n' "${shown//$SB/spacebound}"
  limit "$seconds" "$@" 2>&1
  printf '[exit %s]\n' "$?"
}

# jdk_version: one line naming the JDK in use, for the captured output.
jdk_version() { "$JAVA_HOME/bin/java" -version 2>&1 | sed -n 2p; }

printf '# %s\n# compiler: %s\n# JDK: %s\n\n' "$NAME" "$SB" "$(jdk_version)"
