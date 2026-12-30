#!/usr/bin/env bash
# RT-004: worker threads get at least 8 MiB of stack, and a larger
# Thread(..., stackSize) is honored. Builds StackDepth, ThreadOverhead and
# AllocLoop with two compilers (before and after the fix) at -O0 and -O2 into a
# private scratch dir and caches, then prints:
#   - StackDepth for each build and for HotSpot (deterministic for the native
#     builds, run once each), and with `ulimit -s 512` (on Linux, glibc gives
#     new threads the stack rlimit, so this shows the old dependence on it);
#   - ThreadOverhead peak RSS and start time at 0 and 1,000 threads, rounds
#     alternating old/new/HotSpot, medians and RSS per thread;
#   - AllocLoop escape16 at -O2, alternating old/new (the change must cost
#     nothing there).
# Runs on macOS (bash 3.2) and Linux; runner.c reads peak RSS from wait4.
#
# Usage: rt004.sh <old spacebound> <new spacebound> [JAVA_HOME] [rounds]
set -eu
B=$(cd "$(dirname "$0")" && pwd)
USAGE="usage: rt004.sh <old spacebound> <new spacebound> [JAVA_HOME] [rounds]"
OLD=${1:?$USAGE}
NEW=${2:?$USAGE}
export JAVA_HOME=${3:-/Users/alex/.sdkman/candidates/java/21.0.11-oracle}
ROUNDS=${4:-7}
export PATH=$JAVA_HOME/bin:$PATH
JAVA=$JAVA_HOME/bin/java
mkdir -p "${SB_CHECK_TMP:-${TMPDIR:-/tmp}}"
S=$(mktemp -d "${SB_CHECK_TMP:-${TMPDIR:-/tmp}}/sb-rt004.XXXXXX")
trap 'rm -rf "$S"' EXIT
load() { echo "# load $(uptime | sed 's/.*load/load/')"; }
lower() { echo "$1" | tr '[:upper:]' '[:lower:]'; }

echo "# $(date '+%Y-%m-%d %H:%M:%S') $(uname -sm) ulimit -s $(ulimit -s)"
"$JAVA" -version 2>&1 | head -1
load
mkdir -p "$S/bin"
clang -O2 -o "$S/bin/runner" "$B/runner.c"
for main in StackDepth ThreadOverhead AllocLoop; do
    mkdir -p "$S/classes/$(lower $main)"
    javac --release 21 -d "$S/classes/$(lower $main)" "$B/$main.java"
done
for name in old new; do
    if [ $name = old ]; then sb=$OLD; else sb=$NEW; fi
    for main in StackDepth ThreadOverhead AllocLoop; do
        for o in 0 2; do
            "$sb" build -O$o "$S/classes/$(lower $main)" --main-class $main -o "$S/$(lower $main)-$name-O$o" -j 4 \
                --cache-dir "$S/cache-$name" >/dev/null
        done
    done
done

echo "## StackDepth (frames before StackOverflowError)"
for name in old new; do
    for o in 0 2; do
        "$S/stackdepth-$name-O$o" | sed "s/^/$name-O$o /"
        (ulimit -s 512 && "$S/stackdepth-$name-O$o") | sed "s/^/$name-O$o ulimit512 /"
    done
done
"$JAVA" -cp "$S/classes/stackdepth" StackDepth | sed "s/^/hotspot /"

echo "## ThreadOverhead (peak RSS KiB, start time per thread)"
load
CFGS="old-O2 new-O2 old-O0 new-O0 hotspot"
for r in $(seq $ROUNDS); do
    for n in 0 1000; do
        for cfg in $CFGS; do
            if [ $cfg = hotspot ]; then
                out=$("$S/bin/runner" 1 --show "$JAVA" -cp "$S/classes/threadoverhead" ThreadOverhead $n)
            else
                out=$("$S/bin/runner" 1 --show "$S/threadoverhead-$cfg" $n)
            fi
            k=$(echo "$out" | sed -n 's/.*rss_kib=\([0-9]*\).*/\1/p')
            u=$(echo "$out" | sed -n 's/.*us_per_thread_start=\([0-9.]*\).*/\1/p')
            echo "round=$r cfg=$cfg n=$n rss_kib=$k us_per_thread_start=$u" | tee -a "$S/tover.txt"
        done
    done
done
python3 - "$S/tover.txt" $CFGS <<'EOF'
import re, statistics, sys
rows = [dict(re.findall(r"(\w+)=(\S+)", l)) for l in open(sys.argv[1])]
for cfg in sys.argv[2:]:
    r0 = [float(x["rss_kib"]) for x in rows if x["cfg"] == cfg and x["n"] == "0"]
    r1 = [float(x["rss_kib"]) for x in rows if x["cfg"] == cfg and x["n"] == "1000"]
    st = [float(x["us_per_thread_start"]) for x in rows if x["cfg"] == cfg and x["n"] == "1000"]
    m0, m1, ms = statistics.median(r0), statistics.median(r1), statistics.median(st)
    print(f"SUMMARY threadoverhead {cfg}: rss n0 median={m0:.0f} KiB n1000 median={m1:.0f} KiB "
          f"(min {min(r1):.0f} max {max(r1):.0f}) per_thread={(m1 - m0) / 1000:.1f} KiB "
          f"start median={ms:.2f} us/thread (min {min(st):.2f} max {max(st):.2f}) runs={len(r1)}")
EOF

echo "## AllocLoop escape16 100000000 at -O2 (ns per allocation)"
load
for r in $(seq $ROUNDS); do
    for name in old new; do
        v=$("$S/allocloop-$name-O2" 100000000 escape16 | sed -n 's/.*ns_per_alloc=\([0-9.]*\).*/\1/p')
        echo "round=$r cfg=$name-O2 ns_per_alloc=$v" | tee -a "$S/alloc.txt"
    done
done
python3 - "$S/alloc.txt" <<'EOF'
import re, statistics, sys
rows = [dict(re.findall(r"(\w+)=(\S+)", l)) for l in open(sys.argv[1])]
med = {c: statistics.median(float(x["ns_per_alloc"]) for x in rows if x["cfg"] == c) for c in ("old-O2", "new-O2")}
print(f"SUMMARY allocloop escape16 -O2: old median={med['old-O2']:.3f} new median={med['new-O2']:.3f} ns/alloc "
      f"({(med['new-O2'] / med['old-O2'] - 1) * 100:+.1f}%)")
EOF
load
