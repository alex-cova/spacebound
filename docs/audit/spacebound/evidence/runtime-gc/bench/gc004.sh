#!/bin/zsh
# GC-004: 24-, 40- and 56-byte size classes and an 8-byte-granular class
# lookup, against the 16-byte steps before. Builds HeaderSize, LiveSet and
# AllocLoop with two compilers (--release, private caches), prints bytes per
# object, LiveSet's live heap after System.gc() with its collections, and
# AllocLoop's time per allocation, old and new runs alternating, with the load
# average before each round.
#
# Usage: gc004.sh <old spacebound> <new spacebound> [runs] [JAVA_HOME]
set -eu
B=${0:A:h}
OLD=${1:?usage: gc004.sh <old spacebound> <new spacebound> [runs] [JAVA_HOME]}
NEW=${2:?usage: gc004.sh <old spacebound> <new spacebound> [runs] [JAVA_HOME]}
RUNS=${3:-5}
export JAVA_HOME=${4:-/Users/alex/.sdkman/candidates/java/21.0.11-oracle}
export PATH=$JAVA_HOME/bin:$PATH
S=$(mktemp -d ${TMPDIR:-/tmp}/sb-gc004.XXXXXX)
trap 'rm -rf $S' EXIT
for main in HeaderSize LiveSet AllocLoop; do
    mkdir -p $S/classes/${(L)main}
    javac --release 21 -d $S/classes/${(L)main} $B/$main.java
done
for name in old new; do
    sb=${(P)${(U)name}}
    for main in HeaderSize LiveSet AllocLoop; do
        $sb build $S/classes/${(L)main} --main-class $main -o $S/${(L)main}-$name --release -j 4 \
            --cache-dir $S/cache-$name >/dev/null
    done
    $sb build $S/classes/headersize --main-class HeaderSize -o $S/headersize-O0-$name -j 4 \
        --cache-dir $S/cache-$name >/dev/null
done
for name in old new; do
    echo "## headersize-$name -O2"
    $S/headersize-$name 1000000
    echo "## headersize-$name -O0"
    $S/headersize-O0-$name 1000000 | grep -v identity
done
liveset() { # name args...
    local name=$1
    shift
    SPACEBOUND_GC_LOG=1 /usr/bin/time -l $S/liveset-$name "$@" > $S/out 2> $S/err
    python3 - $S/out $S/err "liveset-$name ${*// /,}" <<'EOF'
import re, statistics, sys
out, err, label = open(sys.argv[1]).read(), open(sys.argv[2]).read(), sys.argv[3]
young = [float(x) for x in re.findall(r': young, .*?([0-9.]+) ms', err)]
full = [float(x) for x in re.findall(r': full, .*?([0-9.]+) ms', err)]
rss = int(re.search(r'(\d+)\s+maximum resident set size', err).group(1))
used = re.search(r'used_after_gc_mb=([0-9.]+)', out).group(1)
ns = re.search(r'ns_per_garbage_alloc=([0-9.]+)', out).group(1)
med = lambda v: f"{statistics.median(v):.2f}" if v else "-"
print(f"{label:36} used_after_gc_mb={used} ns_per_garbage_alloc={ns} young={len(young)} young_median_ms={med(young)}"
      f" full={len(full)} gc_total_s={(sum(young) + sum(full)) / 1000:.2f} rss_mib={rss / 2**20:.1f}")
EOF
}
for i in $(seq $RUNS); do
    echo "## round $i load: $(uptime | sed 's/.*load averages*: //')"
    for name in old new; do
        liveset $name 1000000 100000000
        liveset $name 1000000 100000000 static
        for mode in escape16 escape24; do
            echo "allocloop-$name $($S/allocloop-$name 100000000 $mode)"
        done
    done
done
