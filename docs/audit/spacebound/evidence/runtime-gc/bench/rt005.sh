#!/bin/zsh
# RT-005: String access and memory, before and after the Latin-1/UTF-16
# storage and the inline charAt/length. Builds StringOps and StringMem with
# both compilers at --release into private caches, then runs them alternating
# old/new (rep.py, median of the runs), and the same programs on HotSpot.
# Also builds AllocLoop, Calls and LiveSet (RT-005 must not slow them) and
# runs them alternating too.
#
# Usage: rt005.sh <spacebound before> <spacebound after> [JAVA_HOME] [RUNS]
# Output goes to raw/rt005.txt (appended) and stdout.
set -eu
B=${0:A:h}
OLD=${1:?usage: rt005.sh <old spacebound> <new spacebound> [JAVA_HOME] [RUNS]}
NEW=${2:?usage: rt005.sh <old spacebound> <new spacebound> [JAVA_HOME] [RUNS]}
export JAVA_HOME=${3:-/Users/alex/.sdkman/candidates/java/21.0.11-oracle}
RUNS=${4:-5}
export PATH=$JAVA_HOME/bin:$PATH
S=$(mktemp -d ${TMPDIR:-/tmp}/sb-rt005.XXXXXX)
trap 'rm -rf $S' EXIT
OUT=$B/raw/rt005.txt
REP=(python3 $B/rep.py)
echo "# rt005.sh $(date -u +%Y-%m-%dT%H:%MZ) $(uname -sm) runs=$RUNS" | tee -a $OUT
for main in StringOps StringMem AllocLoop Calls LiveSet; do
    mkdir -p $S/classes/${(L)main}
    javac --release 21 -d $S/classes/${(L)main} $B/$main.java
done
for name in old new; do
    sb=${(P)${(U)name}}
    for main in StringOps StringMem AllocLoop Calls LiveSet; do
        $sb build --release $S/classes/${(L)main} --main-class $main -o $S/${(L)main}-$name -j 4 \
            --cache-dir $S/cache-$name >/dev/null
    done
done
summary() { grep '^SUMMARY' | tee -a $OUT; }
echo "load: $(uptime)" | tee -a $OUT
for i in $(seq 1 $RUNS); do
    for name in old new; do
        $REP 1 str-$name $S/rep.txt $S/stringops-$name 20000 >/dev/null
    done
done
for i in $(seq 1 $RUNS); do
    for name in old new; do
        $REP 1 alloc16-$name $S/rep.txt $S/allocloop-$name 100000000 escape16 >/dev/null
        $REP 1 alloc24-$name $S/rep.txt $S/allocloop-$name 100000000 escape24 >/dev/null
        $REP 1 calls-$name $S/rep.txt $S/calls-$name 50000000 >/dev/null
        $REP 1 liveset-$name $S/rep.txt $S/liveset-$name 1000000 50000000 >/dev/null
    done
done
$REP $RUNS str-java $S/rep.txt java -cp $S/classes/stringops StringOps 20000 >/dev/null
for name in old new; do
    $REP 1 mem-$name $S/rep.txt $S/stringmem-$name 1000000 >/dev/null
done
$REP 1 mem-java $S/rep.txt java -Xmx4g -XX:+UseSerialGC -cp $S/classes/stringmem StringMem 1000000 >/dev/null
echo "load: $(uptime)" | tee -a $OUT
# Medians over all runs of each label (rep.py ran each once, alternating).
python3 - $S/rep.txt <<'EOF' | tee -a $OUT
import re, statistics, sys
label = None
vals = {}
order = []
for line in open(sys.argv[1]):
    m = re.match(r"# (\S+): ", line)
    if m:
        label = m.group(1)
        continue
    if line.startswith("#") or line.startswith("SUMMARY") or not label:
        continue
    pairs = re.findall(r"(\w+)=([^\s]+)", line)
    num = lambda v: re.fullmatch(r"-?[\d.]+(e[-+]?\d+)?", v)
    key = " ".join(f"{k}={v}" for k, v in pairs if not num(v))
    for k, v in pairs:
        if num(v) and k not in ("checksum", "n", "threads", "count", "iters", "N"):
            g = (label, key, k)
            if g not in vals:
                vals[g] = []
                order.append(g)
            vals[g].append(float(v))
for g in order:
    xs = vals[g]
    print(f"MEDIAN {g[0]} {g[1]} {g[2]}: runs={len(xs)} median={statistics.median(xs):.4g} min={min(xs):.4g} max={max(xs):.4g}")
EOF
