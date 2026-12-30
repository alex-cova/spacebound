#!/bin/zsh
# RT-009: loop polls. Builds bench/Loops.java at --release with a compiler
# without the change (old, given --java-ir so that both use the IR) and with it
# (new), and the new one again with strips of 100 and 10000 turns
# (SPACEBOUND_STRIP_LENGTH, read by the compiler; 1000 is the default). Then
# runs all of them and HotSpot alternately and prints the median and min of
# each case. Also checks with clang which loops of fixtures/javair LoopEdges
# vectorize at -O2, old and new. Load average is recorded before every round.
#
# Usage: rt009.sh <old spacebound> <new spacebound> [rounds] [JAVA_HOME]
set -eu
zmodload zsh/datetime
B=${0:A:h}
ROOT=${B:h:h:h:h:h:h}
OLD=${1:?usage: rt009.sh <old spacebound> <new spacebound> [rounds] [JAVA_HOME]}
NEW=${2:?usage: rt009.sh <old spacebound> <new spacebound> [rounds] [JAVA_HOME]}
ROUNDS=${3:-5}
export JAVA_HOME=${4:-/Users/alex/.sdkman/candidates/java/21.0.11-oracle}
S=$(mktemp -d ${SB_CHECK_TMP:-${TMPDIR:-/tmp}}/sb-rt009.XXXXXX)
trap 'rm -rf $S' EXIT
mkdir -p $S/classes $S/edges
$JAVA_HOME/bin/javac --release 21 -d $S/classes $B/Loops.java
$JAVA_HOME/bin/javac --release 21 -d $S/edges $ROOT/fixtures/javair/src/LoopEdges.java
NAMES=(old new n100 n10000)
for name in $NAMES; do
    case $name in
        old) sb=$OLD flags=(--java-ir) length= ;;
        new) sb=$NEW flags=() length= ;;
        n*) sb=$NEW flags=() length=${name#n} ;;
    esac
    start=$EPOCHREALTIME
    SPACEBOUND_STRIP_LENGTH=$length $sb build --release $flags $S/classes --main-class Loops -o $S/$name -j 4 \
        --jdk $JAVA_HOME --no-cache >/dev/null
    echo "build $name $(printf %.2f $(( EPOCHREALTIME - start ))) s"
done

# Vectorized loops: the IR of LoopEdges through clang -O2.
for name in old new; do
    case $name in old) sb=$OLD flags=(--java-ir) ;; new) sb=$NEW flags=() ;; esac
    SB_IR_CAPTURE=$S/ir-$name $sb build --release $flags $S/edges --main-class LoopEdges -o $S/edges-$name \
        --jdk $JAVA_HOME --no-cache --clang $B/clang-capture.sh >/dev/null
    ll=$(grep -l 'define.*sb_LoopEdges_main' $S/ir-$name/*.ll)
    clang -O2 -c -o $S/edges-$name.o -fsave-optimization-record -foptimization-record-file=$S/$name.yaml $ll
    python3 - $name $S/$name.yaml <<'EOF'
import re, sys
name, path = sys.argv[1], sys.argv[2]
passed, missed = [], {}
for doc in open(path).read().split("\n---"):
    if "Pass:            loop-vectorize" not in doc:
        continue
    function = re.search(r"Function:\s+(\S+)", doc).group(1).removeprefix("sb_LoopEdges_")
    kind = re.search(r"Name:\s+(\S+)", doc).group(1)
    if kind in ("Vectorized", "Interleaved"):
        passed.append(f"{function}:{kind}")
    elif kind not in ("MissedDetails",):
        missed.setdefault(kind, []).append(function)
print(f"vectorize {name} passed {len(passed)}: {' '.join(sorted(passed))}")
for kind, functions in sorted(missed.items()):
    print(f"vectorize {name} missed {kind}: {' '.join(sorted(set(functions)))}")
EOF
done

for i in $(seq $ROUNDS); do
    echo "## round $i load $(uptime | sed 's/.*load averages*: //')"
    for name in $NAMES java; do
        if [ $name = java ]; then cmd=($JAVA_HOME/bin/java -cp $S/classes Loops); else cmd=($S/$name); fi
        $cmd | sed "s/^/$name /" | tee -a $S/all.txt
    done
done
python3 - $S/all.txt <<'EOF'
import re, statistics, sys
values, order, sums = {}, [], {}
for line in open(sys.argv[1]):
    m = re.match(r"(\w+) case=(\w+) (.*)", line)
    if not m:
        continue
    name, case, rest = m.groups()
    sums.setdefault(case, set()).update(re.findall(r"checksum=(-?\d+)", rest))
    for k, v in re.findall(r"(\w+)=(-?[\d.]+)", rest):
        if k == "checksum":
            continue
        key = (case, k)
        if key not in order:
            order.append(key)
        values.setdefault((key, name), []).append(float(v))
for key in order:
    row = []
    for name in ("old", "new", "n100", "n10000", "java"):
        v = values.get((key, name), [])
        row.append(f"{name} {statistics.median(v):.4g} (min {min(v):.4g})" if v else f"{name} -")
    print("summary", " ".join(key), "|", "  ".join(row))
for case, seen in sums.items():
    print("checksums", case, "same" if len(seen) == 1 else "DIFFER " + " ".join(sorted(seen)))
EOF
