#!/bin/zsh
# GC-002: a young collection that moves corrects the places that marking
# noted, instead of scanning roots, dirty cards and every REFS/STRUCT/NATIVE
# object a second time. Builds LiveSet and AllocLoop with two compilers
# (--release, private caches) and runs them, old and new alternating, with
# moving on and off (SPACEBOUND_GC_MOVE=0: no second pass at all, the floor).
# Prints collections, young pause median, GC total, wall time and peak RSS,
# with the load average before each round, and the median of each phase of
# the young collections (SPACEBOUND_GC_LOG=2; GC_LOG=1 turns it off). Raw
# stderr files are kept under $KEEP, if set.
#
# Usage: gc002.sh <old spacebound> <new spacebound> [runs] [JAVA_HOME]
set -eu
B=${0:A:h}
OLD=${1:?usage: gc002.sh <old spacebound> <new spacebound> [runs] [JAVA_HOME]}
NEW=${2:?usage: gc002.sh <old spacebound> <new spacebound> [runs] [JAVA_HOME]}
RUNS=${3:-5}
LOG=${GC_LOG:-2}
export JAVA_HOME=${4:-/Users/alex/.sdkman/candidates/java/21.0.11-oracle}
export PATH=$JAVA_HOME/bin:$PATH
S=$(mktemp -d ${TMPDIR:-/tmp}/sb-gc002.XXXXXX)
trap 'rm -rf $S' EXIT
for main in LiveSet AllocLoop; do
    mkdir -p $S/classes/${(L)main}
    javac --release 21 -d $S/classes/${(L)main} $B/$main.java
done
for name in old new; do
    sb=${(P)${(U)name}}
    for main in LiveSet AllocLoop; do
        $sb build $S/classes/${(L)main} --main-class $main -o $S/${(L)main}-$name --release -j 4 \
            --cache-dir $S/cache-$name >/dev/null
    done
done
summary() { # label stderr
    python3 - "$@" <<'EOF'
import re, statistics, sys
label, text = sys.argv[1], open(sys.argv[2]).read()
young = [float(x) for x in re.findall(r'gc \d+: young, .*?([0-9.]+) ms', text)]
full = [float(x) for x in re.findall(r'gc \d+: full, .*?([0-9.]+) ms', text)]
moved = [int(x) for x in re.findall(r'gc \d+: young, .*?(\d+) moved', text)]
real = float(re.search(r'([0-9.]+) real', text).group(1))
rss = int(re.search(r'(\d+)\s+maximum resident set size', text).group(1))
med = lambda v: f"{statistics.median(v):.2f}" if v else "-"
print(f"{label:40} wall={real:.2f} young={len(young)} young_median_ms={med(young)} young_moving={sum(1 for m in moved if m)}"
      f" full={len(full)} full_median_ms={med(full)} gc_total_s={(sum(young) + sum(full)) / 1000:.2f} rss_mib={rss / 2**20:.1f}")
# SPACEBOUND_GC_LOG=2: median ms per phase over the young collections.
kinds = dict(re.findall(r'gc (\d+): (young|full),', text))
phases = {}
for cycle, body in re.findall(r'gc (\d+) phases:(.*)', text):
    if kinds.get(cycle) == 'young':
        for name, ms in re.findall(r' (\w+) ([0-9.]+)', body):
            phases.setdefault(name, []).append(float(ms))
if phases:
    print(f"{'':40} young phases (median ms): " + " ".join(f"{k}={statistics.median(v):.3f}" for k, v in phases.items()))
EOF
}
run() { # label env-move binary args...
    local label=$1 move=$2 bin=$3
    shift 3
    SPACEBOUND_GC_LOG=$LOG SPACEBOUND_GC_MOVE=$move /usr/bin/time -l $S/$bin "$@" > /dev/null 2> $S/err
    summary "$label" $S/err
    if [ -n "${KEEP:-}" ]; then mkdir -p $KEEP && cp $S/err "$KEEP/${label// /_}.err"; fi
}
for i in $(seq $RUNS); do
    echo "## round $i load: $(uptime | sed 's/.*load averages*: //')"
    for name in old new; do
        for move in 1 0; do
            run "liveset-$name move=$move 1M" $move liveset-$name 1000000 100000000
            run "liveset-$name move=$move 1M static" $move liveset-$name 1000000 100000000 static
        done
        run "liveset-$name move=1 5M" 1 liveset-$name 5000000 100000000
        for mode in escape16 escape24; do
            echo "allocloop-$name $($S/allocloop-$name 100000000 $mode)"
        done
    done
done
