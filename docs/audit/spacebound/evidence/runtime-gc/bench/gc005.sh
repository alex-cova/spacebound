#!/bin/zsh
# GC-005: the cost of the OutOfMemoryError check that now follows every heap
# `new` in compiled code (a load of the thread's pending flag and a branch),
# and of the runtime's allocation check. Builds AllocLoop and Calls with two
# compilers at the default level (-O0) and with --release (-O2), then runs
# them alternating old and new, `runs` rounds, and prints the medians.
# Also times OutOfMemory under SPACEBOUND_MAX_HEAP=64M with the new build.
#
# Usage: gc005.sh <spacebound without the fix> <spacebound with the fix> [runs] [JAVA_HOME]
set -eu
B=${0:A:h}
OLD=${1:?usage: gc005.sh <old spacebound> <new spacebound> [runs] [JAVA_HOME]}
NEW=${2:?usage: gc005.sh <old spacebound> <new spacebound> [runs] [JAVA_HOME]}
RUNS=${3:-5}
export JAVA_HOME=${4:-/Users/alex/.sdkman/candidates/java/21.0.11-oracle}
export PATH=$JAVA_HOME/bin:$PATH
FIX=$B/../../../../../../fixtures/gc/src
S=$(mktemp -d ${TMPDIR:-/tmp}/sb-gc005.XXXXXX)
trap 'rm -rf $S' EXIT
mkdir -p $S/classes
javac --release 21 -d $S/classes $B/AllocLoop.java $B/Calls.java $FIX/OutOfMemory.java
for name in old new; do
    sb=${(P)${(U)name}}
    for level in O0 O2; do
        flags=()
        [[ $level == O2 ]] && flags=(--release)
        for main in AllocLoop Calls; do
            $sb build $S/classes --main-class $main -o $S/${(L)main}-$name-$level $flags -j 4 \
                --cache-dir $S/cache-$name --jdk $JAVA_HOME >/dev/null
        done
    done
done
$NEW build $S/classes --main-class OutOfMemory -o $S/oom-new --release -j 4 --cache-dir $S/cache-new --jdk $JAVA_HOME >/dev/null

echo "# uptime before: $(uptime)"
python3 - $S $RUNS <<'EOF'
import re, statistics, subprocess, sys, time
s, runs = sys.argv[1], int(sys.argv[2])
cases = []
for level in ("O0", "O2"):
    for mode in ("escape16", "escape24"):
        cases.append((f"allocloop {mode} {level}", f"allocloop-%s-{level}", ["100000000", mode], r"ns_per_alloc=([0-9.]+)"))
    cases.append((f"calls {level}", f"calls-%s-{level}", ["100000000"], None))
results = {}
for r in range(runs):
    for label, binary, args, pattern in cases:
        for name in (("old", "new") if r % 2 == 0 else ("new", "old")):
            out = subprocess.run([f"{s}/{binary % name}"] + args, capture_output=True, text=True, check=True).stdout
            if pattern:
                values = {"": float(re.search(pattern, out).group(1))}
            else:
                values = {m.group(1): float(m.group(2)) for m in re.finditer(r"case=(\S+) ns_per_call=([0-9.]+)", out)}
            for key, value in values.items():
                results.setdefault((label, key, name), []).append(value)
    print(f"# round {r + 1} done, load {subprocess.run(['uptime'], capture_output=True, text=True).stdout.strip()}", flush=True)
for label, binary, args, pattern in cases:
    keys = sorted({k for (l, k, n) in results if l == label})
    for key in keys:
        old = results[(label, key, "old")]
        new = results[(label, key, "new")]
        mo, mn = statistics.median(old), statistics.median(new)
        print(f"{label:22} {key:18} old median {mo:8.3f} ns  new median {mn:8.3f} ns  change {100 * (mn - mo) / mo:+6.1f}%"
              f"  (old {min(old):.3f}-{max(old):.3f}, new {min(new):.3f}-{max(new):.3f}, runs {len(old)})")
EOF
# Instructions retired (macOS /usr/bin/time -l) do not depend on the load of a
# shared machine: per allocation, from a run of 10^8 minus one of 10^7.
if [[ $(uname -s) == Darwin ]]; then
    for level in O0 O2; do
        for mode in escape16 escape24; do
            for name in old new; do
                for n in 10000000 100000000; do
                    /usr/bin/time -l $S/allocloop-$name-$level $n $mode 2> $S/time-$n > /dev/null
                    print $(awk '/instructions retired/ {print $1}' $S/time-$n) > $S/ins-$n
                done
                python3 -c "import sys; a, b = (int(open(f).read()) for f in sys.argv[1:3]); print(f'allocloop {sys.argv[3]} {sys.argv[4]} {sys.argv[5]}: {(b - a) / 9e7:.2f} instructions per allocation')" \
                    $S/ins-10000000 $S/ins-100000000 $mode $level $name
            done
        done
    done
fi
for i in 1 2 3; do
    zmodload zsh/datetime
    start=$EPOCHREALTIME
    SPACEBOUND_MAX_HEAP=64M $S/oom-new > $S/oom.out
    echo "oom-new O2 SPACEBOUND_MAX_HEAP=64M run$i $(( EPOCHREALTIME - start )) s: $(tr '\n' '|' < $S/oom.out)"
done
echo "# uptime after: $(uptime)"
