#!/usr/bin/env bash
# RT-006: publication fences and `unordered` reference accesses. Builds the
# litmus fixture (fixtures/gc/src/Publication.java), AllocLoop, Calls, LiveSet
# and SumLoop at --release with a compiler without the change (OLD) and one
# with it (NEW), each into a private cache, then
#   1. runs the litmus for each round count, mode and compiler (alternating),
#      and prints the failure counts and the exit status of every run;
#   2. runs AllocLoop, Calls and LiveSet alternating OLD/NEW and prints the
#      median, min and max of each number;
#   3. compiles the captured IR of SumLoop with -Rpass=loop-vectorize, as
#      generated and with the back-edge poll replaced by a constant.
# Every block records `uptime`, since other work may share the machine.
# Runs on macOS and Linux (bash, python3, javac, clang on PATH).
#
# Usage: rt006.sh <old spacebound> <new spacebound> [JAVA_HOME]
# Environment: ROUNDS (default "10000000 100000000"), LITMUS_RUNS (5),
#   READERS (2), COST_RUNS (7), SECTIONS ("litmus cost vectorize"),
#   SB_CHECK_TMP (scratch root, default /tmp).
set -euo pipefail
B=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$B/../../../../../.." && pwd)
OLD=${1:?usage: rt006.sh <old spacebound> <new spacebound> [JAVA_HOME]}
NEW=${2:?usage: rt006.sh <old spacebound> <new spacebound> [JAVA_HOME]}
if [ -n "${3:-}" ]; then export JAVA_HOME=$3; export PATH=$JAVA_HOME/bin:$PATH; fi
ROUNDS=${ROUNDS:-"10000000 100000000"}
LITMUS_RUNS=${LITMUS_RUNS:-5}
READERS=${READERS:-2}
COST_RUNS=${COST_RUNS:-7}
SECTIONS=${SECTIONS:-"litmus cost vectorize"}
mkdir -p "${SB_CHECK_TMP:-/tmp}"
S=$(mktemp -d "${SB_CHECK_TMP:-/tmp}/sb-rt006.XXXXXX")
trap 'rm -rf "$S"' EXIT
CLANG=$(command -v clang)
# The JDK whose classes the programs are built against, as check-gc.sh finds it.
JDK=$(java -XshowSettings:properties -version 2>&1 | sed -n 's/^ *java.home = //p')
load() { uptime 2>/dev/null || echo "load averages: $(cut -d' ' -f1-3 /proc/loadavg)"; }

echo "# rt006.sh on $(uname -sm), $(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "# old: $OLD"
echo "# new: $NEW"
echo "# jdk: $JDK"
mkdir -p "$S/classes"
for main in Publication AllocLoop Calls LiveSet SumLoop; do
    src=$B/$main.java
    [ "$main" = Publication ] && src=$REPO/fixtures/gc/src/Publication.java
    mkdir -p "$S/classes/$main"
    javac --release 21 -d "$S/classes/$main" "$src"
done
for name in old new; do
    sb=$OLD
    [ "$name" = new ] && sb=$NEW
    for main in Publication AllocLoop Calls LiveSet; do
        "$sb" build "$S/classes/$main" --main-class "$main" -o "$S/$main-$name" --release -j 4 \
            --jdk "$JDK" --cache-dir "$S/cache-$name" >"$S/build.log" 2>&1 || { tail -20 "$S/build.log"; exit 1; }
    done
    # The wrapper keeps the IR that the driver would delete.
    SB_IR_CAPTURE=$S/ir-$name "$sb" build "$S/classes/SumLoop" --main-class SumLoop -o "$S/SumLoop-$name" \
        --release -j 4 --jdk "$JDK" --no-cache --clang "$B/clang-capture.sh" >"$S/build.log" 2>&1 || { tail -20 "$S/build.log"; exit 1; }
done

# Runs a command, prints `label exit=N` and its output on one line.
one_line() { # label command...
    local label=$1 code=0 out
    shift
    out=$("$@" 2>&1) || code=$?
    echo "$label exit=$code $(echo "$out" | grep -v '^\s*at ' | tr '\n' ' ' | sed 's/  */ /g' | cut -c1-400)"
}

for section in $SECTIONS; do
case $section in
litmus)
    echo "## litmus (readers $READERS), load: $(load)"
    for rounds in $ROUNDS; do
        for mode in all fields; do
            for i in $(seq "$LITMUS_RUNS"); do
                for name in old new; do
                    one_line "litmus $name rounds=$rounds mode=$mode run=$i" \
                        "$S/Publication-$name" "$rounds" "$READERS" "$mode"
                done
            done
        done
        echo "## load after rounds=$rounds: $(load)"
    done
    ;;
cost)
    echo "## cost, $COST_RUNS runs alternating old/new, load: $(load)"
    # Wall-clock numbers come from the programs; on a loaded host the CPU
    # time (user + sys of the whole process) is the steadier figure.
    : >"$S/cost.txt"
    cost() { # name bench label command...
        local name=$1 bench=$2 label=$3 cpu
        shift 3
        TIMEFORMAT='%U %S'
        { time "$@" | sed "s/^/$name $bench /" >>"$S/cost.txt"; } 2>"$S/cpu.txt"
        cpu=$(awk '{printf "%.3f", $1 + $2}' "$S/cpu.txt")
        echo "$name $bench case=$label cpu_s=$cpu" >>"$S/cost.txt"
    }
    for i in $(seq "$COST_RUNS"); do
        for name in old new; do
            for mode in escape16 escape24 local; do
                cost $name alloc "$mode" "$S/AllocLoop-$name" 100000000 "$mode"
            done
            cost $name calls all "$S/Calls-$name" 50000000
            cost $name liveset 1M "$S/LiveSet-$name" 1000000 100000000
        done
    done
    python3 - "$S/cost.txt" <<'EOF'
import re, statistics, sys
groups = {}
for line in open(sys.argv[1]):
    name, bench, rest = line.split(" ", 2)
    pairs = re.findall(r"(\w+)=(\S+)", rest)
    key = " ".join(f"{k}={v}" for k, v in pairs if not re.fullmatch(r"-?[\d.]+", v))
    for k, v in pairs:
        if re.fullmatch(r"-?[\d.]+", v) and k in ("ns_per_alloc", "ns_per_call", "churn_ms", "ns_per_garbage_alloc", "cpu_s"):
            groups.setdefault((bench, key, k), {}).setdefault(name, []).append(float(v))
for (bench, key, k), by in groups.items():
    o, n = by.get("old", []), by.get("new", [])
    mo, mn = statistics.median(o), statistics.median(n)
    print(f"{bench} {key} {k}: old median {mo:.3f} ({min(o):.3f}-{max(o):.3f}), "
          f"new median {mn:.3f} ({min(n):.3f}-{max(n):.3f}), change {100 * (mn - mo) / mo:+.1f}%")
EOF
    echo "## load after cost: $(load)"
    ;;
vectorize)
    echo "## vectorizer remarks for SumLoop.sum (int[]) and SumLoop.present (Object[])"
    for name in old new; do
        ll=$(ls "$S/ir-$name"/SumLoop-*.ll)
        sed -E 's/= load atomic volatile i32, ptr @spacebound_gc_stop monotonic, align 4/= add i32 0, 0/' "$ll" \
            >"$S/nopoll-$name.ll"
        for variant in generated nopoll; do
            input=$ll
            [ "$variant" = nopoll ] && input=$S/nopoll-$name.ll
            "$CLANG" -O2 -c -o /dev/null -Wno-override-module -fsave-optimization-record \
                -foptimization-record-file="$S/remarks.yaml" "$input"
            python3 - "$S/remarks.yaml" "$name $variant" <<'EOF'
import re, sys
for doc in open(sys.argv[1]).read().split("\n---"):
    if "Pass:            loop-vectorize" not in doc:
        continue
    function = re.search(r"Function:\s+(\S+)", doc).group(1)
    if "SumLoop_sum" not in function and "SumLoop_present" not in function:
        continue
    kind = doc.strip().split("\n")[0].lstrip("-! ").strip()
    text = "".join(re.findall(r"(?:String|VectorizationFactor|InterleaveCount):\s+'?([^'\n]*)'?", doc))
    print(f"{sys.argv[2]}: {function.split('__')[0]} {kind}: {' '.join(text.split())}")
EOF
        done
    done
    ;;
esac
done
