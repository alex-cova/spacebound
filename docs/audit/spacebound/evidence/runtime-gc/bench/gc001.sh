#!/bin/zsh
# GC-001: a collection threshold that grows with the live heap, against the
# fixed 32 MiB. Runs LiveSet (a live map, changed or not while garbage is
# made) and AllocLoop (almost nothing survives) built by two compilers, and
# prints wall time, collections, pause medians and peak RSS.
#
# Usage: gc001.sh <dir with liveset-old, liveset-new, allocloop-old, allocloop-new> [runs]
set -eu
W=${1:?usage: gc001.sh <dir> [runs]}
RUNS=${2:-3}
. ${0:A:h}/../../../../../../scripts/sb-check-env.sh # peak_rss
zmodload zsh/datetime
measure() { # command...: stderr to $W/run.err, wall seconds to $W/run.wall, peak RSS bytes to $W/run.rss
    local start=$EPOCHREALTIME
    peak_rss $W/run.rss "$@" > /dev/null 2> $W/run.err
    print $(( EPOCHREALTIME - start )) > $W/run.wall
}
summary() { # label stderr wall-seconds-file rss-bytes-file
    python3 - "$@" <<'EOF'
import re, statistics, sys
label, path, wall, rss = sys.argv[1:5]
text = open(path).read()
young = [float(x) for x in re.findall(r': young, .*?([0-9.]+) ms', text)]
full = [float(x) for x in re.findall(r': full, .*?([0-9.]+) ms', text)]
real = float(open(wall).read())
rss = int(open(rss).read())
gc_ms = sum(young) + sum(full)
med = lambda v: f"{statistics.median(v):.2f}" if v else "-"
print(f"{label:28} wall {real:6.2f} s  young {len(young):4d} median {med(young):>6} ms"
      f"  full {len(full):3d} median {med(full):>6} ms  gc total {gc_ms/1000:6.2f} s"
      f"  rss {rss / 2**20:7.1f} MiB")
EOF
}
for i in $(seq $RUNS); do
    for name in old new; do
        for args in "1000000 100000000" "1000000 100000000 static" "5000000 100000000"; do
            SPACEBOUND_GC_LOG=1 measure $W/liveset-$name ${=args}
            summary "liveset-$name ${args// /,}" $W/run.err $W/run.wall $W/run.rss
        done
        SPACEBOUND_GC_LOG=1 measure $W/allocloop-$name 100000000 escape24
        summary "allocloop-$name escape24" $W/run.err $W/run.wall $W/run.rss
    done
done
