#!/bin/zsh
# GC-003: young collections skip chunks without pins or dirty cards, and look
# only at the entries of the runtime tables (reflect memos, monitors,
# exception records, interned strings) that are new since the last
# collection. Builds LiveSet, StructHeavy and AllocLoop with two compilers
# (--release, private caches) and runs them, old and new alternating, with the
# phase log (SPACEBOUND_GC_LOG=2). Prints collections, young pause median, the
# median of each phase over the young collections, the share of the
# REFS/STRUCT/NATIVE rescan in the young pause, wall time and peak RSS, with
# the load average before each round. Raw stderr files are kept under $KEEP,
# if set.
#
# With SPRING_OLD and SPRING_NEW set to the output directories of two
# scripts/check-spring.sh runs ($SB_CHECK_TMP/spacebound-spring, one per
# compiler), each round also runs every program there as its gc-stress check
# does (SPACEBOUND_GC_STRESS=50, 60 s limit each) and sums up their young
# collections (gc003_spring.py).
#
# Usage: gc003.sh <old spacebound> <new spacebound> [runs] [JAVA_HOME]
set -eu
B=${0:A:h}
OLD=${1:?usage: gc003.sh <old spacebound> <new spacebound> [runs] [JAVA_HOME]}
NEW=${2:?usage: gc003.sh <old spacebound> <new spacebound> [runs] [JAVA_HOME]}
RUNS=${3:-5}
export JAVA_HOME=${4:-/Users/alex/.sdkman/candidates/java/21.0.11-oracle}
export PATH=$JAVA_HOME/bin:$PATH
S=$(mktemp -d ${TMPDIR:-/tmp}/sb-gc003.XXXXXX)
trap 'rm -rf $S' EXIT
MAINS=(LiveSet StructHeavy AllocLoop)
for main in $MAINS; do
    mkdir -p $S/classes/${(L)main}
    javac --release 21 -d $S/classes/${(L)main} $B/$main.java
done
for name in old new; do
    sb=${(P)${(U)name}}
    for main in $MAINS; do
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
real = float(re.search(r'([0-9.]+) real', text).group(1))
rss = int(re.search(r'(\d+)\s+maximum resident set size', text).group(1))
med = lambda v: f"{statistics.median(v):.2f}" if v else "-"
kinds = dict(re.findall(r'gc (\d+): (young|full),', text))
phases = {}
for cycle, body in re.findall(r'gc (\d+) phases:(.*)', text):
    if kinds.get(cycle) == 'young':
        for name, ms in re.findall(r' (\w+) ([0-9.]+)', body):
            phases.setdefault(name, []).append(float(ms))
share = "-"
if young and phases.get('rescan'):
    share = f"{100 * statistics.median(phases['rescan']) / statistics.median(young):.1f}%"
print(f"{label:34} wall={real:.2f} young={len(young)} young_median_ms={med(young)} full={len(full)}"
      f" full_median_ms={med(full)} gc_total_s={(sum(young) + sum(full)) / 1000:.2f} rss_mib={rss / 2**20:.1f}"
      f" rescan_share={share}")
if phases:
    print(f"{'':34} young phases (median ms): " + " ".join(f"{k}={statistics.median(v):.3f}" for k, v in phases.items()))
EOF
}
run() { # label binary args...
    local label=$1 bin=$2
    shift 2
    SPACEBOUND_GC_LOG=2 /usr/bin/time -l $S/$bin "$@" > /dev/null 2> $S/err
    summary "$label" $S/err
    if [ -n "${KEEP:-}" ]; then mkdir -p $KEEP && cp $S/err "$KEEP/${label// /_}.err"; fi
}
spring() { # label dir
    local label=$1 dir=$2 f input
    : > $S/spring.err
    for f in $dir/*(N*); do
        [[ ${f:t} == *.* ]] && continue
        input=$B/../../../../../../fixtures/spring/java21/${f:t}.in
        [ -f $input ] || input=/dev/null
        (cd $S && SPACEBOUND_GC_LOG=2 SPACEBOUND_GC_STRESS=50 perl -e 'alarm 60; exec @ARGV' $f \
            < $input > /dev/null 2>> $S/spring.err) || true
    done
    python3 $B/gc003_spring.py "$label" $S/spring.err
}
for i in $(seq $RUNS); do
    echo "## round $i load: $(uptime | sed 's/.*load averages*: //')"
    for name in old new; do
        for n in 1000000 5000000 20000000; do
            run "liveset-$name $n static" liveset-$name $n 100000000 static
        done
        run "liveset-$name 1000000" liveset-$name 1000000 100000000
        for n in 100000 1000000; do
            run "structheavy-$name $n" structheavy-$name $n 100000000
        done
        for mode in escape16 escape24; do
            echo "allocloop-$name $($S/allocloop-$name 100000000 $mode)"
        done
        if [ -n "${SPRING_OLD:-}" ] && [ -n "${SPRING_NEW:-}" ]; then
            spring "spring-$name stress=50" ${(P)${:-SPRING_${(U)name}}}
        fi
    done
done
