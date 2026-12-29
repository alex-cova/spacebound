#!/bin/zsh
# RT-008: class-initialization guards inside the code of the class itself.
# Builds bench/Guards.java at --release (-O2) with a compiler without the fix
# and one with it (private caches), counts the guard calls left in the
# Guards module, then runs old, new and HotSpot alternately and prints the
# median of each case. Load average is recorded before every round.
#
# Usage: rt008.sh <old spacebound> <new spacebound> [rounds] [JAVA_HOME]
set -eu
B=${0:A:h}
OLD=${1:?usage: rt008.sh <old spacebound> <new spacebound> [rounds] [JAVA_HOME]}
NEW=${2:?usage: rt008.sh <old spacebound> <new spacebound> [rounds] [JAVA_HOME]}
ROUNDS=${3:-5}
export JAVA_HOME=${4:-/Users/alex/.sdkman/candidates/java/21.0.11-oracle}
S=$(mktemp -d ${SB_CHECK_TMP:-${TMPDIR:-/tmp}}/sb-rt008.XXXXXX)
trap 'rm -rf $S' EXIT
mkdir -p $S/classes
$JAVA_HOME/bin/javac --release 21 -d $S/classes $B/Guards.java
for name in old new; do
    sb=${(P)${(U)name}}
    SB_IR_CAPTURE=$S/ir-$name $sb build --release $S/classes --main-class Guards -o $S/guards-$name -j 4 \
        --jdk $JAVA_HOME --cache-dir $S/cache-$name --clang $B/clang-capture.sh >/dev/null
    ll=$(ls $S/ir-$name/Guards-*.ll)
    for fn in down leaf; do
        calls=$(awk -v f="@sb_Guards_${fn}__" '$1 == "define" && index($0, f) { on = 1 } on && /clinit_guard/ { n++ } on && /^}/ { on = 0 } END { print n + 0 }' $ll)
        echo "ir-$name Guards.$fn guard_calls=$calls"
    done
done
N=${GUARDS_N:-2000000}
for i in $(seq $ROUNDS); do
    echo "## round $i load $(uptime | sed 's/.*load averages*: //')"
    for name in old new java; do
        if [ $name = java ]; then cmd=($JAVA_HOME/bin/java -cp $S/classes Guards $N); else cmd=($S/guards-$name $N); fi
        $cmd | sed "s/^/$name /" | tee -a $S/all.txt
    done
done
python3 - $S/all.txt <<'EOF'
import re, statistics, sys
values = {}
for line in open(sys.argv[1]):
    m = re.match(r'(\w+) case=(\w+) ns_per_\w+=([0-9.]+)', line)
    if m:
        values.setdefault((m.group(2), m.group(1)), []).append(float(m.group(3)))
cases = sorted({c for c, _ in values})
for case in cases:
    row = []
    for name in ("old", "new", "java"):
        v = values.get((case, name), [])
        row.append(f"{name} median {statistics.median(v):.3f} min {min(v):.3f}" if v else f"{name} -")
    print(f"summary {case:40} " + "  ".join(row))
EOF
