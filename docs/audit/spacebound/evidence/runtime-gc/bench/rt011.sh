#!/bin/zsh
# RT-011 part 1: the Java IR (and with it cross-class inlining) by default at
# -O2. Builds Calls, AllocLoop and StringOps at --release with one compiler,
# with --no-java-ir (as before) and without (now), into private caches; times
# a cold --no-cache build of each; then runs both and HotSpot alternately and
# prints the median and min of each case. Load average is recorded before
# every round.
#
# Usage: rt011.sh <spacebound> [rounds] [JAVA_HOME]
set -eu
zmodload zsh/datetime
B=${0:A:h}
SB=${1:?usage: rt011.sh <spacebound> [rounds] [JAVA_HOME]}
ROUNDS=${2:-5}
export JAVA_HOME=${3:-/Users/alex/.sdkman/candidates/java/21.0.11-oracle}
S=$(mktemp -d ${SB_CHECK_TMP:-${TMPDIR:-/tmp}}/sb-rt011.XXXXXX)
trap 'rm -rf $S' EXIT
MAINS=(Calls AllocLoop StringOps)
typeset -A FLAGS=(old --no-java-ir new "")
for main in $MAINS; do
    mkdir -p $S/classes/$main
    $JAVA_HOME/bin/javac --release 21 -d $S/classes/$main $B/$main.java
    for name in old new; do
        start=$EPOCHREALTIME
        $SB build --release ${=FLAGS[$name]} $S/classes/$main --main-class $main -o $S/$main-$name -j 4 \
            --jdk $JAVA_HOME --no-cache --stats-json $S/$main-$name.json >/dev/null
        echo "build $main-$name $(printf %.2f $(( EPOCHREALTIME - start ))) s" \
            "$(python3 -c 'import json,sys; s=json.load(open(sys.argv[1])); print("methods_via_java_ir=%d cross_class_inlines=%d" % (s["methods_via_java_ir"], s["cross_class_inlines"]))' $S/$main-$name.json)"
    done
done
RUNS=("Calls 50000000" "AllocLoop 100000000 escape16" "AllocLoop 100000000 escape24" "AllocLoop 100000000 local"
    "StringOps 20000")
for i in $(seq $ROUNDS); do
    echo "## round $i load $(uptime | sed 's/.*load averages*: //')"
    for run in $RUNS; do
        set -- ${=run}
        main=$1; shift
        for name in old new java; do
            if [ $name = java ]; then cmd=($JAVA_HOME/bin/java -cp $S/classes/$main $main "$@"); else cmd=($S/$main-$name "$@"); fi
            $cmd | sed "s/^/$name $main /" | tee -a $S/all.txt
        done
    done
done
python3 - $S/all.txt <<'EOF'
import re, statistics, sys
values, order = {}, []
for line in open(sys.argv[1]):
    m = re.match(r'(\w+) (\w+) (.*)', line)
    if not m: continue
    name, main, rest = m.groups()
    labels = " ".join(f"{k}={v}" for k, v in re.findall(r'(\w+)=(\S+)', rest) if not re.fullmatch(r'-?[\d.]+', v))
    for k, v in re.findall(r'(\w+)=(-?[\d.]+)\b', rest):
        if k in ("n", "checksum", "allocs_per_sec"): continue
        key = (main, labels, k)
        if key not in order: order.append(key)
        values.setdefault((key, name), []).append(float(v))
for key in order:
    row = []
    for name in ("old", "new", "java"):
        v = values.get((key, name), [])
        row.append(f"{name} {statistics.median(v):.3f} (min {min(v):.3f})" if v else f"{name} -")
    print("summary", " ".join(key), "|", "  ".join(row))
EOF
